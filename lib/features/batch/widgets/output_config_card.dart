import 'package:fluent_ui/fluent_ui.dart';

import '../../../app/theme.dart';
import '../../../domain/batch_models.dart';

class OutputConfigCard extends StatefulWidget {
  const OutputConfigCard({
    super.key,
    required this.config,
    required this.isRunning,
    required this.onFormatChanged,
    required this.onDirectoryChanged,
  });

  final OutputConfig config;
  final bool isRunning;
  final ValueChanged<OutputFormat> onFormatChanged;
  final ValueChanged<String> onDirectoryChanged;

  @override
  State<OutputConfigCard> createState() => _OutputConfigCardState();
}

class _OutputConfigCardState extends State<OutputConfigCard> {
  late final TextEditingController _dirController;

  @override
  void initState() {
    super.initState();
    _dirController = TextEditingController(text: widget.config.outputDirectory);
  }

  @override
  void didUpdateWidget(covariant OutputConfigCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.outputDirectory != widget.config.outputDirectory &&
        _dirController.text != widget.config.outputDirectory) {
      _dirController.text = widget.config.outputDirectory;
    }
  }

  @override
  void dispose() {
    _dirController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: colors.cardSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 640;
              final formatField = _LabeledField(
                label: '输出格式',
                child: ComboBox<OutputFormat>(
                  isExpanded: true,
                  value: widget.config.format,
                  onChanged: widget.isRunning
                      ? null
                      : (value) {
                          if (value != null) {
                            widget.onFormatChanged(value);
                          }
                        },
                  selectedItemBuilder: (context) => OutputFormat.values
                      .map(
                        (f) => Row(
                          children: [
                            Icon(
                              FluentIcons.stack,
                              size: 14,
                              color: colors.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                f.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      )
                      .toList(),
                  items: OutputFormat.values
                      .map(
                        (f) => ComboBoxItem<OutputFormat>(
                          value: f,
                          child: Text(f.label),
                        ),
                      )
                      .toList(),
                ),
              );

              final directoryField = _LabeledField(
                label: '输出目录',
                child: TextBox(
                  controller: _dirController,
                  enabled: !widget.isRunning,
                  onChanged: widget.onDirectoryChanged,
                  prefix: Padding(
                    padding: const EdgeInsets.only(left: 10, right: 4),
                    child: Icon(
                      FluentIcons.folder,
                      size: 14,
                      color: colors.textSecondary,
                    ),
                  ),
                  suffix: IconButton(
                    icon: const Icon(FluentIcons.folder, size: 15),
                    onPressed: widget.isRunning
                        ? null
                        : () => _showPickDirectoryInfo(context),
                  ),
                ),
              );

              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    formatField,
                    const SizedBox(height: 12),
                    directoryField,
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 4, child: formatField),
                  const SizedBox(width: 16),
                  Expanded(flex: 6, child: directoryField),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 22,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: '第一版固定开启，确保永不修改或删除原始文件',
                child: Checkbox(
                  checked: widget.config.keepOriginal,
                  onChanged: null,
                  content: const Text('保留原始文件'),
                ),
              ),
              Tooltip(
                message: '待 M3 原生核心校验能力验证通过后开放',
                child: Checkbox(
                  checked: widget.config.verifyOutput,
                  onChanged: null,
                  content: const Text('自动验证输出文件（校验大小与完整性）'),
                ),
              ),
              Tooltip(
                message: '待 M3 分类路径规划验证通过后开放',
                child: Checkbox(
                  checked: widget.config.organizeByKind,
                  onChanged: null,
                  content: const Text('按游戏分类输出（本体 / 更新 / DLC）'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showPickDirectoryInfo(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (context) => ContentDialog(
        title: const Text('选择输出目录'),
        content: const Text(
          '当前处于 M1 界面预览阶段，可在输入框直接修改路径；原生目录选择器将在 M2 阶段接入。',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }
}

class _LabeledField extends StatelessWidget {
  const _LabeledField({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: colors.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }
}
