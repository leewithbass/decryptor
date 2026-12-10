import 'dart:async';
import 'dart:collection';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/batch_models.dart';
import '../../native/native_core_adapter.dart';
import '../../services/file_scan_service.dart';
import '../../services/platform_shell_service.dart';
import '../../services/rom_probe_service.dart';
import '../../services/task_manifest_service.dart';
import '../history/history_controller.dart';

final nativeCoreAdapterProvider = Provider<NativeCoreAdapter?>(
  (ref) => NativeCoreAdapter.tryCreate(),
);

final fileScanServiceProvider = Provider<FileScanService>(
  (ref) => FileScanService(
    probeService: RomProbeService(
      nativeAdapter: ref.read(nativeCoreAdapterProvider),
    ),
  ),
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
  ActiveNativeJob? _activeJob;
  bool _cancelRequested = false;
  final Queue<({DateTime time, int bytes})> _speedSamples = Queue();

  @override
  BatchState build() {
    ref.onDispose(() {
      _activeJob?.cancel();
    });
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
        summary: _computeStaticSummary(updatedTasks),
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
        summary: _computeStaticSummary(updatedTasks),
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
      summary: _computeStaticSummary(const []),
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
      summary: _computeStaticSummary(updated),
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
      summary: _computeStaticSummary(updated),
    );
  }

  Future<void> requeueTasks(List<BatchTask> tasks) async {
    if (state.isRunning || tasks.isEmpty) return;
    await importPaths(tasks.map((t) => t.path).toList());
  }

  Future<void> setOutputFormat(OutputFormat format) async {
    if (state.isRunning) return;
    final nextConfig = state.outputConfig.copyWith(format: format);
    final resetTasks = _resetSkippedTasks(state.tasks);
    final preflight = resetTasks.isEmpty
        ? null
        : await _runPreflight(resetTasks, nextConfig);
    state = state.copyWith(
      tasks: resetTasks,
      outputConfig: nextConfig,
      preflight: preflight,
      summary: _computeStaticSummary(resetTasks),
      clearPreflight: resetTasks.isEmpty,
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
    final resetTasks = _resetSkippedTasks(state.tasks);
    final preflight = await _runPreflight(resetTasks, nextConfig);
    state = state.copyWith(
      tasks: resetTasks,
      outputConfig: nextConfig,
      preflight: preflight,
      summary: _computeStaticSummary(resetTasks),
    );
  }

  Future<void> setVerifyOutput(bool value) async {
    if (state.isRunning) return;
    final nextConfig = state.outputConfig.copyWith(verifyOutput: value);
    state = state.copyWith(outputConfig: nextConfig);
  }

  Future<void> setOrganizeByKind(bool value) async {
    if (state.isRunning) return;
    final nextConfig = state.outputConfig.copyWith(organizeByKind: value);
    final resetTasks = _resetSkippedTasks(state.tasks);
    final preflight = resetTasks.isEmpty
        ? null
        : await _runPreflight(resetTasks, nextConfig);
    state = state.copyWith(
      tasks: resetTasks,
      outputConfig: nextConfig,
      preflight: preflight,
      summary: _computeStaticSummary(resetTasks),
      clearPreflight: resetTasks.isEmpty,
    );
  }

  static List<BatchTask> _resetSkippedTasks(List<BatchTask> tasks) {
    return [
      for (final t in tasks)
        if (t.status == TaskStatus.skipped)
          t.copyWith(
            status: TaskStatus.waiting,
            progress: 0.0,
            clearError: true,
          )
        else
          t,
    ];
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

  Future<void> startOrCancelBatch() async {
    if (state.isRunning) {
      _cancelRequested = true;
      _activeJob?.cancel();
      state = state.copyWith(bannerMessage: '正在取消当前处理并清理临时文件...');
      return;
    }

    final adapter = ref.read(nativeCoreAdapterProvider);
    if (adapter == null) {
      state = state.copyWith(
        bannerMessage: '未找到原生核心动态库 decryptor_core，无法启动解密处理。',
      );
      return;
    }

    final targetIds = [
      for (final t in state.tasks)
        if (t.selected &&
            (t.status == TaskStatus.waiting ||
                t.status == TaskStatus.failed ||
                t.status == TaskStatus.cancelled))
          t.id,
    ];

    if (targetIds.isEmpty) {
      state = state.copyWith(
        bannerMessage: '没有可执行的已勾选任务（请先添加或勾选等待/失败任务）。',
      );
      return;
    }

    // Reset failed/cancelled targets to waiting before batch begins.
    final prepared = [
      for (final t in state.tasks)
        if (targetIds.contains(t.id))
          t.copyWith(
            status: TaskStatus.waiting,
            progress: 0.0,
            clearError: true,
          )
        else
          t,
    ];

    final batchStart = DateTime.now();
    _cancelRequested = false;
    _speedSamples.clear();
    final seeddbPath = NativeCoreAdapter.resolveBundledSeeddbPath();
    final batchConfig = state.outputConfig;
    final batchScopeIds = targetIds.toSet();

    state = state.copyWith(
      tasks: prepared,
      isRunning: true,
      clearBanner: true,
      summary: _computeRunningSummary(
        prepared,
        batchScopeIds: batchScopeIds,
        batchStart: batchStart,
      ),
    );

    var successCount = 0;
    var skippedCount = 0;
    var failedCount = 0;
    var cancelledCount = 0;
    final failedTasks = <BatchTask>[];
    final logLines = <String>[];

    for (final taskId in targetIds) {
      if (_cancelRequested) {
        _markTaskState(
          taskId,
          status: TaskStatus.cancelled,
          progress: 0.0,
          errorMessage: '批次已取消',
        );
        cancelledCount++;
        continue;
      }

      final currentTask = state.tasks.firstWhere((t) => t.id == taskId);
      _markTaskState(
        taskId,
        status: TaskStatus.processing,
        progress: 0.0,
      );

      final job = adapter.startJob(
        NativeJobRequest(
          inputPath: currentTask.path,
          outputDirectory: batchConfig.outputDirectory,
          outputFormat: batchConfig.format,
          verifyOutput: batchConfig.verifyOutput,
          organizeByKind: batchConfig.organizeByKind,
          seeddbPath: seeddbPath,
          allowOnlineSeed: true,
        ),
      );
      _activeJob = job;

      final pollTimer = Timer.periodic(
        const Duration(milliseconds: 160),
        (_) {
          final snap = job.pollProgress();
          if (snap.total > 0) {
            final ratio = (snap.done / snap.total).clamp(0.0, 0.99);
            _updateActiveProgress(
              taskId,
              ratio,
              batchScopeIds: batchScopeIds,
              batchStart: batchStart,
            );
          }
        },
      );

      NativeJobResult result;
      try {
        result = await job.completion;
      } finally {
        pollTimer.cancel();
        _activeJob = null;
      }

      if (result.status == 'completed') {
        successCount++;
        _markTaskState(
          taskId,
          status: TaskStatus.completed,
          progress: 1.0,
          outputPath: result.outputPath,
        );
        logLines.add(
          '[完成] ${currentTask.fileName} -> ${result.outputPath ?? ''} (${result.message})',
        );
      } else if (result.status == 'skipped') {
        skippedCount++;
        _markTaskState(
          taskId,
          status: TaskStatus.skipped,
          progress: 1.0,
          outputPath: result.outputPath,
          errorMessage: result.message,
        );
        logLines.add('[跳过] ${currentTask.fileName}: ${result.message}');
      } else if (result.status == 'cancelled') {
        cancelledCount++;
        _markTaskState(
          taskId,
          status: TaskStatus.cancelled,
          progress: 0.0,
          errorMessage: result.message,
        );
        logLines.add('[取消] ${currentTask.fileName}: ${result.message}');
      } else {
        failedCount++;
        _markTaskState(
          taskId,
          status: TaskStatus.failed,
          progress: 0.0,
          errorMessage: result.message,
        );
        final updatedFail = state.tasks.firstWhere((t) => t.id == taskId);
        failedTasks.add(updatedFail);
        logLines.add('[失败] ${currentTask.fileName}: ${result.message}');
      }

      state = state.copyWith(
        summary: _computeRunningSummary(
          state.tasks,
          batchScopeIds: batchScopeIds,
          batchStart: batchStart,
        ),
      );
    }

    final elapsed = DateTime.now().difference(batchStart);
    final preflight = await _runPreflight(state.tasks, batchConfig);
    final summaryText =
        '批次结束：完成 $successCount，跳过 $skippedCount，失败 $failedCount，取消 $cancelledCount。';

    state = state.copyWith(
      isRunning: false,
      preflight: preflight,
      summary: _computeFinishedSummary(
        state.tasks,
        batchScopeIds: batchScopeIds,
        elapsed: elapsed,
        wasCancelled: _cancelRequested || cancelledCount > 0,
      ),
      bannerMessage: summaryText,
    );

    await ref.read(historyControllerProvider.notifier).addRecord(
      HistoryRecord(
        id: 'hist-${DateTime.now().millisecondsSinceEpoch}',
        batchTime: _formatDateTime(batchStart),
        successCount: successCount + skippedCount,
        failedCount: failedCount,
        cancelledCount: cancelledCount,
        outputDirectory: batchConfig.outputDirectory,
        formatLabel: batchConfig.format.label,
        durationText: _formatHms(elapsed),
        details: summaryText,
        failedTasks: failedTasks,
        logLines: logLines,
      ),
    );
  }

  void _markTaskState(
    String taskId, {
    required TaskStatus status,
    required double progress,
    String? outputPath,
    String? errorMessage,
  }) {
    final updated = [
      for (final t in state.tasks)
        if (t.id == taskId)
          t.copyWith(
            status: status,
            progress: progress,
            outputPath: outputPath,
            errorMessage: errorMessage,
          )
        else
          t,
    ];
    state = state.copyWith(tasks: updated);
  }

  void _updateActiveProgress(
    String taskId,
    double progress, {
    required Set<String> batchScopeIds,
    required DateTime batchStart,
  }) {
    final updated = [
      for (final t in state.tasks)
        if (t.id == taskId) t.copyWith(progress: progress) else t,
    ];
    state = state.copyWith(
      tasks: updated,
      summary: _computeRunningSummary(
        updated,
        batchScopeIds: batchScopeIds,
        batchStart: batchStart,
      ),
    );
  }

  BatchProgressSummary _computeRunningSummary(
    List<BatchTask> tasks, {
    required Set<String> batchScopeIds,
    required DateTime batchStart,
  }) {
    final scoped = tasks.where((t) => batchScopeIds.contains(t.id)).toList();
    if (scoped.isEmpty) {
      return _computeStaticSummary(tasks);
    }

    final totalCount = scoped.length;
    final doneCount = scoped
        .where(
          (t) =>
              t.status == TaskStatus.completed ||
              t.status == TaskStatus.skipped,
        )
        .length;

    final totalBytes = scoped.fold<int>(0, (sum, t) => sum + t.sizeBytes);
    final doneBytesDouble = scoped.fold<double>(
      0.0,
      (sum, t) =>
          sum +
          t.sizeBytes *
              (t.status == TaskStatus.completed || t.status == TaskStatus.skipped
                  ? 1.0
                  : t.progress),
    );
    final doneBytes = doneBytesDouble.round();
    final fraction = totalBytes > 0
        ? (doneBytesDouble / totalBytes).clamp(0.0, 1.0)
        : 0.0;

    final now = DateTime.now();
    _speedSamples.addLast((time: now, bytes: doneBytes));
    while (_speedSamples.length > 2 &&
        now.difference(_speedSamples.first.time).inSeconds > 6) {
      _speedSamples.removeFirst();
    }

    final elapsedSinceStart = now.difference(batchStart);
    if (elapsedSinceStart.inMilliseconds < 800 || _speedSamples.length < 2) {
      return BatchProgressSummary(
        progressFraction: fraction,
        completedCount: doneCount,
        totalCount: totalCount,
        etaText: '计算中',
        finishTimeText: '--:--',
        finishRelativeText: '(正在统计吞吐率)',
      );
    }

    final windowDurationMs = now
        .difference(_speedSamples.first.time)
        .inMilliseconds;
    final windowBytes = doneBytes - _speedSamples.first.bytes;
    if (windowDurationMs <= 0 || windowBytes <= 0) {
      return BatchProgressSummary(
        progressFraction: fraction,
        completedCount: doneCount,
        totalCount: totalCount,
        etaText: '暂不可估算',
        finishTimeText: '--:--',
        finishRelativeText: '(速率暂不可估算)',
      );
    }

    final bytesPerSecond = windowBytes / (windowDurationMs / 1000.0);
    final remainingBytes = (totalBytes - doneBytes).clamp(0, totalBytes);
    final etaSeconds = (remainingBytes / bytesPerSecond).round().clamp(0, 86400);
    final eta = Duration(seconds: etaSeconds);
    return BatchProgressSummary(
      progressFraction: fraction,
      completedCount: doneCount,
      totalCount: totalCount,
      etaText: _formatHms(eta),
      finishTimeText: _formatClock(now.add(eta)),
      finishRelativeText: '(约 ${_formatShortZh(eta)})',
    );
  }

  BatchProgressSummary _computeFinishedSummary(
    List<BatchTask> tasks, {
    required Set<String> batchScopeIds,
    required Duration elapsed,
    required bool wasCancelled,
  }) {
    final scoped = tasks.where((t) => batchScopeIds.contains(t.id)).toList();
    final totalCount = scoped.length;
    final completedCount = scoped
        .where(
          (t) =>
              t.status == TaskStatus.completed ||
              t.status == TaskStatus.skipped,
        )
        .length;
    final totalBytes = scoped.fold<int>(0, (sum, t) => sum + t.sizeBytes);
    final doneBytes = scoped.fold<double>(
      0.0,
      (sum, t) =>
          sum +
          t.sizeBytes *
              (t.status == TaskStatus.completed || t.status == TaskStatus.skipped
                  ? 1.0
                  : 0.0),
    );
    final fraction = totalBytes > 0
        ? (doneBytes / totalBytes).clamp(0.0, 1.0)
        : 0.0;

    return BatchProgressSummary(
      progressFraction: fraction,
      completedCount: completedCount,
      totalCount: totalCount,
      etaText: wasCancelled ? '已终止' : '00:00:00',
      finishTimeText: _formatClock(DateTime.now()),
      finishRelativeText:
          '(耗时 ${_formatShortZh(elapsed)})',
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

  static BatchProgressSummary _computeStaticSummary(List<BatchTask> tasks) {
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
        .where(
          (t) =>
              t.status == TaskStatus.completed ||
              t.status == TaskStatus.skipped,
        )
        .length;
    final totalBytes = tasks.fold<int>(0, (sum, t) => sum + t.sizeBytes);
    final doneBytes = tasks.fold<double>(
      0.0,
      (sum, t) =>
          sum +
          t.sizeBytes *
              (t.status == TaskStatus.completed || t.status == TaskStatus.skipped
                  ? 1.0
                  : t.progress),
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

  static String _formatHms(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  static String _formatClock(DateTime dt) {
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  static String _formatDateTime(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$mo-$d ${_formatClock(dt)}';
  }

  static String _formatShortZh(Duration d) {
    if (d.inSeconds < 60) return '${d.inSeconds} 秒';
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    if (m < 60) return '$m 分 $s 秒';
    final h = d.inHours;
    final remM = m % 60;
    return '$h 小时 $remM 分';
  }
}
