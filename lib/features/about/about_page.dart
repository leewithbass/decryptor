import 'package:fluent_ui/fluent_ui.dart';

import '../../app/theme.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(26, 16, 26, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '关于',
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Batch CIA CCI Decryptor 桌面端（M3 原生 FFI 核心已接入 v0.3.0）',
            style: TextStyle(fontSize: 13.5, color: colors.textSecondary),
          ),
          const SizedBox(height: 16),
          _AboutCard(
            title: '项目信息与边界',
            children: const [
              _InfoLine(label: '当前版本', value: 'v0.3.0 (M3 原生核心已接入)'),
              _InfoLine(
                label: '项目仓库',
                value: 'https://github.com/leewithbass/decryptor',
              ),
              _InfoLine(
                label: '原始上游',
                value:
                    'Batch CIA CCI Decryptor (rcyggdra/decryptor · matiffeder/3DS-stuff)',
              ),
              _InfoLine(
                label: '运行原则',
                value: '原生核心按公开 3DS 规范洁净重写，不启动外部 CLI/BAT；默认保留源文件；优先加载本地密钥常量与 seeddb.bin，未命中时联网兜底',
              ),
            ],
          ),
          const SizedBox(height: 14),
          _AboutCard(
            title: '许可证与第三方组件声明（M0 审计基线）',
            children: const [
              _InfoLine(
                label: '仓库根许可证',
                value: 'MIT License (Copyright (c) 2025 rcyggdra)',
              ),
              _InfoLine(
                label: 'ctrdecrypt',
                value:
                    'shijimasoft/ctrdecrypt & R-YaTian/ctrdecrypt（上游标注 GPL-3.0，M3 核心路线待最终确认）',
              ),
              _InfoLine(
                label: 'Project_CTR',
                value:
                    '3DSGuy/Project_CTR (CTRTool v1.2.1 / MakeROM v0.18.5，上游无显式 LICENSE 文件)',
              ),
              _InfoLine(
                label: 'seeddb',
                value:
                    'ihaveamac/3DS-rom-tools（上游无显式 LICENSE，发行包不内置，需由用户本地提供）',
              ),
              _InfoLine(
                label: '完整声明',
                value: '请参阅仓库根目录 THIRD_PARTY_NOTICES.md 与 docs/M0-audit-report.md',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.cardSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.label, required this.value});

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
            width: 112,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(fontSize: 13, color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
