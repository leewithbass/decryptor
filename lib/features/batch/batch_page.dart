import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import 'batch_controller.dart';
import 'widgets/batch_toolbar.dart';
import 'widgets/output_config_card.dart';
import 'widgets/task_table_card.dart';
import 'widgets/total_progress_card.dart';

class BatchPage extends ConsumerWidget {
  const BatchPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(batchControllerProvider);
    final controller = ref.read(batchControllerProvider.notifier);
    final colors = AppColors.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactHeight = constraints.maxHeight < 600;

        final pageBody = Padding(
          padding: const EdgeInsets.fromLTRB(26, 16, 26, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Batch CIA CCI Decryptor',
                style: TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '批量解密 3DS 的 CIA / CCI / 3DS 文件，自动识别本体、更新与 DLC',
                style: TextStyle(
                  fontSize: 13.5,
                  color: colors.textSecondary,
                ),
              ),
              if (state.bannerMessage != null) ...[
                const SizedBox(height: 12),
                InfoBar(
                  title: const Text('提示'),
                  content: Text(state.bannerMessage!),
                  severity: InfoBarSeverity.info,
                  isLong: false,
                  onClose: controller.dismissBanner,
                ),
              ],
              const SizedBox(height: 16),
              BatchToolbar(
                isRunning: state.isRunning,
                hasTasks: state.tasks.isNotEmpty,
                onAddFiles: controller.addMockFiles,
                onAddDirectory: controller.addMockDirectory,
                onImportTasks: controller.importMockTasks,
                onExportTasks: controller.exportMockTasks,
                onClearList: () => _confirmClearList(context, controller),
              ),
              const SizedBox(height: 14),
              if (compactHeight)
                SizedBox(
                  height: 220,
                  child: TaskTableCard(
                    tasks: state.tasks,
                    isRunning: state.isRunning,
                    onToggleAll: controller.toggleAllSelected,
                    onToggleTask: controller.toggleTaskSelected,
                    onRetryTask: controller.retryTask,
                    onRemoveTask: controller.removeTask,
                    onAddFiles: controller.addMockFiles,
                  ),
                )
              else
                Expanded(
                  child: TaskTableCard(
                    tasks: state.tasks,
                    isRunning: state.isRunning,
                    onToggleAll: controller.toggleAllSelected,
                    onToggleTask: controller.toggleTaskSelected,
                    onRetryTask: controller.retryTask,
                    onRemoveTask: controller.removeTask,
                    onAddFiles: controller.addMockFiles,
                  ),
                ),
              const SizedBox(height: 14),
              OutputConfigCard(
                config: state.outputConfig,
                isRunning: state.isRunning,
                onFormatChanged: controller.setOutputFormat,
                onDirectoryChanged: controller.setOutputDirectory,
              ),
              const SizedBox(height: 14),
              _PrimaryActionsRow(
                isRunning: state.isRunning,
                onStartOrCancel: controller.startOrCancelBatch,
                onOpenOutputDir: controller.notifyOpenOutputDirectory,
              ),
              const SizedBox(height: 14),
              TotalProgressCard(summary: state.summary),
            ],
          ),
        );

        if (compactHeight) {
          return SingleChildScrollView(child: pageBody);
        }
        return pageBody;
      },
    );
  }

  Future<void> _confirmClearList(
    BuildContext context,
    BatchController controller,
  ) {
    return showDialog<void>(
      context: context,
      builder: (context) => ContentDialog(
        title: const Text('确认清空列表'),
        content: const Text(
          '将移除当前队列中的所有任务。此操作不会删除磁盘上的任何源文件或已输出文件。',
        ),
        actions: [
          Button(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              controller.clearTasks();
            },
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
  }
}

class _PrimaryActionsRow extends StatelessWidget {
  const _PrimaryActionsRow({
    required this.isRunning,
    required this.onStartOrCancel,
    required this.onOpenOutputDir,
  });

  final bool isRunning;
  final VoidCallback onStartOrCancel;
  final VoidCallback onOpenOutputDir;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    final primaryAction = FilledButton(
      style: ButtonStyle(
        backgroundColor: isRunning
            ? WidgetStatePropertyAll(colors.dangerRed)
            : null,
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      onPressed: onStartOrCancel,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            isRunning ? FluentIcons.stop : FluentIcons.play,
            size: 15,
          ),
          const SizedBox(width: 8),
          Text(
            isRunning ? '取消处理' : '开始批量处理',
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );

    final openDirAction = Button(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.isHovered) return colors.selectedRowTint;
          return colors.cardSurface;
        }),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colors.cardBorder),
          ),
        ),
      ),
      onPressed: onOpenOutputDir,
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(FluentIcons.folder, size: 15),
          SizedBox(width: 8),
          Text(
            '打开输出目录',
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );

    return Row(
      children: [
        Expanded(child: primaryAction),
        const SizedBox(width: 14),
        Expanded(child: openDirAction),
      ],
    );
  }
}
