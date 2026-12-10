import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/batch_models.dart';

class BatchState {
  const BatchState({
    required this.tasks,
    required this.outputConfig,
    required this.isRunning,
    required this.summary,
    this.bannerMessage,
  });

  final List<BatchTask> tasks;
  final OutputConfig outputConfig;
  final bool isRunning;
  final BatchProgressSummary summary;
  final String? bannerMessage;

  BatchState copyWith({
    List<BatchTask>? tasks,
    OutputConfig? outputConfig,
    bool? isRunning,
    BatchProgressSummary? summary,
    String? bannerMessage,
    bool clearBanner = false,
  }) {
    return BatchState(
      tasks: tasks ?? this.tasks,
      outputConfig: outputConfig ?? this.outputConfig,
      isRunning: isRunning ?? this.isRunning,
      summary: summary ?? this.summary,
      bannerMessage: clearBanner ? null : (bannerMessage ?? this.bannerMessage),
    );
  }
}

final batchControllerProvider = NotifierProvider<BatchController, BatchState>(
  BatchController.new,
);

class BatchController extends Notifier<BatchState> {
  Timer? _simTimer;
  int _mockSequence = 1;

  @override
  BatchState build() {
    ref.onDispose(() => _simTimer?.cancel());

    final initialTasks = _initialMockTasks();
    return BatchState(
      tasks: initialTasks,
      outputConfig: const OutputConfig(),
      isRunning: false,
      summary: const BatchProgressSummary(
        progressFraction: 0.33,
        completedCount: 1,
        totalCount: 3,
        etaText: '00:02:48',
        finishTimeText: '07:38',
        finishRelativeText: '(约 2 分 48 秒)',
      ),
    );
  }

  static List<BatchTask> _initialMockTasks() {
    return const [
      BatchTask(
        id: 'mock-1',
        path: r'D:\3DS\ROMs\Pokemon_X.cia',
        fileName: 'Pokemon_X.cia',
        kind: TitleKind.base,
        sizeBytes: 1932735283,
        sizeDisplay: '1.8 GB',
        titleId: '0004000000055E00',
        version: 'v0',
        status: TaskStatus.completed,
        progress: 1.0,
        selected: true,
        outputPath: r'D:\3DS\Decrypted\Pokemon_X-decrypted.cci',
      ),
      BatchTask(
        id: 'mock-2',
        path: r'D:\3DS\ROMs\Pokemon_X_Update.cia',
        fileName: 'Pokemon_X_Update.cia',
        kind: TitleKind.update,
        sizeBytes: 268435456,
        sizeDisplay: '256 MB',
        titleId: '0004000E00055E00',
        version: 'v5120',
        status: TaskStatus.processing,
        progress: 0.65,
        selected: true,
      ),
      BatchTask(
        id: 'mock-3',
        path: r'D:\3DS\ROMs\Pokemon_X_DLC.cia',
        fileName: 'Pokemon_X_DLC.cia',
        kind: TitleKind.dlc,
        sizeBytes: 134217728,
        sizeDisplay: '128 MB',
        titleId: '0004008C00055E00',
        version: 'v1024',
        status: TaskStatus.waiting,
        progress: 0.0,
        selected: false,
      ),
    ];
  }

