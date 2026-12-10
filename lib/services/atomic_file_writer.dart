import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

/// Writes UTF-8 text atomically using a temporary file in the same directory
/// followed by rename/replace.
Future<void> writeStringAtomically(String targetPath, String content) async {
  final targetFile = File(targetPath);
  final parentDir = targetFile.parent;
  if (!await parentDir.exists()) {
    await parentDir.create(recursive: true);
  }

  final rand = Random().nextInt(1 << 30);
  final tempPath = p.join(
    parentDir.path,
    '.${p.basename(targetPath)}.tmp.$pid.$rand',
  );
  final tempFile = File(tempPath);

  try {
    await tempFile.writeAsString(content, flush: true);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tempFile.rename(targetPath);
  } finally {
    if (await tempFile.exists()) {
      try {
        await tempFile.delete();
      } catch (_) {}
    }
  }
}
