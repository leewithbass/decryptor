enum TitleKind {
  base('本体'),
  update('更新'),
  dlc('DLC'),
  unknown('未知');

  const TitleKind(this.label);
  final String label;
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
    this.errorMessage,
    this.outputPath,
    this.isMock = true,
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
  final String? errorMessage;
  final String? outputPath;
  final bool isMock;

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
    String? errorMessage,
    String? outputPath,
    bool? isMock,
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
      errorMessage: errorMessage ?? this.errorMessage,
      outputPath: outputPath ?? this.outputPath,
      isMock: isMock ?? this.isMock,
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
}
