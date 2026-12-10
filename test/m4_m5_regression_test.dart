import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:batch_cia_cci_decryptor/domain/batch_models.dart';
import 'package:batch_cia_cci_decryptor/features/batch/batch_controller.dart';
import 'package:batch_cia_cci_decryptor/features/history/history_controller.dart';
import 'package:batch_cia_cci_decryptor/native/native_core_adapter.dart';
import 'package:batch_cia_cci_decryptor/services/history_store_service.dart';

Uint8List _buildLargeFixedKeyNcsd({
  required String titleIdHex,
  required int romfsSizeBytes,
}) {
  const headerSize = 0x4000;
  final romfsUnits = romfsSizeBytes ~/ 512;
  final totalNcchUnits = 1 + romfsUnits;
  final ncchBytes = totalNcchUnits * 512;
  final totalBytes = headerSize + ncchBytes;
  final bytes = Uint8List(totalBytes);

  bytes.setRange(0x100, 0x104, 'NCSD'.codeUnits);
  final totalUnits = totalBytes ~/ 512;
  bytes[0x104] = totalUnits & 0xFF;
  bytes[0x105] = (totalUnits >> 8) & 0xFF;
  bytes[0x106] = (totalUnits >> 16) & 0xFF;
  bytes[0x120] = 0x20; // 0x4000
  bytes[0x124] = totalNcchUnits & 0xFF;
  bytes[0x125] = (totalNcchUnits >> 8) & 0xFF;
  bytes[0x126] = (totalNcchUnits >> 16) & 0xFF;

  for (var i = 0; i < 8; i++) {
    final byteVal = int.parse(
      titleIdHex.substring((7 - i) * 2, (7 - i) * 2 + 2),
      radix: 16,
    );
    bytes[0x108 + i] = byteVal;
    bytes[0x190 + i] = byteVal;
    bytes[headerSize + 0x108 + i] = byteVal;
    bytes[headerSize + 0x118 + i] = byteVal;
  }

  bytes.setRange(headerSize + 0x100, headerSize + 0x104, 'NCCH'.codeUnits);
  bytes[headerSize + 0x104] = totalNcchUnits & 0xFF;
  bytes[headerSize + 0x105] = (totalNcchUnits >> 8) & 0xFF;
  bytes[headerSize + 0x106] = (totalNcchUnits >> 16) & 0xFF;
  bytes[headerSize + 0x18F] = 0x01; // Fixed-key zero key
  // RomFS offset = 1 unit (512B), size = romfsUnits, hash_size = 0 (skip hash setup)
  bytes[headerSize + 0x1B0] = 1;
  bytes[headerSize + 0x1B4] = romfsUnits & 0xFF;
  bytes[headerSize + 0x1B5] = (romfsUnits >> 8) & 0xFF;
  bytes[headerSize + 0x1B6] = (romfsUnits >> 16) & 0xFF;
  // Leave RomFS bytes zero (all-zero fixed key CTR stream still executes full 4 MiB chunks)
  return bytes;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('decryptor_m4_m5_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Mixed batch skips existing output without overwriting and records real failures honestly', () async {
    final adapter = NativeCoreAdapter.tryCreate();
    expect(adapter, isNotNull);

    final outDir = Directory(p.join(tempDir.path, 'out'));
    await outDir.create();

    final okPath = p.join(tempDir.path, 'OkGame.3ds');
    await File(okPath).writeAsBytes(
      _buildLargeFixedKeyNcsd(
        titleIdHex: '0004000000055E00',
        romfsSizeBytes: 512 * 16,
      ),
    );

    final existingPath = p.join(tempDir.path, 'ExistingGame.3ds');
    await File(existingPath).writeAsBytes(
      _buildLargeFixedKeyNcsd(
        titleIdHex: '0004000000055F00',
        romfsSizeBytes: 512 * 16,
      ),
    );
    final existingOut = p.join(outDir.path, 'ExistingGame-decrypted.cci');
    await File(existingOut).writeAsString('DO_NOT_OVERWRITE');

    final missingPath = p.join(tempDir.path, 'MissingAfterImport.3ds');
    await File(missingPath).writeAsBytes(
      _buildLargeFixedKeyNcsd(
        titleIdHex: '0004000000056000',
        romfsSizeBytes: 512 * 16,
      ),
    );

    final historyPath = p.join(tempDir.path, 'history.json');
    final container = ProviderContainer(
      overrides: [
        historyStoreServiceProvider.overrideWithValue(
          HistoryStoreService(overrideFilePath: historyPath),
        ),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(batchControllerProvider.notifier);
    await controller.setOutputDirectory(outDir.path);
    await controller.importPaths([okPath, existingPath, missingPath]);

    // Simulate file vanishing before batch execution to trigger a real failure.
    await File(missingPath).delete();

    await controller.startOrCancelBatch();

    final state = container.read(batchControllerProvider);
    expect(state.isRunning, isFalse);

    final okTask = state.tasks.firstWhere((t) => t.fileName == 'OkGame.3ds');
    final skippedTask =
        state.tasks.firstWhere((t) => t.fileName == 'ExistingGame.3ds');
    final failTask = state.tasks.firstWhere(
      (t) => t.fileName == 'MissingAfterImport.3ds',
    );

    expect(okTask.status, TaskStatus.completed);
    expect(skippedTask.status, TaskStatus.skipped);
    expect(skippedTask.outputPath, existingOut);
    expect(failTask.status, TaskStatus.failed);
    expect(await File(existingOut).readAsString(), 'DO_NOT_OVERWRITE');

    final history = await HistoryStoreService(
      overrideFilePath: historyPath,
    ).loadRecords();
    expect(history.length, 1);
    expect(history.first.successCount, 2); // 1 completed + 1 skipped
    expect(history.first.failedCount, 1);
    expect(history.first.failedTasks.length, 1);
    expect(history.first.failedTasks.first.fileName, 'MissingAfterImport.3ds');
  });

  test('Mid-flight cancellation stops worker cleanly, cleans temp files, and preserves source', () async {
    final adapter = NativeCoreAdapter.tryCreate();
    expect(adapter, isNotNull);

    final outDir = Directory(p.join(tempDir.path, 'out'));
    await outDir.create();

    // 16 MiB synthetic ROM so cancellation can reliably fire mid-stream
    final big1Path = p.join(tempDir.path, 'LargeCancel1.3ds');
    final big2Path = p.join(tempDir.path, 'LargeCancel2.3ds');
    final bigBytes = _buildLargeFixedKeyNcsd(
      titleIdHex: '0004000000197100',
      romfsSizeBytes: 16 * 1024 * 1024,
    );
    await File(big1Path).writeAsBytes(bigBytes);
    await File(big2Path).writeAsBytes(bigBytes);

    final historyPath = p.join(tempDir.path, 'history.json');
    final container = ProviderContainer(
      overrides: [
        historyStoreServiceProvider.overrideWithValue(
          HistoryStoreService(overrideFilePath: historyPath),
        ),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(batchControllerProvider.notifier);
    await controller.setOutputDirectory(outDir.path);
    await controller.importPaths([big1Path, big2Path]);

    final batchFuture = controller.startOrCancelBatch();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await controller.startOrCancelBatch(); // Cancel while running
    await batchFuture;

    final state = container.read(batchControllerProvider);
    expect(state.isRunning, isFalse);
    expect(
      state.tasks.any((t) => t.status == TaskStatus.cancelled),
      isTrue,
    );
    expect(File(big1Path).existsSync(), isTrue);
    expect(File(big2Path).existsSync(), isTrue);

    // No stray .tmp files left in output directory
    final leftoverTmps = outDir
        .listSync()
        .where((e) => p.basename(e.path).contains('.tmp.'))
        .toList();
    expect(leftoverTmps, isEmpty);
  });
}
