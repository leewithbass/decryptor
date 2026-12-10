import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/batch_models.dart';
import '../../services/file_scan_service.dart';
import '../../services/platform_shell_service.dart';
import '../../services/task_manifest_service.dart';

final fileScanServiceProvider = Provider<FileScanService>(
  (ref) => FileScanService(),
);

final taskManifestServiceProvider = Provider<TaskManifestService>(
  (ref) => TaskManifestService(scanService: ref.read(fileScanServiceProvider)),
);

final platformShellServiceProvider = Provider<PlatformShellService>(
  (ref) => const PlatformShellService(),
);

class BatchState {
  const BatchState({
    required this.tasks,
    required this.outputConfig,
    required this.isRunning,
    required this.isScanning,
    required this.summary,
    this.preflight,
    this.lastInvalidFiles = const [],
    this.bannerMessage,
  });

  final List<BatchTask> tasks;
  final OutputConfig outputConfig;
  final bool isRunning;
  final bool isScanning;
  final BatchProgressSummary summary;
  final OutputPreflightResult? preflight;
  final List<InvalidFileReport> lastInvalidFiles;
  final String? bannerMessage;

  BatchState copyWith({
    List<BatchTask>? tasks,
    OutputConfig? outputConfig,
    bool? isRunning,
    bool? isScanning,
    BatchProgressSummary? summary,
    OutputPreflightResult? preflight,
    List<InvalidFileReport>? lastInvalidFiles,
    String? bannerMessage,
    bool clearBanner = false,
    bool clearPreflight = false,
  }) {
    return BatchState(
      tasks: tasks ?? this.tasks,
      outputConfig: outputConfig ?? this.outputConfig,
      isRunning: isRunning ?? this.isRunning,
      isScanning: isScanning ?? this.isScanning,
      summary: summary ?? this.summary,
      preflight: clearPreflight ? null : (preflight ?? this.preflight),
      lastInvalidFiles: lastInvalidFiles ?? this.lastInvalidFiles,
      bannerMessage: clearBanner ? null : (bannerMessage ?? this.bannerMessage),
    );
  }
}

final batchControllerProvider = NotifierProvider<BatchController, BatchState>(
  BatchController.new,
);

class BatchController extends Notifier<BatchState> {
  @override
  BatchState build() {
    return const BatchState(
      tasks: [],
      outputConfig: OutputConfig(),
      isRunning: false,
      isScanning: false,
      summary: BatchProgressSummary(
        progressFraction: 0.0,
        completedCount: 0,
        totalCount: 0,
        etaText: '--:--:--',
        finishTimeText: '--:--',
        finishRelativeText: '(暂无任务)',
      ),
    );
  }

  FileScanService get _scanService => ref.read(fileScanServiceProvider);
  TaskManifestService get _manifestService =>
      ref.read(taskManifestServiceProvider);
  PlatformShellService get _shellService =>
      ref.read(platformShellServiceProvider);

  void dismissBanner() {
    if (state.bannerMessage != null || state.lastInvalidFiles.isNotEmpty) {
      state = state.copyWith(clearBanner: true, lastInvalidFiles: const []);
    }
  }

  void toggleTaskSelected(String id, bool selected) {
    if (state.isRunning) return;
    final updated = [
      for (final t in state.tasks)
        if (t.id == id) t.copyWith(selected: selected) else t,
    ];
    state = state.copyWith(tasks: updated);
  }

  void toggleAllSelected(bool? value) {
    if (state.isRunning || state.tasks.isEmpty) return;
    final nextSelected = value ?? false;
    final updated = [
      for (final t in state.tasks) t.copyWith(selected: nextSelected),
    ];
    state = state.copyWith(tasks: updated);
  }

