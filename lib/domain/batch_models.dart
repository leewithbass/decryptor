enum TitleKind {
  base('本体'),
  update('更新'),
  dlc('DLC'),
  unknown('未知');

  const TitleKind(this.label);
  final String label;

  static TitleKind fromName(String? value) {
    return TitleKind.values.firstWhere(
      (e) => e.name == value,
      orElse: () => TitleKind.unknown,
    );
  }
}

enum ContainerFormat {
  cia('CIA'),
  ncsd('CCI / 3DS (NCSD)'),
  ncch('NCCH'),
  unknown('未知');

  const ContainerFormat(this.label);
  final String label;

  static ContainerFormat fromName(String? value) {
    return ContainerFormat.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ContainerFormat.unknown,
    );
  }
}

enum EncryptionState {
  encrypted('已加密'),
  decrypted('未加密'),
  unknown('未知');

  const EncryptionState(this.label);
  final String label;

  static EncryptionState fromName(String? value) {
    return EncryptionState.values.firstWhere(
      (e) => e.name == value,
      orElse: () => EncryptionState.unknown,
    );
  }
}

enum TaskStatus {
  waiting('等待中'),
  parsing('解析中'),
  processing('处理中'),
  verifying('验证中'),
  completed('已完成'),
  skipped('已跳过'),
  failed('失败'),
  cancelled('已取消');

  const TaskStatus(this.label);
  final String label;

  bool get isActive =>
      this == TaskStatus.parsing ||
      this == TaskStatus.processing ||
      this == TaskStatus.verifying;

  bool get isTerminal =>
      this == TaskStatus.completed ||
      this == TaskStatus.skipped ||
      this == TaskStatus.failed ||
      this == TaskStatus.cancelled;
}

enum OutputFormat {
  auto('自动识别（推荐）'),
  cci('解密 CCI (.cci)'),
  cia('解密 CIA (.cia)');

  const OutputFormat(this.label);
  final String label;

  static OutputFormat fromName(String? value) {
    return OutputFormat.values.firstWhere(
      (e) => e.name == value,
      orElse: () => OutputFormat.auto,
    );
  }
}

String formatByteSize(int bytes) {
  if (bytes < 0) return '未知';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) {
    return mb >= 100
        ? '${mb.round()} MB'
        : '${mb.toStringAsFixed(1)} MB';
  }
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

class ProbeResult {
  const ProbeResult({
    required this.isValid,
    required this.containerFormat,
    required this.kind,
    required this.titleId,
    required this.version,
    required this.encryption,
    required this.sizeBytes,
    this.errorReason,
  });

  final bool isValid;
  final ContainerFormat containerFormat;
  final TitleKind kind;
  final String titleId;
  final String version;
  final EncryptionState encryption;
  final int sizeBytes;
  final String? errorReason;
}

class InvalidFileReport {
  const InvalidFileReport({
    required this.path,
    required this.reason,
  });

  final String path;
  final String reason;
}

class ImportReport {
  const ImportReport({
    this.addedTasks = const [],
    this.duplicateCount = 0,
    this.ignoredExtensionCount = 0,
    this.symlinkLoopCount = 0,
    this.invalidFiles = const [],
  });

  final List<BatchTask> addedTasks;
  final int duplicateCount;
  final int ignoredExtensionCount;
  final int symlinkLoopCount;
  final List<InvalidFileReport> invalidFiles;
}

class OutputPreflightResult {
  const OutputPreflightResult({
    required this.writable,
    this.freeBytes,
    this.conflictingNames = const [],
    this.errorMessage,
  });

  final bool writable;
  final int? freeBytes;
  final List<String> conflictingNames;
  final String? errorMessage;
}

class BatchTask {
  const BatchTask({
    required this.id,
    required this.path,
    required this.fileName,
    required this.kind,
    required this.sizeBytes,
    required this.sizeDisplay,
    required this.titleId,
    required this.version,
    required this.status,
    required this.progress,
    required this.selected,
    this.containerFormat = ContainerFormat.unknown,
    this.encryption = EncryptionState.unknown,
    this.errorMessage,
    this.outputPath,
  });

  final String id;
  final String path;
  final String fileName;
  final TitleKind kind;
  final int sizeBytes;
  final String sizeDisplay;
  final String titleId;
  final String version;
  final TaskStatus status;
  final double progress;
  final bool selected;
  final ContainerFormat containerFormat;
  final EncryptionState encryption;
  final String? errorMessage;
  final String? outputPath;

  BatchTask copyWith({
    String? id,
    String? path,
    String? fileName,
    TitleKind? kind,
    int? sizeBytes,
    String? sizeDisplay,
    String? titleId,
    String? version,
    TaskStatus? status,
    double? progress,
    bool? selected,
    ContainerFormat? containerFormat,
    EncryptionState? encryption,
    String? errorMessage,
    String? outputPath,
    bool clearError = false,
  }) {
    return BatchTask(
      id: id ?? this.id,
      path: path ?? this.path,
      fileName: fileName ?? this.fileName,
      kind: kind ?? this.kind,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      sizeDisplay: sizeDisplay ?? this.sizeDisplay,
      titleId: titleId ?? this.titleId,
      version: version ?? this.version,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      selected: selected ?? this.selected,
      containerFormat: containerFormat ?? this.containerFormat,
      encryption: encryption ?? this.encryption,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      outputPath: outputPath ?? this.outputPath,
    );
  }

  Map<String, dynamic> toHistoryJson() {
    return {
      'id': id,
      'path': path,
      'fileName': fileName,
      'kind': kind.name,
      'sizeBytes': sizeBytes,
      'sizeDisplay': sizeDisplay,
      'titleId': titleId,
      'version': version,
      'containerFormat': containerFormat.name,
      'encryption': encryption.name,
      'errorMessage': errorMessage,
      'outputPath': outputPath,
    };
  }

