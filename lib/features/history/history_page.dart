import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../domain/batch_models.dart';
import '../batch/batch_controller.dart';
import 'history_controller.dart';

class HistoryPage extends ConsumerStatefulWidget {
  const HistoryPage({super.key, required this.onNavigateToBatch});

  final VoidCallback onNavigateToBatch;

  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends ConsumerState<HistoryPage> {
  String? _notice;

  @override
  Widget build(BuildContext context) {
    final records = ref.watch(historyControllerProvider);
    final colors = AppColors.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 16, 26, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '任务记录',
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '查看历史批次处理结果、输出目录及失败任务重入（当前展示 M1 模拟数据）',
            style: TextStyle(fontSize: 13.5, color: colors.textSecondary),
          ),
          if (_notice != null) ...[
            const SizedBox(height: 12),
            InfoBar(
              title: const Text('提示'),
              content: Text(_notice!),
              severity: InfoBarSeverity.info,
              onClose: () => setState(() => _notice = null),
            ),
          ],
          const SizedBox(height: 16),
          Expanded(
            child: ListView.separated(
              itemCount: records.length,
              separatorBuilder: (context, index) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final item = records[index];
                return _HistoryCard(
                  record: item,
                  onViewDetails: () => _showHistoryDetails(context, item),
                  onExportLog: () {
                    setState(() {
                      _notice =
                          'M1 模拟模式：批次 ${item.batchTime} 的日志导出将在 M2/M3 持久化阶段实现。';
                    });
                  },
                  onRequeueFailed: item.failedTasks.isEmpty
                      ? null
                      : () {
                          ref
                              .read(batchControllerProvider.notifier)
                              .requeueTasks(item.failedTasks);
                          widget.onNavigateToBatch();
                        },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showHistoryDetails(BuildContext context, HistoryRecord record) {
    return showDialog<void>(
      context: context,
      builder: (context) => ContentDialog(
        title: Text('批次详情 · ${record.batchTime}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('输出目录：${record.outputDirectory}'),
            const SizedBox(height: 6),
            Text('输出格式：${record.formatLabel}'),
            const SizedBox(height: 6),
            Text('耗时：${record.durationText}'),
            const SizedBox(height: 6),
            Text(
              '统计：成功 ${record.successCount} · 失败 ${record.failedCount} · 取消 ${record.cancelledCount}',
            ),
            const SizedBox(height: 10),
            Text(record.details),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.record,
    required this.onViewDetails,
    required this.onExportLog,
    this.onRequeueFailed,
  });

  final HistoryRecord record;
  final VoidCallback onViewDetails;
  final VoidCallback onExportLog;
  final VoidCallback? onRequeueFailed;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.cardSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(FluentIcons.history, size: 16, color: colors.accentBlue),
              const SizedBox(width: 8),
              Text(
                record.batchTime,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(width: 12),
              _StatPill(
                label: '成功 ${record.successCount}',
                bg: colors.baseBadgeBg,
                fg: colors.successGreen,
              ),
              if (record.failedCount > 0) ...[
                const SizedBox(width: 8),
                _StatPill(
                  label: '失败 ${record.failedCount}',
                  bg: colors.dlcBadgeBg,
                  fg: colors.dangerRed,
                ),
              ],
              if (record.cancelledCount > 0) ...[
                const SizedBox(width: 8),
                _StatPill(
                  label: '取消 ${record.cancelledCount}',
                  bg: colors.unknownBadgeBg,
                  fg: colors.warningAmber,
                ),
              ],
              const Spacer(),
              Text(
                '耗时 ${record.durationText}',
                style: TextStyle(fontSize: 12.5, color: colors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '输出目录：${record.outputDirectory}    ·    输出模式：${record.formatLabel}',
            style: TextStyle(fontSize: 13, color: colors.textSecondary),
          ),
          const SizedBox(height: 6),
          Text(
            record.details,
            style: TextStyle(fontSize: 13, color: colors.textPrimary),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              Button(
                onPressed: onViewDetails,
                child: const Text('查看详情'),
              ),
              Button(
                onPressed: onExportLog,
                child: const Text('导出日志'),
              ),
              if (onRequeueFailed != null)
                FilledButton(
                  onPressed: onRequeueFailed,
                  child: const Text('失败任务重新加入'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
