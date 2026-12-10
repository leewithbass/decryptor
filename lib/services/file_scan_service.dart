import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../domain/batch_models.dart';
import 'rom_probe_service.dart';

class FileScanService {
  FileScanService({RomProbeService? probeService})
    : _probeService = probeService ?? const RomProbeService();

  final RomProbeService _probeService;
  int _idSeq = 1;

  String normalizePathKey(String rawPath) {
    final normalized = p.normalize(p.absolute(rawPath));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  Future<ImportReport> scanMixedPaths(
    List<String> inputPaths, {
    required Set<String> existingPathKeys,
  }) async {
    final seenKeys = Set<String>.from(existingPathKeys);
    final visitedDirs = <String>{};
    final added = <BatchTask>[];
    final invalid = <InvalidFileReport>[];
    var duplicateCount = 0;
    var ignoredExtCount = 0;
    var symlinkLoopCount = 0;

    Future<void> handleFilePath(String filePath, {required bool fromDir}) async {
      if (!RomProbeService.hasSupportedExtension(filePath)) {
        if (!fromDir) {
          invalid.add(
            InvalidFileReport(
              path: filePath,
              reason: '不支持的扩展名（仅支持 .cia / .cci / .3ds）',
            ),
          );
        } else {
          ignoredExtCount++;
        }
        return;
      }

      String canonicalPath;
      try {
        canonicalPath = await File(filePath).resolveSymbolicLinks();
      } catch (_) {
        canonicalPath = p.normalize(p.absolute(filePath));
      }

      final key = normalizePathKey(canonicalPath);
      if (!seenKeys.add(key)) {
        duplicateCount++;
        return;
      }

      final probe = await _probeService.probeFile(canonicalPath);
      if (!probe.isValid) {
        invalid.add(
          InvalidFileReport(
            path: canonicalPath,
            reason: probe.errorReason ?? '无效文件',
          ),
        );
        return;
      }

      added.add(
        BatchTask(
          id: 'task-${DateTime.now().microsecondsSinceEpoch}-${_idSeq++}',
          path: canonicalPath,
          fileName: p.basename(canonicalPath),
          kind: probe.kind,
          sizeBytes: probe.sizeBytes,
          sizeDisplay: formatByteSize(probe.sizeBytes),
          titleId: probe.titleId,
          version: probe.version,
          status: TaskStatus.waiting,
          progress: 0.0,
          selected: true,
          containerFormat: probe.containerFormat,
          encryption: probe.encryption,
        ),
      );
    }

    Future<void> scanDirectory(String dirPath) async {
      final dir = Directory(dirPath);
      String resolvedDir;
      try {
        resolvedDir = await dir.resolveSymbolicLinks();
      } catch (e) {
        invalid.add(
          InvalidFileReport(path: dirPath, reason: '无法访问目录：$e'),
        );
        return;
      }

      final dirKey = normalizePathKey(resolvedDir);
      if (!visitedDirs.add(dirKey)) {
        symlinkLoopCount++;
        return;
      }

      try {
        await for (final entity in Directory(resolvedDir).list(
          recursive: false,
          followLinks: false,
        )) {
          final type = await FileSystemEntity.type(
            entity.path,
            followLinks: false,
          );
          if (type == FileSystemEntityType.link) {
            try {
              final targetPath = await Link(entity.path).resolveSymbolicLinks();
              final targetType = await FileSystemEntity.type(
                targetPath,
                followLinks: true,
              );
              if (targetType == FileSystemEntityType.directory) {
                await scanDirectory(targetPath);
              } else if (targetType == FileSystemEntityType.file) {
                await handleFilePath(targetPath, fromDir: true);
              }
            } catch (_) {
              symlinkLoopCount++;
            }
          } else if (type == FileSystemEntityType.directory) {
            await scanDirectory(entity.path);
          } else if (type == FileSystemEntityType.file) {
            await handleFilePath(entity.path, fromDir: true);
          }
        }
      } on FileSystemException catch (e) {
        invalid.add(
          InvalidFileReport(path: resolvedDir, reason: '遍历目录失败：${e.message}'),
        );
      }
    }

    for (final rawPath in inputPaths) {
      final type = await FileSystemEntity.type(rawPath, followLinks: true);
      if (type == FileSystemEntityType.directory) {
        await scanDirectory(rawPath);
      } else if (type == FileSystemEntityType.file) {
        await handleFilePath(rawPath, fromDir: false);
      } else {
        invalid.add(
          InvalidFileReport(path: rawPath, reason: '路径不存在或无法访问'),
        );
      }
    }

    return ImportReport(
      addedTasks: added,
      duplicateCount: duplicateCount,
      ignoredExtensionCount: ignoredExtCount,
      symlinkLoopCount: symlinkLoopCount,
      invalidFiles: invalid,
    );
  }

  /// Checks whether [outputDirectory] is writable, checks available free space on Windows,
  /// and detects output filename collisions without modifying existing files.
  Future<OutputPreflightResult> checkOutputDirectory(
    String outputDirectory,
    List<BatchTask> tasks,
    OutputConfig config,
  ) async {
    final trimmed = outputDirectory.trim();
    if (trimmed.isEmpty) {
      return const OutputPreflightResult(
        writable: false,
        errorMessage: '输出目录不能为空',
      );
    }

    final dir = Directory(trimmed);
    var createdForCheck = false;
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
        createdForCheck = true;
      }

      // Probe writability with a zero-byte temporary file and clean up immediately.
      final probeName =
          '.write_probe_${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(9999)}.tmp';
      final probeFile = File(p.join(dir.path, probeName));
      await probeFile.writeAsString('', flush: true);
      await probeFile.delete();

      final freeBytes = Platform.isWindows ? _queryWindowsFreeBytes(dir.path) : null;
      final conflicts = <String>[];

      for (final task in tasks) {
        final relativePath = predictOutputRelativePath(task, config);
        if (await File(p.join(dir.path, relativePath)).exists()) {
          conflicts.add(relativePath);
        }
      }

      if (createdForCheck && conflicts.isEmpty) {
        // Leave directory intact if user explicitly picked/configured it, or keep ready.
      }

      return OutputPreflightResult(
        writable: true,
        freeBytes: freeBytes,
        conflictingNames: conflicts,
      );
    } on FileSystemException catch (e) {
      return OutputPreflightResult(
        writable: false,
        errorMessage: '输出目录不可写：${e.message}',
      );
    }
  }

  static String predictOutputFileName(BatchTask task, OutputConfig config) {
    final stem = p.basenameWithoutExtension(task.fileName);
    final ext = switch (config.format) {
      OutputFormat.cci => '.cci',
      OutputFormat.cia => '.cia',
      OutputFormat.auto =>
        (task.containerFormat == ContainerFormat.ncsd ||
                task.kind == TitleKind.base)
            ? '.cci'
            : '.cia',
    };
    final suffix = switch (task.kind) {
      TitleKind.update when ext == '.cia' => ' (Update)-decrypted',
      TitleKind.dlc when ext == '.cia' => ' (DLC)-decrypted',
      _ => '-decrypted',
    };
    return '$stem$suffix$ext';
  }

  static String predictOutputRelativePath(BatchTask task, OutputConfig config) {
    final fileName = predictOutputFileName(task, config);
    if (!config.organizeByKind) return fileName;
    final sub = switch (task.kind) {
      TitleKind.base => '本体',
      TitleKind.update => '更新',
      TitleKind.dlc => 'DLC',
      TitleKind.unknown => '其他',
    };
    return p.join(sub, fileName);
  }

  static int? _queryWindowsFreeBytes(String directoryPath) {
    if (!Platform.isWindows) return null;
    try {
      final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
      final getDiskFreeSpaceExW = kernel32.lookupFunction<
          ffi.Int32 Function(
            ffi.Pointer<Utf16> lpDirectoryName,
            ffi.Pointer<ffi.Uint64> lpFreeBytesAvailableToCaller,
            ffi.Pointer<ffi.Uint64> lpTotalNumberOfBytes,
            ffi.Pointer<ffi.Uint64> lpTotalNumberOfFreeBytes,
          ),
          int Function(
            ffi.Pointer<Utf16> lpDirectoryName,
            ffi.Pointer<ffi.Uint64> lpFreeBytesAvailableToCaller,
            ffi.Pointer<ffi.Uint64> lpTotalNumberOfBytes,
            ffi.Pointer<ffi.Uint64> lpTotalNumberOfFreeBytes,
          )>('GetDiskFreeSpaceExW');

      final pathPtr = directoryPath.toNativeUtf16();
      final availPtr = calloc<ffi.Uint64>();
      final totalPtr = calloc<ffi.Uint64>();
      final freePtr = calloc<ffi.Uint64>();
      try {
        final ok = getDiskFreeSpaceExW(pathPtr, availPtr, totalPtr, freePtr);
        if (ok != 0) {
          return availPtr.value;
        }
        return null;
      } finally {
        calloc.free(pathPtr);
        calloc.free(availPtr);
        calloc.free(totalPtr);
        calloc.free(freePtr);
      }
    } catch (_) {
      return null;
    }
  }
}