  void dismissBanner() {
    if (state.bannerMessage != null) {
      state = state.copyWith(clearBanner: true);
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

  void addMockFiles() {
    if (state.isRunning) return;
    final index = _mockSequence++;
    final sample = BatchTask(
      id: 'mock-added-$index',
      path: 'D:\\3DS\\ROMs\\Mario_Kart_7_$index.3ds',
      fileName: 'Mario_Kart_7_$index.3ds',
      kind: TitleKind.base,
      sizeBytes: 1073741824,
      sizeDisplay: '1.0 GB',
      titleId: '0004000000030800',
      version: 'v0',
      status: TaskStatus.waiting,
      progress: 0.0,
      selected: true,
    );
    final updated = [...state.tasks, sample];
    state = state.copyWith(
      tasks: updated,
      summary: _computeSummary(updated, isRunning: false),
      bannerMessage: 'M1 模拟模式：已添加示例文件 ${sample.fileName}（真实文件选择器将在 M2 接入）。',
    );
  }

  void addMockDirectory() {
    if (state.isRunning) return;
    final index = _mockSequence++;
    final extra = [
      BatchTask(
        id: 'mock-dir-a-$index',
        path: 'D:\\3DS\\ROMs\\MHXX\\Monster_Hunter_XX_$index.cci',
        fileName: 'Monster_Hunter_XX_$index.cci',
        kind: TitleKind.base,
        sizeBytes: 2147483648,
        sizeDisplay: '2.0 GB',
        titleId: '0004000000197100',
        version: 'v0',
        status: TaskStatus.waiting,
        progress: 0.0,
        selected: true,
      ),
      BatchTask(
        id: 'mock-dir-b-$index',
        path: 'D:\\3DS\\ROMs\\MHXX\\Monster_Hunter_XX_Update_$index.cia',
        fileName: 'Monster_Hunter_XX_Update_$index.cia',
        kind: TitleKind.update,
        sizeBytes: 314572800,
        sizeDisplay: '300 MB',
        titleId: '0004000E00197100',
        version: 'v4112',
        status: TaskStatus.waiting,
        progress: 0.0,
        selected: true,
      ),
    ];
    final updated = [...state.tasks, ...extra];
    state = state.copyWith(
      tasks: updated,
      summary: _computeSummary(updated, isRunning: false),
      bannerMessage: 'M1 模拟模式：已模拟导入目录中的 2 个示例任务（真实目录递归扫描将在 M2 接入）。',
    );
  }

  void importMockTasks() {
    if (state.isRunning) return;
    state = state.copyWith(
      bannerMessage: 'M1 模拟模式：任务 JSON 导入（schemaVersion=1）将在 M2 阶段实现。',
    );
  }

  void exportMockTasks() {
    state = state.copyWith(
      bannerMessage: 'M1 模拟模式：当前共有 ${state.tasks.length} 个任务，JSON 导出将在 M2 阶段实现。',
    );
  }

  void clearTasks() {
    if (state.isRunning) return;
    state = state.copyWith(
      tasks: const [],
      summary: const BatchProgressSummary(
        progressFraction: 0.0,
        completedCount: 0,
        totalCount: 0,
        etaText: '--:--:--',
        finishTimeText: '--:--',
        finishRelativeText: '(暂无运行任务)',
      ),
      bannerMessage: '已清空列表（仅移除界面队列，未删除任何磁盘文件）。',
    );
  }

  void removeTask(String id) {
    if (state.isRunning) return;
    final updated = state.tasks.where((t) => t.id != id).toList();
    state = state.copyWith(
      tasks: updated,
      summary: _computeSummary(updated, isRunning: false),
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
          )
        else
          t,
    ];
    state = state.copyWith(
      tasks: updated,
      summary: _computeSummary(updated, isRunning: false),
    );
  }

  void requeueTasks(List<BatchTask> tasks) {
    if (state.isRunning || tasks.isEmpty) return;
    final existingPaths = state.tasks.map((t) => t.path).toSet();
    final additions = <BatchTask>[];
    for (final task in tasks) {
      if (!existingPaths.contains(task.path)) {
        additions.add(
          task.copyWith(
            id: 'requeue-${_mockSequence++}',
            status: TaskStatus.waiting,
            progress: 0.0,
            selected: true,
          ),
        );
      }
    }
    final updated = [...state.tasks, ...additions];
    state = state.copyWith(
      tasks: updated,
      summary: _computeSummary(updated, isRunning: false),
      bannerMessage: additions.isEmpty
          ? '所选失败任务已在当前列表中。'
          : '已将 ${additions.length} 个任务重新加入队列并重置为等待状态。',
    );
  }

  void setOutputFormat(OutputFormat format) {
    if (state.isRunning) return;
    state = state.copyWith(
      outputConfig: state.outputConfig.copyWith(format: format),
    );
  }

  void setOutputDirectory(String directory) {
    if (state.isRunning) return;
    state = state.copyWith(
      outputConfig: state.outputConfig.copyWith(outputDirectory: directory),
    );
  }

  void notifyOpenOutputDirectory() {
    state = state.copyWith(
      bannerMessage:
          'M1 模拟模式：目标输出目录为 ${state.outputConfig.outputDirectory}（系统文件夹打开将在 M2/M3 接入）。',
    );
  }

  void startOrCancelBatch() {
    if (state.isRunning) {
      _cancelBatch();
      return;
    }

    final hasRunnable = state.tasks.any(
      (t) =>
          t.selected &&
          (t.status == TaskStatus.waiting ||
              t.status == TaskStatus.processing ||
              t.status == TaskStatus.failed ||
              t.status == TaskStatus.cancelled),
    );

    if (!hasRunnable) {
      state = state.copyWith(
        bannerMessage: '没有可执行的已勾选等待任务，请先勾选或添加任务。',
      );
      return;
    }

    final prepared = [
      for (final t in state.tasks)
        if (t.selected &&
            (t.status == TaskStatus.failed || t.status == TaskStatus.cancelled))
          t.copyWith(status: TaskStatus.waiting, progress: 0.0)
        else
          t,
    ];

    state = state.copyWith(
      tasks: prepared,
      isRunning: true,
      summary: _computeSummary(prepared, isRunning: true),
      bannerMessage: 'M1 模拟运行中：当前为前端状态与进度条演示，不会执行真实解密或修改磁盘文件。',
    );

    _simTimer?.cancel();
    _simTimer = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _tickSimulation(),
    );
  }

