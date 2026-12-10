import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:batch_cia_cci_decryptor/app/app.dart';
import 'package:batch_cia_cci_decryptor/domain/batch_models.dart';
import 'package:batch_cia_cci_decryptor/features/batch/batch_controller.dart';
import 'package:batch_cia_cci_decryptor/features/history/history_controller.dart';
import 'package:batch_cia_cci_decryptor/services/file_scan_service.dart';
import 'package:batch_cia_cci_decryptor/services/history_store_service.dart';
import 'package:batch_cia_cci_decryptor/services/rom_probe_service.dart';
import 'package:batch_cia_cci_decryptor/services/task_manifest_service.dart';

Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

void _writeUint16LE(Uint8List buf, int offset, int value) {
  buf[offset] = value & 0xFF;
  buf[offset + 1] = (value >> 8) & 0xFF;
}

void _writeUint16BE(Uint8List buf, int offset, int value) {
  buf[offset] = (value >> 8) & 0xFF;
  buf[offset + 1] = value & 0xFF;
}

void _writeUint32LE(Uint8List buf, int offset, int value) {
  buf[offset] = value & 0xFF;
  buf[offset + 1] = (value >> 8) & 0xFF;
  buf[offset + 2] = (value >> 16) & 0xFF;
  buf[offset + 3] = (value >> 24) & 0xFF;
}

void _writeUint64LE(Uint8List buf, int offset, int value) {
  _writeUint32LE(buf, offset, value & 0xFFFFFFFF);
  _writeUint32LE(buf, offset + 4, (value >> 32) & 0xFFFFFFFF);
}

Uint8List _buildSyntheticNcsd({
  required String titleIdHex,
  required bool decrypted,
  bool truncatePartition = false,
}) {
  // 2 media units header/gap (0x400 bytes) + 1 media unit NCCH (0x200 bytes) = 0x600
  final totalLen = truncatePartition ? 0x450 : 0x600;
  final bytes = Uint8List(totalLen);
  bytes.setRange(0x100, 0x104, 'NCSD'.codeUnits);
  _writeUint32LE(bytes, 0x104, 3); // media size in 512-byte units
  final tidBE = _hexToBytes(titleIdHex);
  for (var i = 0; i < 8; i++) {
    bytes[0x108 + i] = tidBE[7 - i]; // little-endian
  }
  _writeUint32LE(bytes, 0x120, 2); // part0 offset = 2 * 512 = 0x400
  _writeUint32LE(bytes, 0x124, 1); // part0 size = 1 * 512 = 0x200

  if (!truncatePartition) {
    bytes.setRange(0x400 + 0x100, 0x400 + 0x104, 'NCCH'.codeUnits);
    _writeUint32LE(bytes, 0x400 + 0x104, 1);
    bytes[0x400 + 0x18F] = decrypted ? 0x04 : 0x00;
  }
  return bytes;
}

