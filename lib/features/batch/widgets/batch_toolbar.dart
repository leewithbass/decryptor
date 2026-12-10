import 'package:fluent_ui/fluent_ui.dart';

import '../../../app/theme.dart';

class BatchToolbar extends StatelessWidget {
  const BatchToolbar({
    super.key,
    required this.isRunning,
    required this.hasTasks,
    required this.onAddFiles,
    required this.onAddDirectory,
    required this.onImportTasks,
    required this.onExportTasks,
    required this.onClearList,
  });

  final bool isRunning;
  final bool hasTasks;
  final VoidCallback onAddFiles;
  final VoidCallback onAddDirectory;
  final VoidCallback onImportTasks;
  final VoidCallback onExportTasks;
  final VoidCallback onClearList;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    final primaryButtonStyle = ButtonStyle(
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );

    final secondaryButtonStyle = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.isDisabled) {
          return colors.cardSurface.withValues(alpha: 0.6);
        }
        if (states.isHovered) {
          return colors.selectedRowTint;
        }
        return colors.cardSurface;
      }),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: colors.cardBorder),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 740;
        final actionButtons = <Widget>[
          FilledButton(
            style: primaryButtonStyle,
            onPressed: isRunning ? null : onAddFiles,
            child: const _ButtonContent(
              icon: FluentIcons.add,
              label: '添加文件',
            ),
          ),
          Button(
            style: secondaryButtonStyle,
            onPressed: isRunning ? null : onAddDirectory,
            child: const _ButtonContent(
              icon: FluentIcons.folder,
              label: '添加目录',
            ),
          ),
          Button(
            style: secondaryButtonStyle,
            onPressed: isRunning ? null : onImportTasks,
            child: const _ButtonContent(
              icon: FluentIcons.download,
              label: '导入任务',
            ),
          ),
          Button(
            style: secondaryButtonStyle,
            onPressed: hasTasks ? onExportTasks : null,
            child: const _ButtonContent(
              icon: FluentIcons.upload,
              label: '导出任务',
            ),
          ),
        ];

        final clearButton = Button(
          style: secondaryButtonStyle,
          onPressed: (!isRunning && hasTasks) ? onClearList : null,
          child: const _ButtonContent(
            icon: FluentIcons.delete,
            label: '清空列表',
          ),
        );

        if (compact) {
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...actionButtons,
              clearButton,
            ],
          );
        }

        return Row(
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: actionButtons,
            ),
            const Spacer(),
            Container(
              width: 1,
              height: 24,
              margin: const EdgeInsets.symmetric(horizontal: 14),
              color: colors.cardBorder,
            ),
            clearButton,
          ],
        );
      },
    );
  }
}

class _ButtonContent extends StatelessWidget {
  const _ButtonContent({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14),
        const SizedBox(width: 8),
        Text(label, style: const TextStyle(fontSize: 13.5)),
      ],
    );
  }
}
