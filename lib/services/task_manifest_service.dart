import 'dart:convert';
import 'dart:io';

import '../domain/batch_models.dart';
import 'atomic_file_writer.dart';
import 'file_scan_service.dart';

class TaskManifestImportResult {
  const TaskManifestImportResult({
    required this.outputConfig,
    required this.importReport,
  });

  final OutputConfig outputConfig;
  final ImportReport importReport;
}

class TaskManifestException implements Exception {
  const TaskManifestException(this.message);
  final String message;

  @override
  String toString() => message;
}

class TaskManifestService {
  TaskManifestService({FileScanService? scanService})
    : _scanService = scanService ?? FileScanService();

  static const int currentSchemaVersion = 1;
  final FileScanService _scanService;

  String encodeManifest({
    required List<BatchTask> tasks,
    required OutputConfig outputConfig,
  }) {
    final payload = <String, dynamic>{
      'schemaVersion': currentSchemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'outputConfig': outputConfig.toJson(),
      'tasks': [
        for (final t in tasks)
          {
            'path': t.path,
            'selected': t.selected,
          },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<void> exportToFile({
    required String filePath,
    required List<BatchTask> tasks,
    required OutputConfig outputConfig,
  }) async {
    final jsonText = encodeManifest(tasks: tasks, outputConfig: outputConfig);
    await writeStringAtomically(filePath, jsonText);
  }

  Future<TaskManifestImportResult> importFromFile(
    String filePath, {
    required Set<String> existingPathKeys,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const TaskManifestException('任务清单文件不存在');
    }

    final rawText = await file.readAsString();
    return importFromJsonString(rawText, existingPathKeys: existingPathKeys);
  }

  Future<TaskManifestImportResult> importFromJsonString(
    String jsonText, {
    required Set<String> existingPathKeys,
  }) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(jsonText);
    } on FormatException catch (e) {
      throw TaskManifestException('JSON 格式无效：${e.message}');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const TaskManifestException('任务清单根节点必须是 JSON 对象');
    }

    final schemaVersion = decoded['schemaVersion'];
    if (schemaVersion is! int || schemaVersion != currentSchemaVersion) {
      throw TaskManifestException(
        '不支持的任务清单版本：$schemaVersion（仅支持 schemaVersion=$currentSchemaVersion）',
      );
    }

    final rawConfig = decoded['outputConfig'];
    final outputConfig = rawConfig is Map
        ? OutputConfig.fromJson(Map<String, dynamic>.from(rawConfig))
        : const OutputConfig();

    final rawTasks = decoded['tasks'];
    if (rawTasks is! List) {
      throw const TaskManifestException('任务清单缺少有效的 tasks 数组');
    }

    final paths = <String>[];
    final selectedByKey = <String, bool>{};
    final malformedEntries = <InvalidFileReport>[];

    for (final entry in rawTasks) {
      if (entry is! Map) {
        malformedEntries.add(
          const InvalidFileReport(path: '<未知条目>', reason: '任务条目格式错误'),
        );
        continue;
      }
      final rawPath = entry['path'];
      if (rawPath is! String || rawPath.trim().isEmpty) {
        malformedEntries.add(
          const InvalidFileReport(path: '<空路径>', reason: '缺少有效的 path 字段'),
        );
        continue;
      }
      final selected = (entry['selected'] as bool?) ?? true;
      paths.add(rawPath);
      selectedByKey[_scanService.normalizePathKey(rawPath)] = selected;
    }

    // Re-probe every file on disk; never trust imported status/progress.
    final scanned = await _scanService.scanMixedPaths(
      paths,
      existingPathKeys: existingPathKeys,
    );

    final normalizedTasks = [
      for (final task in scanned.addedTasks)
        task.copyWith(
          status: TaskStatus.waiting,
          progress: 0.0,
          selected:
              selectedByKey[_scanService.normalizePathKey(task.path)] ?? true,
        ),
    ];

    return TaskManifestImportResult(
      outputConfig: outputConfig,
      importReport: ImportReport(
        addedTasks: normalizedTasks,
        duplicateCount: scanned.duplicateCount,
        ignoredExtensionCount: scanned.ignoredExtensionCount,
        symlinkLoopCount: scanned.symlinkLoopCount,
        invalidFiles: [...malformedEntries, ...scanned.invalidFiles],
      ),
    );
  }
}
