import 'package:fluent_ui/fluent_ui.dart';

import '../../../app/theme.dart';
import '../../../domain/batch_models.dart';

class OutputConfigCard extends StatefulWidget {
  const OutputConfigCard({
    super.key,
    required this.config,
    required this.isRunning,
    this.preflight,
    required this.onFormatChanged,
    required this.onDirectoryChanged,
    required this.onPickDirectory,
    required this.onVerifyChanged,
    required this.onOrganizeChanged,
  });

  final OutputConfig config;
  final bool isRunning;
  final OutputPreflightResult? preflight;
  final ValueChanged<OutputFormat> onFormatChanged;
  final ValueChanged<String> onDirectoryChanged;
  final VoidCallback onPickDirectory;
  final ValueChanged<bool> onVerifyChanged;
  final ValueChanged<bool> onOrganizeChanged;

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
    final preflight = widget.preflight;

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
                  onSubmitted: widget.onDirectoryChanged,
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
                    onPressed:
                        widget.isRunning ? null : widget.onPickDirectory,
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
                message: '流式校验 ExHeader / ExeFS / RomFS 哈希及输出容器结构',
                child: Checkbox(
                  checked: widget.config.verifyOutput,
                  onChanged: widget.isRunning
                      ? null
                      : (v) => widget.onVerifyChanged(v ?? true),
                  content: const Text('自动验证输出文件（校验大小与完整性）'),
                ),
              ),
              Tooltip(
                message: '按 本体 / 更新 / DLC 子目录自动归类输出',
                child: Checkbox(
                  checked: widget.config.organizeByKind,
                  onChanged: widget.isRunning
                      ? null
                      : (v) => widget.onOrganizeChanged(v ?? false),
                  content: const Text('按游戏分类输出（本体 / 更新 / DLC）'),
                ),
              ),
            ],
          ),
          if (preflight != null) ...[
            const SizedBox(height: 8),
            _PreflightNotice(preflight: preflight),
          ],
        ],
      ),
    );
  }
}

class _PreflightNotice extends StatelessWidget {
  const _PreflightNotice({required this.preflight});

  final OutputPreflightResult preflight;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    if (!preflight.writable) {
      return Text(
        preflight.errorMessage ?? '输出目录不可写',
        style: TextStyle(fontSize: 12, color: colors.dangerRed),
      );
    }

    final parts = <String>['输出目录可写'];
    if (preflight.freeBytes != null) {
      parts.add('可用空间 ${formatByteSize(preflight.freeBytes!)}');
    }
    if (preflight.conflictingNames.isNotEmpty) {
      parts.add(
        '检测到 ${preflight.conflictingNames.length} 个同名已存在输出（处理时将跳过或提示，不覆盖已有文件）',
      );
    }
    return Text(
      parts.join(' · '),
      style: TextStyle(
        fontSize: 12,
        color: preflight.conflictingNames.isNotEmpty
            ? colors.warningAmber
            : colors.textSecondary,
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