  factory BatchTask.fromHistoryJson(Map<String, dynamic> json) {
    final sizeBytes = (json['sizeBytes'] as num?)?.toInt() ?? 0;
    return BatchTask(
      id: (json['id'] as String?) ?? '',
      path: (json['path'] as String?) ?? '',
      fileName: (json['fileName'] as String?) ?? '',
      kind: TitleKind.fromName(json['kind'] as String?),
      sizeBytes: sizeBytes,
      sizeDisplay: (json['sizeDisplay'] as String?) ?? formatByteSize(sizeBytes),
      titleId: (json['titleId'] as String?) ?? '未知',
      version: (json['version'] as String?) ?? '未知',
      status: TaskStatus.failed,
      progress: 0.0,
      selected: true,
      containerFormat: ContainerFormat.fromName(json['containerFormat'] as String?),
      encryption: EncryptionState.fromName(json['encryption'] as String?),
      errorMessage: json['errorMessage'] as String?,
      outputPath: json['outputPath'] as String?,
    );
  }
}

class OutputConfig {
  const OutputConfig({
    this.format = OutputFormat.auto,
    this.outputDirectory = r'D:\3DS\Decrypted',
    this.keepOriginal = true,
    this.verifyOutput = true,
    this.organizeByKind = false,
  });

  final OutputFormat format;
  final String outputDirectory;

  /// Fixed to true in v0.1 per PLAN.md.
  final bool keepOriginal;

  /// Capability-gated until M3 verification passes.
  final bool verifyOutput;

  /// Capability-gated until M3 classification passes.
  final bool organizeByKind;

  OutputConfig copyWith({
    OutputFormat? format,
    String? outputDirectory,
    bool? verifyOutput,
    bool? organizeByKind,
  }) {
    return OutputConfig(
      format: format ?? this.format,
      outputDirectory: outputDirectory ?? this.outputDirectory,
      keepOriginal: true,
      verifyOutput: verifyOutput ?? this.verifyOutput,
      organizeByKind: organizeByKind ?? this.organizeByKind,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'format': format.name,
      'outputDirectory': outputDirectory,
      'keepOriginal': true,
      'verifyOutput': verifyOutput,
      'organizeByKind': organizeByKind,
    };
  }

  factory OutputConfig.fromJson(Map<String, dynamic> json) {
    final dir = (json['outputDirectory'] as String?)?.trim();
    return OutputConfig(
      format: OutputFormat.fromName(json['format'] as String?),
      outputDirectory: (dir != null && dir.isNotEmpty)
          ? dir
          : r'D:\3DS\Decrypted',
      keepOriginal: true,
      verifyOutput: (json['verifyOutput'] as bool?) ?? true,
      organizeByKind: (json['organizeByKind'] as bool?) ?? false,
    );
  }
}

class BatchProgressSummary {
  const BatchProgressSummary({
    required this.progressFraction,
    required this.completedCount,
    required this.totalCount,
    required this.etaText,
    required this.finishTimeText,
    required this.finishRelativeText,
  });

  /// Single source of truth in 0.0..1.0 shared by circular ring and progress bar.
  final double progressFraction;
  final int completedCount;
  final int totalCount;
  final String etaText;
  final String finishTimeText;
  final String finishRelativeText;

  double get progressPercent => (progressFraction.clamp(0.0, 1.0)) * 100.0;
}

class HistoryRecord {
  const HistoryRecord({
    required this.id,
    required this.batchTime,
    required this.successCount,
    required this.failedCount,
    required this.cancelledCount,
    required this.outputDirectory,
    required this.formatLabel,
    required this.durationText,
    required this.details,
    this.failedTasks = const [],
    this.logLines = const [],
  });

  final String id;
  final String batchTime;
  final int successCount;
  final int failedCount;
  final int cancelledCount;
  final String outputDirectory;
  final String formatLabel;
  final String durationText;
  final String details;
  final List<BatchTask> failedTasks;
  final List<String> logLines;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'batchTime': batchTime,
      'successCount': successCount,
      'failedCount': failedCount,
      'cancelledCount': cancelledCount,
      'outputDirectory': outputDirectory,
      'formatLabel': formatLabel,
      'durationText': durationText,
      'details': details,
      'failedTasks': failedTasks.map((t) => t.toHistoryJson()).toList(),
      'logLines': logLines,
    };
  }

  factory HistoryRecord.fromJson(Map<String, dynamic> json) {
    final rawFailed = json['failedTasks'];
    final failed = <BatchTask>[];
    if (rawFailed is List) {
      for (final item in rawFailed) {
        if (item is Map<String, dynamic>) {
          failed.add(BatchTask.fromHistoryJson(item));
        } else if (item is Map) {
          failed.add(
            BatchTask.fromHistoryJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final rawLogs = json['logLines'];
    final logs = <String>[];
    if (rawLogs is List) {
      for (final entry in rawLogs) {
        if (entry is String) logs.add(entry);
      }
    }

    return HistoryRecord(
      id: (json['id'] as String?) ?? '',
      batchTime: (json['batchTime'] as String?) ?? '未知时间',
      successCount: (json['successCount'] as num?)?.toInt() ?? 0,
      failedCount: (json['failedCount'] as num?)?.toInt() ?? 0,
      cancelledCount: (json['cancelledCount'] as num?)?.toInt() ?? 0,
      outputDirectory: (json['outputDirectory'] as String?) ?? '',
      formatLabel: (json['formatLabel'] as String?) ?? '自动识别（推荐）',
      durationText: (json['durationText'] as String?) ?? '--:--:--',
      details: (json['details'] as String?) ?? '',
      failedTasks: failed,
      logLines: logs,
    );
  }
}
