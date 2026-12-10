import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../domain/batch_models.dart';
import '../native/native_core_adapter.dart';

/// Probes 3DS CIA / NCSD (.3ds/.cci) / NCCH files via the native C ABI when
/// available, with a pure-Dart header parser fallback.
class RomProbeService {
  const RomProbeService({this.nativeAdapter});

  final NativeCoreAdapter? nativeAdapter;

  static const Set<String> supportedExtensions = {'.cia', '.cci', '.3ds'};

  static bool hasSupportedExtension(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return supportedExtensions.contains(ext);
  }

  Future<ProbeResult> probeFile(String filePath) async {
    final adapter = nativeAdapter ?? NativeCoreAdapter.tryCreate();
    if (adapter != null) {
      return adapter.probeFile(filePath);
    }
    return _probeFilePureDart(filePath);
  }

  Future<ProbeResult> _probeFilePureDart(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return const ProbeResult(
        isValid: false,
        containerFormat: ContainerFormat.unknown,
        kind: TitleKind.unknown,
        titleId: '未知',
        version: '未知',
        encryption: EncryptionState.unknown,
        sizeBytes: 0,
        errorReason: '文件不存在',
      );
    }

    RandomAccessFile? raf;
    try {
      final stat = await file.stat();
      final sizeBytes = stat.size;
      if (sizeBytes < 32) {
        return ProbeResult(
          isValid: false,
          containerFormat: ContainerFormat.unknown,
          kind: TitleKind.unknown,
          titleId: '未知',
          version: '未知',
          encryption: EncryptionState.unknown,
          sizeBytes: sizeBytes,
          errorReason: '文件过小或已截断（不足 32 字节）',
        );
      }

      raf = await file.open(mode: FileMode.read);
      final header512 = await _readAt(
        raf,
        0,
        sizeBytes >= 512 ? 512 : sizeBytes,
      );

      // 1. Check NCSD / NCCH magic at offset 0x100 (256)
      if (header512.length >= 512) {
        final magic = String.fromCharCodes(header512.sublist(0x100, 0x104));
        if (magic == 'NCSD') {
          return await _probeNcsd(raf, header512, sizeBytes);
        }
        if (magic == 'NCCH') {
          return _probeSingleNcch(header512, sizeBytes);
        }
      }

      // 2. Check CIA header layout (does not trust extension alone, though validates CIA structure)
      final ciaHeaderSize = _readUint32LE(header512, 0);
      final ciaType = _readUint16LE(header512, 4);
      final ciaVersion = _readUint16LE(header512, 6);
      if (ciaHeaderSize >= 0x20 &&
          ciaHeaderSize <= 0x10000 &&
          ciaVersion == 0 &&
          (ciaType == 0 || ciaType == 0xFFFF)) {
        return await _probeCia(raf, header512, sizeBytes);
      }

      return ProbeResult(
        isValid: false,
        containerFormat: ContainerFormat.unknown,
        kind: TitleKind.unknown,
        titleId: '未知',
        version: '未知',
        encryption: EncryptionState.unknown,
        sizeBytes: sizeBytes,
        errorReason: '文件头无效或不是受支持的 CIA / NCSD / NCCH 格式',
      );
    } on FileSystemException catch (e) {
      return ProbeResult(
        isValid: false,
        containerFormat: ContainerFormat.unknown,
        kind: TitleKind.unknown,
        titleId: '未知',
        version: '未知',
        encryption: EncryptionState.unknown,
        sizeBytes: 0,
        errorReason: '无法读取文件：${e.message}',
      );
    } finally {
      await raf?.close();
    }
  }

  Future<ProbeResult> _probeNcsd(
    RandomAccessFile raf,
    Uint8List ncsdHeader,
    int sizeBytes,
  ) async {
    final mediaSizeUnits = _readUint32LE(ncsdHeader, 0x104);
    final ncsdTitleIdBytes = _reversedBytes(ncsdHeader.sublist(0x108, 0x110));
    var titleId = _isAllZero(ncsdTitleIdBytes)
        ? '未知'
        : _toHexUpper(ncsdTitleIdBytes);

    final part0OffsetUnits = _readUint32LE(ncsdHeader, 0x120);
    final part0SizeUnits = _readUint32LE(ncsdHeader, 0x124);
    if (part0OffsetUnits == 0 || part0SizeUnits == 0) {
      return ProbeResult(
        isValid: false,
        containerFormat: ContainerFormat.ncsd,
        kind: _classifyTitleId(titleId),
        titleId: titleId,
        version: '未知',
        encryption: EncryptionState.unknown,
        sizeBytes: sizeBytes,
        errorReason: 'NCSD 主分区偏移无效或头部损坏',
      );
    }

    final part0Offset = part0OffsetUnits * 512;
    if (part0Offset + 512 > sizeBytes) {
      return ProbeResult(
        isValid: false,
        containerFormat: ContainerFormat.ncsd,
        kind: _classifyTitleId(titleId),
        titleId: titleId,
        version: '未知',
        encryption: EncryptionState.unknown,
        sizeBytes: sizeBytes,
        errorReason: 'NCSD 文件已截断（主分区超出文件末尾）',
      );
    }

    final ncch0 = await _readAt(raf, part0Offset, 512);
    final ncchMagic = String.fromCharCodes(ncch0.sublist(0x100, 0x104));
    if (ncchMagic != 'NCCH') {
      return ProbeResult(
        isValid: false,
        containerFormat: ContainerFormat.ncsd,
        kind: _classifyTitleId(titleId),
        titleId: titleId,
        version: '未知',
        encryption: EncryptionState.unknown,
        sizeBytes: sizeBytes,
        errorReason: 'NCSD 主分区缺少有效 NCCH 头部',
      );
    }

    if (titleId == '未知') {
      final progId = _reversedBytes(ncch0.sublist(0x118, 0x120));
      if (!_isAllZero(progId)) {
        titleId = _toHexUpper(progId);
      }
    }

    final flags7 = ncch0[0x18F];
    final encryption = (flags7 & 0x04) != 0
        ? EncryptionState.decrypted
        : EncryptionState.encrypted;

    final declaredBytes = mediaSizeUnits * 512;
    final truncatedError = (declaredBytes > 0 && sizeBytes < part0Offset + part0SizeUnits * 512)
        ? 'NCSD 分区数据不完整（文件可能截断）'
        : null;

    return ProbeResult(
      isValid: truncatedError == null,
      containerFormat: ContainerFormat.ncsd,
      kind: _classifyTitleId(titleId),
      titleId: titleId,
      version: 'v0',
      encryption: encryption,
      sizeBytes: sizeBytes,
      errorReason: truncatedError,
    );
  }

  ProbeResult _probeSingleNcch(Uint8List ncch, int sizeBytes) {
    final ncchSizeUnits = _readUint32LE(ncch, 0x104);
    final progId = _reversedBytes(ncch.sublist(0x118, 0x120));
    final tid = _reversedBytes(ncch.sublist(0x108, 0x110));
    final chosen = !_isAllZero(progId) ? progId : tid;
    final titleId = _isAllZero(chosen) ? '未知' : _toHexUpper(chosen);

    final flags7 = ncch[0x18F];
    final encryption = (flags7 & 0x04) != 0
        ? EncryptionState.decrypted
        : EncryptionState.encrypted;

    final expectedBytes = ncchSizeUnits * 512;
    final truncated = expectedBytes > 0 && sizeBytes < expectedBytes;

    return ProbeResult(
      isValid: !truncated,
      containerFormat: ContainerFormat.ncch,
      kind: _classifyTitleId(titleId),
      titleId: titleId,
      version: 'v0',
      encryption: encryption,
      sizeBytes: sizeBytes,
      errorReason: truncated ? 'NCCH 文件已截断' : null,
    );
  }

  Future<ProbeResult> _probeCia(
    RandomAccessFile raf,
    Uint8List header,
    int sizeBytes,
  ) async {
    final headerSize = _readUint32LE(header, 0x00);
    final caChainSize = _readUint32LE(header, 0x08);
    final tikSize = _readUint32LE(header, 0x0C);
    final tmdSize = _readUint32LE(header, 0x10);
    final metaSize = _readUint32LE(header, 0x14);
    final contentSize = _readUint64LE(header, 0x18);

    final caChainOff = _align64(headerSize);
    final tikOff = _align64(caChainOff + caChainSize);
    final tmdOff = _align64(tikOff + tikSize);
    final contentOff = _align64(tmdOff + tmdSize);

    if (tmdSize < 0xB04 + 48 || contentOff > sizeBytes) {
      return ProbeResult(
        isValid: false,
        containerFormat: ContainerFormat.cia,
        kind: TitleKind.unknown,
        titleId: '未知',
        version: '未知',
        encryption: EncryptionState.unknown,
        sizeBytes: sizeBytes,
        errorReason: 'CIA 头部或内容长度与文件大小不匹配（可能截断或损坏）',
      );
    }

    // Read the Ticket Title ID, if present, and the TMD header.
    String titleId = '未知';
    if (tikSize >= 0x1E4) {
      final tikTid = await _readAt(raf, tikOff + 0x140 + 0x9C, 8);
      if (!_isAllZero(tikTid)) {
        titleId = _toHexUpper(tikTid);
      }
    }

    final tmdHeader = await _readAt(raf, tmdOff, 0x200);
    final tmdTid = tmdHeader.sublist(0x18C, 0x194);
    if (titleId == '未知' && !_isAllZero(tmdTid)) {
      titleId = _toHexUpper(tmdTid);
    }

    final titleVersion = _readUint16BE(tmdHeader, 0x1DC);
    final contentCount = _readUint16BE(tmdHeader, 0x1DE);
    final versionText = 'v$titleVersion';

    if (contentCount == 0 || tmdSize < 0xB04 + contentCount * 48) {
      return ProbeResult(
        isValid: false,
        containerFormat: ContainerFormat.cia,
        kind: _classifyTitleId(titleId),
        titleId: titleId,
        version: versionText,
        encryption: EncryptionState.unknown,
        sizeBytes: sizeBytes,
        errorReason: 'CIA TMD 内容表无效或截断',
      );
    }

    final bitmap = headerSize >= 0x2020
        ? await _readAt(raf, 0x20, 0x2000)
        : Uint8List(0);
    final records = ByteData.sublistView(
      await _readAt(raf, tmdOff + 0xB04, contentCount * 48),
    );
    final (encryption, errorReason) = await _inspectCiaContents(
      raf,
      bitmap: bitmap,
      records: records,
      contentStart: contentOff,
      contentSize: contentSize,
      metaSize: metaSize,
      fileSize: sizeBytes,
    );

    return ProbeResult(
      isValid: errorReason == null,
      containerFormat: ContainerFormat.cia,
      kind: _classifyTitleId(titleId),
      titleId: titleId,
      version: versionText,
      encryption: encryption,
      sizeBytes: sizeBytes,
      errorReason: errorReason,
    );
  }

  Future<(EncryptionState, String?)> _inspectCiaContents(
    RandomAccessFile raf, {
    required Uint8List bitmap,
    required ByteData records,
    required int contentStart,
    required int contentSize,
    required int metaSize,
    required int fileSize,
  }) async {
    final hasIndex = bitmap.any((byte) => byte != 0);
    var end = contentStart;
    var nextOffset = contentStart;
    var presentCount = 0;
    var encrypted = false;
    var unknown = false;
    for (var record = 0; record < records.lengthInBytes; record += 48) {
      final index = records.getUint16(record + 4);
      if (hasIndex && (bitmap[index ~/ 8] & (0x80 >> (index % 8))) == 0) {
        continue;
      }
      final size = records.getUint64(record + 8);
      if (size < 0 || size > fileSize - nextOffset) {
        return (EncryptionState.unknown, 'CIA 内容分区 $index 超出文件末尾');
      }
      end = nextOffset + size;
      presentCount++;
      if ((records.getUint16(record + 6) & 0x01) != 0) {
        encrypted = true;
      } else if (size >= 512) {
        final ncch = await _readAt(raf, nextOffset, 512);
        if (String.fromCharCodes(ncch.sublist(0x100, 0x104)) == 'NCCH') {
          encrypted = encrypted || (ncch[0x18F] & 0x04) == 0;
        } else {
          unknown = true;
        }
      } else {
        unknown = true;
      }
      nextOffset = _align64(end);
    }

    // Recover an overstated size only when the complete TMD layout reaches EOF.
    if (contentSize < 0 || contentSize > fileSize - contentStart) {
      final endsAtEof = metaSize == 0
          ? (end == fileSize || nextOffset == fileSize)
          : nextOffset + metaSize == fileSize;
      if (presentCount != records.lengthInBytes ~/ 48 ||
          end == contentStart ||
          !endsAtEof) {
        return (EncryptionState.unknown, 'CIA 内容长度与文件大小不匹配（可能截断或损坏）');
      }
    }

    final encryption = encrypted
        ? EncryptionState.encrypted
        : (unknown || presentCount == 0)
        ? EncryptionState.unknown
        : EncryptionState.decrypted;
    return (encryption, null);
  }

  static TitleKind _classifyTitleId(String titleId) {
    final upper = titleId.toUpperCase();
    if (upper.startsWith('00040000')) return TitleKind.base;
    if (upper.startsWith('0004000E')) return TitleKind.update;
    if (upper.startsWith('0004008C')) return TitleKind.dlc;
    return TitleKind.unknown;
  }

  Future<Uint8List> _readAt(RandomAccessFile raf, int offset, int length) async {
    await raf.setPosition(offset);
    final bytes = await raf.read(length);
    if (bytes.length < length) {
      throw const FileSystemException('读取字节不足（文件可能截断）');
    }
    return bytes;
  }

  static int _align64(int value) => (value + 63) & ~63;

  static int _readUint16LE(Uint8List b, int offset) =>
      b[offset] | (b[offset + 1] << 8);

  static int _readUint16BE(Uint8List b, int offset) =>
      (b[offset] << 8) | b[offset + 1];

  static int _readUint32LE(Uint8List b, int offset) =>
      b[offset] |
      (b[offset + 1] << 8) |
      (b[offset + 2] << 16) |
      (b[offset + 3] << 24);

  static int _readUint64LE(Uint8List b, int offset) {
    final lo = _readUint32LE(b, offset);
    final hi = _readUint32LE(b, offset + 4);
    return (hi << 32) | lo;
  }

  static Uint8List _reversedBytes(Uint8List input) {
    final out = Uint8List(input.length);
    for (var i = 0; i < input.length; i++) {
      out[i] = input[input.length - 1 - i];
    }
    return out;
  }

  static bool _isAllZero(List<int> bytes) {
    for (final v in bytes) {
      if (v != 0) return false;
    }
    return true;
  }

  static String _toHexUpper(List<int> bytes) {
    final sb = StringBuffer();
    for (final v in bytes) {
      sb.write(v.toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    return sb.toString();
  }
}
