import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../domain/batch_models.dart';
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

        final tableWidget = TaskTableCard(
          tasks: state.tasks,
          isRunning: state.isRunning,
          isScanning: state.isScanning,
          onToggleAll: controller.toggleAllSelected,
          onToggleTask: controller.toggleTaskSelected,
          onRetryTask: controller.retryTask,
          onRemoveTask: controller.removeTask,
          onRevealLocation: controller.revealTaskLocation,
          onAddFiles: controller.pickAndAddFiles,
          onDropPaths: controller.importPaths,
        );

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
                  severity: state.lastInvalidFiles.isNotEmpty
                      ? InfoBarSeverity.warning
                      : InfoBarSeverity.info,
                  isLong: false,
                  action: state.lastInvalidFiles.isNotEmpty
                      ? Button(
                          onPressed: () => _showInvalidFilesDialog(
                            context,
                            state.lastInvalidFiles,
                          ),
                          child: const Text('查看无效文件'),
                        )
                      : null,
                  onClose: controller.dismissBanner,
                ),
              ],
              const SizedBox(height: 16),
              BatchToolbar(
                isRunning: state.isRunning || state.isScanning,
                hasTasks: state.tasks.isNotEmpty,
                onAddFiles: controller.pickAndAddFiles,
                onAddDirectory: controller.pickAndAddDirectory,
                onImportTasks: controller.pickAndImportManifest,
                onExportTasks: controller.pickAndExportManifest,
                onClearList: () => _confirmClearList(context, controller),
              ),
              const SizedBox(height: 14),
              if (compactHeight)
                SizedBox(height: 220, child: tableWidget)
              else
                Expanded(child: tableWidget),
              const SizedBox(height: 14),
              OutputConfigCard(
                config: state.outputConfig,
                isRunning: state.isRunning,
                preflight: state.preflight,
                onFormatChanged: controller.setOutputFormat,
                onDirectoryChanged: controller.setOutputDirectory,
                onPickDirectory: controller.pickOutputDirectory,
                onVerifyChanged: controller.setVerifyOutput,
                onOrganizeChanged: controller.setOrganizeByKind,
              ),
              const SizedBox(height: 14),
              _PrimaryActionsRow(
                isRunning: state.isRunning,
                onStartOrCancel: controller.startOrCancelBatch,
                onOpenOutputDir: controller.openOutputDirectory,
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

  Future<void> _showInvalidFilesDialog(
    BuildContext context,
    List<InvalidFileReport> invalidFiles,
  ) {
    return showDialog<void>(
      context: context,
      builder: (context) => ContentDialog(
        title: Text('以下 ${invalidFiles.length} 个文件未能加入队列'),
        content: SizedBox(
          width: 480,
          height: 240,
          child: ListView.separated(
            itemCount: invalidFiles.length,
            separatorBuilder: (context, index) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final item = invalidFiles[index];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    item.path,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text('原因：${item.reason}'),
                ],
              );
            },
          ),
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
