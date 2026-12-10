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

Uint8List _buildMinimalValidDecryptedNcsd({
  required String titleIdHex,
}) {
  const headerSize = 0x4000;
  const ncchSize = 0x400; // 2 media units
  final bytes = Uint8List(headerSize + ncchSize);

  bytes.setRange(0x100, 0x104, 'NCSD'.codeUnits);
  final totalUnits = (headerSize + ncchSize) ~/ 512;
  bytes[0x104] = totalUnits & 0xFF;
  bytes[0x105] = (totalUnits >> 8) & 0xFF;
  bytes[0x120] = 0x20; // part0 offset = 32 units (0x4000)
  bytes[0x124] = 0x02; // part0 size = 2 units (0x400)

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
  bytes[headerSize + 0x104] = 0x02;
  bytes[headerSize + 0x18F] = 0x04; // NoCrypto
  return bytes;
}

Uint8List _buildMinimalEncryptedFixedKeyNcsd({
  required String titleIdHex,
}) {
  // Uses fixed-key all-zero key (flags[7] & 1) with empty sections so
  // decryption is deterministic without duplicating AES-CTR in Dart test helpers.
  final bytes = _buildMinimalValidDecryptedNcsd(titleIdHex: titleIdHex);
  const headerSize = 0x4000;
  bytes[headerSize + 0x18F] = 0x01; // Fixed-key encrypted, zero sections
  return bytes;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('decryptor_m3_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('NativeCoreAdapter loads decryptor_core DLL and probes + runs worker isolate job', () async {
    final adapter = NativeCoreAdapter.tryCreate();
    expect(
      adapter,
      isNotNull,
      reason: 'native/target/release/decryptor_core.dll must be built before M3 Dart FFI tests',
    );

    final outDir = Directory(p.join(tempDir.path, 'out'));
    await outDir.create();

    final encCciPath = p.join(tempDir.path, '中文 样本.cci');
    await File(encCciPath).writeAsBytes(
      _buildMinimalEncryptedFixedKeyNcsd(titleIdHex: '0004000000055E00'),
    );

    final dec3dsPath = p.join(tempDir.path, 'AlreadyDec.3ds');
    await File(dec3dsPath).writeAsBytes(
      _buildMinimalValidDecryptedNcsd(titleIdHex: '0004000000055E00'),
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
    final report = await controller.importPaths([encCciPath, dec3dsPath]);
    expect(report, isNotNull);
    expect(report!.addedTasks.length, 2);

    // Check native probe classification
    final encTask = container
        .read(batchControllerProvider)
        .tasks
        .firstWhere((t) => t.fileName == '中文 样本.cci');
    expect(encTask.encryption, EncryptionState.encrypted);
    expect(encTask.kind, TitleKind.base);
    expect(encTask.titleId, '0004000000055E00');

    final decTask = container
        .read(batchControllerProvider)
        .tasks
        .firstWhere((t) => t.fileName == 'AlreadyDec.3ds');
    expect(decTask.encryption, EncryptionState.decrypted);

    // Execute real batch via worker isolate FFI
    await controller.startOrCancelBatch();

    final after = container.read(batchControllerProvider);
    expect(after.isRunning, isFalse);

    final doneEnc = after.tasks.firstWhere((t) => t.id == encTask.id);
    expect(doneEnc.status, TaskStatus.completed);
    expect(doneEnc.outputPath, isNotNull);
    expect(File(doneEnc.outputPath!).existsSync(), isTrue);

    // Source file kept intact
    expect(File(encCciPath).existsSync(), isTrue);

    // Probing decrypted output confirms NoCrypto
    final outProbe = adapter!.probeFile(doneEnc.outputPath!);
    expect(outProbe.isValid, isTrue);
    expect(outProbe.encryption, EncryptionState.decrypted);

    // Already decrypted input was skipped cleanly
    final doneDec = after.tasks.firstWhere((t) => t.id == decTask.id);
    expect(doneDec.status, TaskStatus.skipped);

    // History persisted to disk
    final persisted = await HistoryStoreService(
      overrideFilePath: historyPath,
    ).loadRecords();
    expect(persisted.length, 1);
    expect(persisted.first.successCount, 2);
    expect(persisted.first.failedCount, 0);
  });
}