  Future<void> pickAndAddFiles() async {
    if (state.isRunning || state.isScanning) return;
    final files = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '3DS ROM / CIA 文件',
          extensions: ['cia', 'cci', '3ds'],
        ),
      ],
      confirmButtonText: '添加',
    );
    if (files.isEmpty) return;
    await importPaths(files.map((f) => f.path).toList());
  }

  Future<void> pickAndAddDirectory() async {
    if (state.isRunning || state.isScanning) return;
    final directory = await getDirectoryPath(confirmButtonText: '导入目录');
    if (directory == null || directory.isEmpty) return;
    await importPaths([directory]);
  }

  Future<ImportReport?> importPaths(List<String> paths) async {
    if (state.isRunning || paths.isEmpty) return null;

    state = state.copyWith(isScanning: true);
    try {
      final existingKeys = {
        for (final t in state.tasks) _scanService.normalizePathKey(t.path),
      };
      final report = await _scanService.scanMixedPaths(
        paths,
        existingPathKeys: existingKeys,
      );

      final updatedTasks = [...state.tasks, ...report.addedTasks];
      final preflight = await _runPreflight(updatedTasks, state.outputConfig);

      state = state.copyWith(
        tasks: updatedTasks,
        isScanning: false,
        summary: _computeSummary(updatedTasks),
        preflight: preflight,
        lastInvalidFiles: report.invalidFiles,
        bannerMessage: _formatImportSummary(report),
      );
      return report;
    } catch (e) {
      state = state.copyWith(
        isScanning: false,
        bannerMessage: '导入扫描失败：$e',
      );
      return null;
    }
  }

  Future<void> pickAndImportManifest() async {
    if (state.isRunning || state.isScanning) return;
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '任务清单 JSON', extensions: ['json']),
      ],
      confirmButtonText: '导入',
    );
    if (file == null) return;
    await importManifestFromFile(file.path);
  }

  Future<void> importManifestFromFile(String filePath) async {
    if (state.isRunning) return;
    state = state.copyWith(isScanning: true);
    try {
      final existingKeys = {
        for (final t in state.tasks) _scanService.normalizePathKey(t.path),
      };
      final result = await _manifestService.importFromFile(
        filePath,
        existingPathKeys: existingKeys,
      );

      final updatedTasks = [...state.tasks, ...result.importReport.addedTasks];
      final preflight = await _runPreflight(updatedTasks, result.outputConfig);

      state = state.copyWith(
        tasks: updatedTasks,
        outputConfig: result.outputConfig,
        isScanning: false,
        summary: _computeSummary(updatedTasks),
        preflight: preflight,
        lastInvalidFiles: result.importReport.invalidFiles,
        bannerMessage:
            '清单导入完成（schemaVersion=1，已重新核验文件头并重置为等待状态）：${_formatImportSummary(result.importReport)}',
      );
    } on TaskManifestException catch (e) {
      state = state.copyWith(
        isScanning: false,
        bannerMessage: '导入任务失败：${e.message}',
      );
    } catch (e) {
      state = state.copyWith(
        isScanning: false,
        bannerMessage: '导入任务失败：$e',
      );
    }
  }

  Future<void> pickAndExportManifest() async {
    if (state.tasks.isEmpty) return;
    final location = await getSaveLocation(
      acceptedTypeGroups: const [
        XTypeGroup(label: '任务清单 JSON', extensions: ['json']),
      ],
      suggestedName: 'decryptor-tasks.json',
      confirmButtonText: '导出',
    );
    if (location == null) return;
    await exportManifestToFile(location.path);
  }

  Future<void> exportManifestToFile(String filePath) async {
    try {
      await _manifestService.exportToFile(
        filePath: filePath,
        tasks: state.tasks,
        outputConfig: state.outputConfig,
      );
      state = state.copyWith(
        bannerMessage:
            '已导出 ${state.tasks.length} 个任务至 $filePath（schemaVersion=1，不含任何密钥）。',
      );
    } catch (e) {
      state = state.copyWith(bannerMessage: '导出任务失败：$e');
    }
  }

  void clearTasks() {
    if (state.isRunning) return;
    state = state.copyWith(
      tasks: const [],
      summary: _computeSummary(const []),
      clearPreflight: true,
      lastInvalidFiles: const [],
      bannerMessage: '已清空列表（仅移除界面队列，未删除任何磁盘文件）。',
    );
  }

  Future<void> removeTask(String id) async {
    if (state.isRunning) return;
    final updated = state.tasks.where((t) => t.id != id).toList();
    final preflight = updated.isEmpty
        ? null
        : await _runPreflight(updated, state.outputConfig);
    state = state.copyWith(
      tasks: updated,
      summary: _computeSummary(updated),
      preflight: preflight,
      clearPreflight: updated.isEmpty,
    );
  }

  void retryTask(String id) {
    if (state.isRunning) return;
    final updated = [
      for (final t in state.tasks)
        if (t.id == id)
          t.copyWith(
            status: TaskStatus.waiting,
            progress: 0.0,
            selected: true,
            clearError: true,
          )
        else
          t,
    ];
    state = state.copyWith(
      tasks: updated,
      summary: _computeSummary(updated),
    );
  }

  Future<void> requeueTasks(List<BatchTask> tasks) async {
    if (state.isRunning || tasks.isEmpty) return;
    await importPaths(tasks.map((t) => t.path).toList());
  }

  Future<void> setOutputFormat(OutputFormat format) async {
    if (state.isRunning) return;
    final nextConfig = state.outputConfig.copyWith(format: format);
    final preflight = state.tasks.isEmpty
        ? null
        : await _runPreflight(state.tasks, nextConfig);
    state = state.copyWith(
      outputConfig: nextConfig,
      preflight: preflight,
      clearPreflight: state.tasks.isEmpty,
    );
  }

  Future<void> pickOutputDirectory() async {
    if (state.isRunning) return;
    final selectedDir = await getDirectoryPath(
      initialDirectory: state.outputConfig.outputDirectory,
      confirmButtonText: '选择输出目录',
      canCreateDirectories: true,
    );
    if (selectedDir == null || selectedDir.isEmpty) return;
    await setOutputDirectory(selectedDir);
  }

  Future<void> setOutputDirectory(String directory) async {
    if (state.isRunning) return;
    final nextConfig = state.outputConfig.copyWith(outputDirectory: directory);
    final preflight = await _runPreflight(state.tasks, nextConfig);
    state = state.copyWith(
      outputConfig: nextConfig,
      preflight: preflight,
    );
  }

  Future<void> refreshOutputPreflight() async {
    final preflight = await _runPreflight(state.tasks, state.outputConfig);
    state = state.copyWith(preflight: preflight);
  }

  Future<void> openOutputDirectory() async {
    final ok = await _shellService.openDirectory(
      state.outputConfig.outputDirectory,
    );
    if (!ok) {
      state = state.copyWith(
        bannerMessage:
            '输出目录尚不存在或无法打开：${state.outputConfig.outputDirectory}',
      );
    }
  }

  Future<void> revealTaskLocation(BatchTask task) async {
    final target = task.outputPath ?? task.path;
    final ok = await _shellService.revealFile(target);
    if (!ok) {
      state = state.copyWith(bannerMessage: '无法打开文件所在位置：$target');
    }
  }

  void startOrCancelBatch() {
    if (state.tasks.isEmpty) {
      state = state.copyWith(bannerMessage: '请先添加或拖入至少一个 CIA / CCI / 3DS 文件。');
      return;
    }
    state = state.copyWith(
      bannerMessage:
          '当前处于 M2 阶段：文件导入、头部解析与任务管理已就绪；真实解密内核将在 M3 阶段通过 FFI 接入，现阶段不会修改或写入解密文件。',
    );
  }

  Future<OutputPreflightResult> _runPreflight(
    List<BatchTask> tasks,
    OutputConfig config,
  ) {
    return _scanService.checkOutputDirectory(
      config.outputDirectory,
      tasks,
      config,
    );
  }

  static String _formatImportSummary(ImportReport report) {
    final parts = <String>['新增 ${report.addedTasks.length} 个任务'];
    if (report.duplicateCount > 0) {
      parts.add('去重跳过 ${report.duplicateCount} 个');
    }
    if (report.invalidFiles.isNotEmpty) {
      parts.add('无效/损坏 ${report.invalidFiles.length} 个');
    }
    if (report.symlinkLoopCount > 0) {
      parts.add('跳过符号链接循环 ${report.symlinkLoopCount} 处');
    }
    if (report.ignoredExtensionCount > 0) {
      parts.add('忽略非目标后缀 ${report.ignoredExtensionCount} 个');
    }
    return parts.join('，');
  }

  static BatchProgressSummary _computeSummary(List<BatchTask> tasks) {
    if (tasks.isEmpty) {
      return const BatchProgressSummary(
        progressFraction: 0.0,
        completedCount: 0,
        totalCount: 0,
        etaText: '--:--:--',
        finishTimeText: '--:--',
        finishRelativeText: '(暂无任务)',
      );
    }

    final totalCount = tasks.length;
    final completedCount = tasks
        .where((t) => t.status == TaskStatus.completed)
        .length;
    final totalBytes = tasks.fold<int>(0, (sum, t) => sum + t.sizeBytes);
    final doneBytes = tasks.fold<double>(
      0.0,
      (sum, t) =>
          sum +
          t.sizeBytes *
              (t.status == TaskStatus.completed ? 1.0 : t.progress),
    );
    final fraction = totalBytes > 0
        ? (doneBytes / totalBytes).clamp(0.0, 1.0)
        : 0.0;

    return BatchProgressSummary(
      progressFraction: fraction,
      completedCount: completedCount,
      totalCount: totalCount,
      etaText: '暂不可估算',
      finishTimeText: '--:--',
      finishRelativeText: '(等待开始处理)',
    );
  }
}
