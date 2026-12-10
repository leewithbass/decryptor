import 'package:desktop_drop/desktop_drop.dart';
import 'package:fluent_ui/fluent_ui.dart';

import '../../../app/theme.dart';
import '../../../domain/batch_models.dart';

class TaskTableCard extends StatefulWidget {
  const TaskTableCard({
    super.key,
    required this.tasks,
    required this.isRunning,
    required this.isScanning,
    required this.onToggleAll,
    required this.onToggleTask,
    required this.onRetryTask,
    required this.onRemoveTask,
    required this.onRevealLocation,
    required this.onAddFiles,
    required this.onDropPaths,
  });

  final List<BatchTask> tasks;
  final bool isRunning;
  final bool isScanning;
  final ValueChanged<bool?> onToggleAll;
  final void Function(String id, bool selected) onToggleTask;
  final ValueChanged<String> onRetryTask;
  final ValueChanged<String> onRemoveTask;
  final ValueChanged<BatchTask> onRevealLocation;
  final VoidCallback onAddFiles;
  final ValueChanged<List<String>> onDropPaths;

  @override
  State<TaskTableCard> createState() => _TaskTableCardState();
}

class _TaskTableCardState extends State<TaskTableCard> {
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return DropTarget(
      enable: !widget.isRunning,
      onDragEntered: (_) {
        if (!mounted) return;
        setState(() => _dragging = true);
      },
      onDragExited: (_) {
        if (!mounted) return;
        setState(() => _dragging = false);
      },
      onDragDone: (details) {
        if (mounted) {
          setState(() => _dragging = false);
        }
        final paths = details.files
            .map((item) => item.path)
            .where((p) => p.isNotEmpty)
            .toList();
        if (paths.isNotEmpty) {
          widget.onDropPaths(paths);
        }
      },
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: colors.cardSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _dragging ? colors.accentBlue : colors.cardBorder,
                width: _dragging ? 1.8 : 1.0,
              ),
            ),
            child: widget.tasks.isEmpty
                ? _EmptyDropZone(
                    isRunning: widget.isRunning || widget.isScanning,
                    isDragging: _dragging,
                    onAddFiles: widget.onAddFiles,
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final showTitleId = constraints.maxWidth >= 740;
                      final showSize = constraints.maxWidth >= 560;

                      return Column(
                        children: [
                          _TableHeaderRow(
                            tasks: widget.tasks,
                            isRunning: widget.isRunning,
                            showSize: showSize,
                            showTitleId: showTitleId,
                            onToggleAll: widget.onToggleAll,
                          ),
                          Container(height: 1, color: colors.subtleDivider),
                          Expanded(
                            child: ListView.separated(
                              padding: EdgeInsets.zero,
                              itemCount: widget.tasks.length,
                              separatorBuilder: (context, index) => Container(
                                height: 1,
                                color: colors.subtleDivider,
                              ),
                              itemBuilder: (context, index) {
                                final task = widget.tasks[index];
                                return _TaskRow(
                                  task: task,
                                  isRunning: widget.isRunning,
                                  showSize: showSize,
                                  showTitleId: showTitleId,
                                  onToggle: (v) =>
                                      widget.onToggleTask(task.id, v ?? false),
                                  onShowDetails: () =>
                                      _showTaskDetailsDialog(context, task),
                                  onRevealLocation: () =>
                                      widget.onRevealLocation(task),
                                  onRetry: () => widget.onRetryTask(task.id),
                                  onRemove: () => widget.onRemoveTask(task.id),
                                );
                              },
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
          if (_dragging && widget.tasks.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.accentBlue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colors.cardSurface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.accentBlue),
                    ),
                    child: Text(
                      '释放即可导入 CIA / CCI / 3DS 文件或目录',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colors.accentBlue,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showTaskDetailsDialog(BuildContext context, BatchTask task) {
    return showDialog<void>(
      context: context,
      builder: (context) => ContentDialog(
        title: Text(task.fileName),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _DetailRow(label: '文件路径', value: task.path),
            _DetailRow(label: '容器格式', value: task.containerFormat.label),
            _DetailRow(label: '识别类型', value: task.kind.label),
            _DetailRow(label: '加密状态', value: task.encryption.label),
            _DetailRow(label: '文件大小', value: task.sizeDisplay),
            _DetailRow(label: 'Title ID', value: task.titleId),
            _DetailRow(label: '版本信息', value: task.version),
            _DetailRow(label: '当前状态', value: task.status.label),
            _DetailRow(
              label: '当前进度',
              value: '${(task.progress * 100).round()}%',
            ),
            if (task.outputPath != null)
              _DetailRow(label: '输出路径', value: task.outputPath!),
            if (task.errorMessage != null)
              _DetailRow(label: '错误信息', value: task.errorMessage!),
          ],
        ),
        actions: [
          Button(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onRevealLocation(task);
            },
            child: const Text('打开所在位置'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(
              label,
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyDropZone extends StatelessWidget {
  const _EmptyDropZone({
    required this.isRunning,
    required this.isDragging,
    required this.onAddFiles,
  });

  final bool isRunning;
  final bool isDragging;
  final VoidCallback onAddFiles;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      decoration: isDragging
          ? BoxDecoration(
              color: colors.accentBlue.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
            )
          : null,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                FluentIcons.folder,
                size: 36,
                color: isDragging
                    ? colors.accentBlue
                    : colors.textSecondary.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 12),
              Text(
                isDragging
                    ? '释放鼠标以添加文件或目录'
                    : '将 CIA / CCI / 3DS 文件或目录拖拽到此处',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: isDragging ? colors.accentBlue : colors.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '支持多选文件、目录递归导入、自动去重与文件头校验；或点击上方「添加文件」',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: colors.textSecondary),
              ),
              const SizedBox(height: 14),
              Button(
                onPressed: isRunning ? null : onAddFiles,
                child: const Text('添加文件'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TableHeaderRow extends StatelessWidget {
  const _TableHeaderRow({
    required this.tasks,
    required this.isRunning,
    required this.showSize,
    required this.showTitleId,
    required this.onToggleAll,
  });

  final List<BatchTask> tasks;
  final bool isRunning;
  final bool showSize;
  final bool showTitleId;
  final ValueChanged<bool?> onToggleAll;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final selectedCount = tasks.where((t) => t.selected).length;
    final bool? masterValue = selectedCount == 0
        ? false
        : (selectedCount == tasks.length ? true : null);

    final headerStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      color: colors.textSecondary,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Checkbox(
              checked: masterValue,
              onChanged: isRunning ? null : onToggleAll,
            ),
          ),
          Expanded(
            flex: 5,
            child: Text('文件名称 (${tasks.length})', style: headerStyle),
          ),
          SizedBox(width: 72, child: Text('类型', style: headerStyle)),
          if (showSize)
            SizedBox(width: 78, child: Text('大小', style: headerStyle)),
          if (showTitleId)
            SizedBox(width: 156, child: Text('Title ID', style: headerStyle)),
          SizedBox(width: 96, child: Text('状态', style: headerStyle)),
          Expanded(
            flex: 3,
            child: Text('进度', style: headerStyle),
          ),
          const SizedBox(width: 36),
        ],
      ),
    );
  }
}

class _TaskRow extends StatefulWidget {
  const _TaskRow({
    required this.task,
    required this.isRunning,
    required this.showSize,
    required this.showTitleId,
    required this.onToggle,
    required this.onShowDetails,
    required this.onRevealLocation,
    required this.onRetry,
    required this.onRemove,
  });

  final BatchTask task;
  final bool isRunning;
  final bool showSize;
  final bool showTitleId;
  final ValueChanged<bool?> onToggle;
  final VoidCallback onShowDetails;
  final VoidCallback onRevealLocation;
  final VoidCallback onRetry;
  final VoidCallback onRemove;

  @override
  State<_TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<_TaskRow> {
  final FlyoutController _flyoutController = FlyoutController();

  @override
  void dispose() {
    _flyoutController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final task = widget.task;
    final percent = (task.progress * 100).round().clamp(0, 100);

    return Container(
      color: task.selected ? colors.selectedRowTint : null,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Checkbox(
              checked: task.selected,
              onChanged: widget.isRunning ? null : widget.onToggle,
            ),
          ),
          Expanded(
            flex: 5,
            child: Tooltip(
              message:
                  '${task.path}\n格式: ${task.containerFormat.label} · 加密: ${task.encryption.label}',
              child: Text(
                task.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 72,
            child: Align(
              alignment: Alignment.centerLeft,
              child: _KindBadge(kind: task.kind),
            ),
          ),
          if (widget.showSize)
            SizedBox(
              width: 78,
              child: Text(
                task.sizeDisplay,
                style: TextStyle(fontSize: 13, color: colors.textPrimary),
              ),
            ),
          if (widget.showTitleId)
            SizedBox(
              width: 156,
              child: Text(
                task.titleId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: colors.textSecondary,
                ),
              ),
            ),
          SizedBox(
            width: 96,
            child: _StatusCell(status: task.status),
          ),
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: ProgressBar(
                      value: percent.toDouble(),
                      strokeWidth: 6,
                      backgroundColor: colors.progressTrack,
                      activeColor: _progressColor(colors, task.status),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 40,
                  child: Text(
                    '$percent%',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 36,
            child: FlyoutTarget(
              controller: _flyoutController,
              child: IconButton(
                icon: const Icon(FluentIcons.more, size: 15),
                onPressed: () {
                  _flyoutController.showFlyout<void>(
                    autoModeConfiguration: FlyoutAutoConfiguration(
                      preferredMode: FlyoutPlacementMode.bottomRight,
                    ),
                    builder: (context) => MenuFlyout(
                      items: [
                        MenuFlyoutItem(
                          leading: const Icon(FluentIcons.info, size: 14),
                          text: const Text('查看详情'),
                          onPressed: widget.onShowDetails,
                        ),
                        MenuFlyoutItem(
                          leading: const Icon(FluentIcons.folder, size: 14),
                          text: const Text('打开所在位置'),
                          onPressed: widget.onRevealLocation,
                        ),
                        MenuFlyoutItem(
                          leading: const Icon(FluentIcons.refresh, size: 14),
                          text: const Text('重试任务'),
                          onPressed:
                              (!widget.isRunning &&
                                  (task.status == TaskStatus.failed ||
                                      task.status == TaskStatus.cancelled ||
                                      task.status == TaskStatus.skipped))
                              ? widget.onRetry
                              : null,
                        ),
                        const MenuFlyoutSeparator(),
                        MenuFlyoutItem(
                          leading: const Icon(FluentIcons.delete, size: 14),
                          text: const Text('从列表移除'),
                          onPressed:
                              (!widget.isRunning && !task.status.isActive)
                              ? widget.onRemove
                              : null,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _progressColor(AppColors colors, TaskStatus status) {
    switch (status) {
      case TaskStatus.completed:
        return colors.successGreen;
      case TaskStatus.failed:
        return colors.dangerRed;
      case TaskStatus.cancelled:
      case TaskStatus.skipped:
        return colors.textSecondary;
      default:
        return colors.accentBlue;
    }
  }
}

class _KindBadge extends StatelessWidget {
  const _KindBadge({required this.kind});

  final TitleKind kind;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (bg, fg) = switch (kind) {
      TitleKind.base => (colors.baseBadgeBg, colors.baseBadgeFg),
      TitleKind.update => (colors.updateBadgeBg, colors.updateBadgeFg),
      TitleKind.dlc => (colors.dlcBadgeBg, colors.dlcBadgeFg),
      TitleKind.unknown => (colors.unknownBadgeBg, colors.unknownBadgeFg),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        kind.label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

class _StatusCell extends StatelessWidget {
  const _StatusCell({required this.status});

  final TaskStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    Widget icon;
    Color labelColor;

    switch (status) {
      case TaskStatus.completed:
        icon = Icon(
          FluentIcons.completed,
          size: 14,
          color: colors.successGreen,
        );
        labelColor = colors.successGreen;
      case TaskStatus.processing:
      case TaskStatus.parsing:
      case TaskStatus.verifying:
        icon = const SizedBox(
          width: 14,
          height: 14,
          child: ProgressRing(strokeWidth: 2.2),
        );
        labelColor = colors.accentBlue;
      case TaskStatus.failed:
        icon = Icon(FluentIcons.error, size: 14, color: colors.dangerRed);
        labelColor = colors.dangerRed;
      case TaskStatus.cancelled:
        icon = Icon(FluentIcons.cancel, size: 14, color: colors.warningAmber);
        labelColor = colors.warningAmber;
      case TaskStatus.skipped:
      case TaskStatus.waiting:
        icon = Icon(FluentIcons.clock, size: 14, color: colors.textSecondary);
        labelColor = colors.textSecondary;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            status.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: labelColor,
            ),
          ),
        ),
      ],
    );
  }
}