  void _cancelBatch() {
    _simTimer?.cancel();
    _simTimer = null;
    final updated = [
      for (final t in state.tasks)
        if (t.status.isActive) t.copyWith(status: TaskStatus.cancelled) else t,
    ];
    state = state.copyWith(
      tasks: updated,
      isRunning: false,
      summary: _computeSummary(updated, isRunning: false),
      bannerMessage: '已取消当前模拟批次处理（M1 演示未写入任何磁盘文件）。',
    );
  }

  void _tickSimulation() {
    final tasks = [...state.tasks];
    var activeIndex = tasks.indexWhere((t) => t.selected && t.status.isActive);

    if (activeIndex == -1) {
      activeIndex = tasks.indexWhere(
        (t) => t.selected && t.status == TaskStatus.waiting,
      );
      if (activeIndex == -1) {
        _simTimer?.cancel();
        _simTimer = null;
        state = state.copyWith(
          isRunning: false,
          summary: _computeSummary(tasks, isRunning: false),
          bannerMessage: 'M1 模拟批次演示已完成（真实核心解密将在 M3 阶段接入）。',
        );
        return;
      }
      tasks[activeIndex] = tasks[activeIndex].copyWith(
        status: TaskStatus.processing,
        progress: 0.05,
      );
    } else {
      final current = tasks[activeIndex];
      final nextProgress = (current.progress + 0.05).clamp(0.0, 1.0);
      if (nextProgress >= 1.0) {
        tasks[activeIndex] = current.copyWith(
          status: TaskStatus.completed,
          progress: 1.0,
        );
      } else {
        tasks[activeIndex] = current.copyWith(progress: nextProgress);
      }
    }

    state = state.copyWith(
      tasks: tasks,
      summary: _computeSummary(tasks, isRunning: true),
    );
  }

  BatchProgressSummary _computeSummary(
    List<BatchTask> tasks, {
    required bool isRunning,
  }) {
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

    if (!isRunning && completedCount == totalCount) {
      return BatchProgressSummary(
        progressFraction: 1.0,
        completedCount: completedCount,
        totalCount: totalCount,
        etaText: '00:00:00',
        finishTimeText: _formatNowPlus(Duration.zero),
        finishRelativeText: '(全部完成)',
      );
    }

    if (!isRunning) {
      return BatchProgressSummary(
        progressFraction: fraction,
        completedCount: completedCount,
        totalCount: totalCount,
        etaText: '暂不可估算',
        finishTimeText: '--:--',
        finishRelativeText: '(等待开始处理)',
      );
    }

    final remainingSeconds = ((1.0 - fraction) * 30).round().clamp(1, 3600);
    final eta = Duration(seconds: remainingSeconds);
    return BatchProgressSummary(
      progressFraction: fraction,
      completedCount: completedCount,
      totalCount: totalCount,
      etaText: _formatHms(eta),
      finishTimeText: _formatNowPlus(eta),
      finishRelativeText: '(约 $remainingSeconds 秒 · M1 模拟)',
    );
  }

  static String _formatHms(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  static String _formatNowPlus(Duration delta) {
    final target = DateTime.now().add(delta);
    final hh = target.hour.toString().padLeft(2, '0');
    final mm = target.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}