Uint8List _buildSyntheticCia({
  required String titleIdHex,
  required int version,
  required bool ciaContentEncrypted,
  bool innerNcchDecrypted = false,
  int declaredContentSize = 0x200,
}) {
  const headerSize = 0x2020; // aligned to 64 = 0x2040
  const caChainSize = 0x40;
  const tikSize = 0x200;
  const tmdSize = 0xB04 + 48; // aligned to 64 = 0xB40
  const contentSize = 0x200;

  const caOff = 0x2040;
  const tikOff = caOff + caChainSize; // 0x2080
  const tmdOff = tikOff + tikSize; // 0x2280
  const contentOff = tmdOff + 0xB40; // 0x2DC0

  final bytes = Uint8List(contentOff + contentSize);
  _writeUint32LE(bytes, 0x00, headerSize);
  _writeUint16LE(bytes, 0x04, 0);
  _writeUint16LE(bytes, 0x06, 0);
  _writeUint32LE(bytes, 0x08, caChainSize);
  _writeUint32LE(bytes, 0x0C, tikSize);
  _writeUint32LE(bytes, 0x10, tmdSize);
  _writeUint32LE(bytes, 0x14, 0);
  _writeUint64LE(bytes, 0x18, declaredContentSize);
  bytes[0x20] = 0x80; // Content index 0 is present.

  final tid = _hexToBytes(titleIdHex);
  bytes.setRange(tikOff + 0x140 + 0x9C, tikOff + 0x140 + 0xA4, tid);
  bytes.setRange(tmdOff + 0x18C, tmdOff + 0x194, tid);
  _writeUint16BE(bytes, tmdOff + 0x1DC, version);
  _writeUint16BE(bytes, tmdOff + 0x1DE, 1); // contentCount = 1
  _writeUint16BE(bytes, tmdOff + 0xB04 + 6, ciaContentEncrypted ? 1 : 0);
  ByteData.sublistView(bytes).setUint64(tmdOff + 0xB04 + 8, contentSize);

  if (!ciaContentEncrypted) {
    bytes.setRange(contentOff + 0x100, contentOff + 0x104, 'NCCH'.codeUnits);
    _writeUint32LE(bytes, contentOff + 0x104, 1);
    bytes[contentOff + 0x18F] = innerNcchDecrypted ? 0x04 : 0x00;
  }
  return bytes;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('decryptor_m2_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('RomProbeService parses CIA/CCI/3DS headers and rejects corrupt/truncated files', () async {
    const probe = RomProbeService();

    final enc3dsPath = p.join(tempDir.path, 'Game_Enc.3ds');
    await File(enc3dsPath).writeAsBytes(
      _buildSyntheticNcsd(titleIdHex: '0004000000055E00', decrypted: false),
    );
    final enc3ds = await probe.probeFile(enc3dsPath);
    expect(enc3ds.isValid, isTrue);
    expect(enc3ds.containerFormat, ContainerFormat.ncsd);
    expect(enc3ds.kind, TitleKind.base);
    expect(enc3ds.titleId, '0004000000055E00');
    expect(enc3ds.encryption, EncryptionState.encrypted);

    // CCI extension with decrypted flag must still report decrypted (extension != state)
    final decCciPath = p.join(tempDir.path, 'Game_Dec.cci');
    await File(decCciPath).writeAsBytes(
      _buildSyntheticNcsd(titleIdHex: '0004000000197100', decrypted: true),
    );
    final decCci = await probe.probeFile(decCciPath);
    expect(decCci.isValid, isTrue);
    expect(decCci.encryption, EncryptionState.decrypted);
    expect(decCci.titleId, '0004000000197100');

    // Update & DLC CIA
    final updateCiaPath = p.join(tempDir.path, 'Update.cia');
    await File(updateCiaPath).writeAsBytes(
      _buildSyntheticCia(
        titleIdHex: '0004000E00055E00',
        version: 5120,
        ciaContentEncrypted: false,
        innerNcchDecrypted: true,
      ),
    );
    final updateCia = await probe.probeFile(updateCiaPath);
    expect(updateCia.isValid, isTrue);
    expect(updateCia.containerFormat, ContainerFormat.cia);
    expect(updateCia.kind, TitleKind.update);
    expect(updateCia.version, 'v5120');
    expect(updateCia.encryption, EncryptionState.decrypted);

    final dlcCiaPath = p.join(tempDir.path, 'DLC.cia');
    final dlcBytes = _buildSyntheticCia(
      titleIdHex: '0004008C00055E00',
      version: 1024,
      ciaContentEncrypted: true,
      declaredContentSize: 0x800,
    );
    await File(dlcCiaPath).writeAsBytes(dlcBytes);
    final dlcCia = await probe.probeFile(dlcCiaPath);
    expect(dlcCia.isValid, isTrue);
    expect(dlcCia.kind, TitleKind.dlc);
    expect(dlcCia.encryption, EncryptionState.encrypted);

    final truncatedCiaPath = p.join(tempDir.path, 'Truncated.cia');
    await File(truncatedCiaPath).writeAsBytes(
      Uint8List.sublistView(dlcBytes, 0, dlcBytes.length - 1),
    );
    final truncatedCia = await probe.probeFile(truncatedCiaPath);
    expect(truncatedCia.isValid, isFalse);
    expect(truncatedCia.errorReason, contains('超出文件末尾'));

    // Unknown Title ID must stay unknown without guessing
    final unknownTidPath = p.join(tempDir.path, 'UnknownTid.3ds');
    await File(unknownTidPath).writeAsBytes(
      _buildSyntheticNcsd(titleIdHex: '0004009912345600', decrypted: false),
    );
    final unknownTid = await probe.probeFile(unknownTidPath);
    expect(unknownTid.isValid, isTrue);
    expect(unknownTid.kind, TitleKind.unknown);

    // Corrupt & truncated files
    final corruptPath = p.join(tempDir.path, 'Broken.cia');
    await File(corruptPath).writeAsString('not a real cia header at all!!');
    final corrupt = await probe.probeFile(corruptPath);
    expect(corrupt.isValid, isFalse);

    final truncPath = p.join(tempDir.path, 'Truncated.3ds');
    await File(truncPath).writeAsBytes(
      _buildSyntheticNcsd(
        titleIdHex: '0004000000055E00',
        decrypted: false,
        truncatePartition: true,
      ),
    );
    final trunc = await probe.probeFile(truncPath);
    expect(trunc.isValid, isFalse);
  });

  test('FileScanService handles Chinese/space paths, dedup, symlink loops, and preflight', () async {
    final scan = FileScanService();

    final nestedDir = Directory(p.join(tempDir.path, '中文 目录', '子目录'));
    await nestedDir.create(recursive: true);

    final validFile = p.join(nestedDir.path, '测试 游戏.cia');
    await File(validFile).writeAsBytes(
      _buildSyntheticCia(
        titleIdHex: '0004000000055E00',
        version: 0,
        ciaContentEncrypted: true,
      ),
    );
    final ignoredTxt = p.join(nestedDir.path, 'readme.txt');
    await File(ignoredTxt).writeAsString('ignore me');

    final bad3ds = p.join(nestedDir.path, '损坏文件.3ds');
    await File(bad3ds).writeAsBytes(List<int>.filled(64, 0xFF));

    // Optional symlink loop check if OS permissions allow creating symlinks
    final loopLink = Link(p.join(nestedDir.path, 'loop_back'));
    try {
      await loopLink.create(tempDir.path);
    } catch (_) {
      // Standard Windows accounts without Developer Mode may disallow symlink creation.
    }

    final report = await scan.scanMixedPaths(
      [tempDir.path, validFile],
      existingPathKeys: {},
    );

    expect(report.addedTasks.length, 1);
    expect(report.addedTasks.first.fileName, '测试 游戏.cia');
    expect(report.duplicateCount, 1);
    expect(report.ignoredExtensionCount, 1);
    expect(report.invalidFiles.length, 1);

    // Output directory preflight: writable + conflict detection
    final outDir = Directory(p.join(tempDir.path, 'output'));
    await outDir.create();
    final expectedOut = FileScanService.predictOutputFileName(
      report.addedTasks.first,
      const OutputConfig(format: OutputFormat.auto),
    );
    expect(expectedOut, '测试 游戏-decrypted.cci');
    await File(p.join(outDir.path, expectedOut)).writeAsBytes([1, 2, 3]);

    final preflight = await scan.checkOutputDirectory(
      outDir.path,
      report.addedTasks,
      const OutputConfig(format: OutputFormat.auto),
    );
    expect(preflight.writable, isTrue);
    expect(preflight.conflictingNames, [expectedOut]);
    if (Platform.isWindows) {
      expect(preflight.freeBytes, isNotNull);
      expect(preflight.freeBytes!, greaterThan(0));
    }
  });

  test('TaskManifestService exports schemaVersion=1, rejects invalid versions, and resets status on import', () async {
    final scan = FileScanService();
    final manifest = TaskManifestService(scanService: scan);

    final samplePath = p.join(tempDir.path, 'ManifestSample.3ds');
    await File(samplePath).writeAsBytes(
      _buildSyntheticNcsd(titleIdHex: '0004000000055E00', decrypted: false),
    );

    final importedFirst = await scan.scanMixedPaths(
      [samplePath],
      existingPathKeys: {},
    );
    final completedTask = importedFirst.addedTasks.first.copyWith(
      status: TaskStatus.completed,
      progress: 1.0,
    );

    final manifestPath = p.join(tempDir.path, 'tasks.json');
    await manifest.exportToFile(
      filePath: manifestPath,
      tasks: [completedTask],
      outputConfig: OutputConfig(
        format: OutputFormat.cci,
        outputDirectory: p.join(tempDir.path, 'out'),
      ),
    );

    final rawMap =
        jsonDecode(await File(manifestPath).readAsString()) as Map<String, dynamic>;
    expect(rawMap['schemaVersion'], 1);
    expect(rawMap.containsKey('keys'), isFalse);

    // Inject fake completed state into JSON to ensure import does NOT trust it
    (rawMap['tasks'] as List).first['status'] = 'completed';
    (rawMap['tasks'] as List).first['progress'] = 1.0;
    await File(manifestPath).writeAsString(jsonEncode(rawMap));

    final reimported = await manifest.importFromFile(
      manifestPath,
      existingPathKeys: {},
    );
    expect(reimported.outputConfig.format, OutputFormat.cci);
    expect(reimported.importReport.addedTasks.length, 1);
    expect(reimported.importReport.addedTasks.first.status, TaskStatus.waiting);
    expect(reimported.importReport.addedTasks.first.progress, 0.0);

    // Unsupported schemaVersion throws TaskManifestException
    expect(
      () => manifest.importFromJsonString(
        '{"schemaVersion": 99, "tasks": []}',
        existingPathKeys: {},
      ),
      throwsA(isA<TaskManifestException>()),
    );
  });

  test('HistoryStoreService persists and reloads history across restarts', () async {
    final storePath = p.join(tempDir.path, 'history.json');
    final store = HistoryStoreService(overrideFilePath: storePath);

    final record = HistoryRecord(
      id: 'h-1',
      batchTime: '2026-12-10 09:45',
      successCount: 2,
      failedCount: 1,
      cancelledCount: 0,
      outputDirectory: p.join(tempDir.path, 'out'),
      formatLabel: '自动识别（推荐）',
      durationText: '00:01:20',
      details: '测试批次完成',
      failedTasks: [
        BatchTask(
          id: 'f-1',
          path: p.join(tempDir.path, 'broken.cia'),
          fileName: 'broken.cia',
          kind: TitleKind.unknown,
          sizeBytes: 128,
          sizeDisplay: '128 B',
          titleId: '未知',
          version: '未知',
          status: TaskStatus.failed,
          progress: 0.0,
          selected: true,
          errorMessage: '损坏文件头',
        ),
      ],
    );

    await store.saveRecords([record]);

    // Recreate store instance to simulate app restart
    final reloaded = await HistoryStoreService(
      overrideFilePath: storePath,
    ).loadRecords();
    expect(reloaded.length, 1);
    expect(reloaded.first.id, 'h-1');
    expect(reloaded.first.failedTasks.length, 1);
    expect(reloaded.first.failedTasks.first.fileName, 'broken.cia');

    final logPath = p.join(tempDir.path, 'exported.log');
    await store.exportRecordLog(logPath, reloaded.first);
    final logText = await File(logPath).readAsString();
    expect(logText, contains('broken.cia'));
  });

  testWidgets('UI imports real synthetic files and requeues failed history tasks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final validPath = p.join(tempDir.path, 'RealProbe.cia');
    await tester.runAsync(() async {
      await File(validPath).writeAsBytes(
        _buildSyntheticCia(
          titleIdHex: '0004000E00055E00',
          version: 2048,
          ciaContentEncrypted: true,
        ),
      );
    });

    final historyPath = p.join(tempDir.path, 'history.json');
    final store = HistoryStoreService(overrideFilePath: historyPath);
    await tester.runAsync(() async {
      await store.saveRecords([
        HistoryRecord(
          id: 'hist-real',
          batchTime: '2026-12-10 09:50',
          successCount: 0,
          failedCount: 1,
          cancelledCount: 0,
          outputDirectory: tempDir.path,
          formatLabel: '自动识别（推荐）',
          durationText: '00:00:05',
          details: '存在 1 个失败任务',
          failedTasks: [
            BatchTask(
              id: 'f-real',
              path: validPath,
              fileName: 'RealProbe.cia',
              kind: TitleKind.update,
              sizeBytes: 12224,
              sizeDisplay: '11.9 KB',
              titleId: '0004000E00055E00',
              version: 'v2048',
              status: TaskStatus.failed,
              progress: 0.0,
              selected: true,
              errorMessage: '测试失败',
            ),
          ],
        ),
      ]);
    });

    final container = ProviderContainer(
      overrides: [historyStoreServiceProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      await container.read(historyControllerProvider.notifier).loadFromDisk();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const DecryptorApp(useCustomWindowCaption: false),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // Empty state shown initially
    expect(find.text('将 CIA / CCI / 3DS 文件或目录拖拽到此处'), findsOneWidget);

    // Switch to History and requeue failed task
    await tester.tap(find.text('任务记录'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('失败任务重新加入'), findsOneWidget);

    await tester.runAsync(() async {
      await container
          .read(batchControllerProvider.notifier)
          .requeueTasks(container.read(historyControllerProvider).first.failedTasks);
    });
    await tester.tap(find.text('批量处理'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('RealProbe.cia'), findsOneWidget);
    expect(find.text('0004000E00055E00'), findsOneWidget);
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('等待中'), findsOneWidget);
  });
}
