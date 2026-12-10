import 'package:fluent_ui/fluent_ui.dart';

import '../../../app/theme.dart';
import '../../../domain/batch_models.dart';

class TotalProgressCard extends StatelessWidget {
  const TotalProgressCard({super.key, required this.summary});

  final BatchProgressSummary summary;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final percentValue = summary.progressPercent.clamp(0.0, 100.0);
    final percentLabel = '${percentValue.round()}%';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: colors.cardSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.cardBorder),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 700;

          final ringAndBar = Row(
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 64,
                      height: 64,
                      child: ProgressRing(
                        value: percentValue,
                        strokeWidth: 7,
                        backgroundColor: colors.progressTrack,
                        activeColor: colors.accentBlue,
                      ),
                    ),
                    Text(
                      percentLabel,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: colors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '总任务进度',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${summary.completedCount} / ${summary.totalCount}',
                      style: TextStyle(
                        fontSize: 13,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: ProgressBar(
                        value: percentValue,
                        strokeWidth: 8,
                        backgroundColor: colors.progressTrack,
                        activeColor: colors.accentBlue,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );

          final etaSection = _MetricBlock(
            icon: FluentIcons.clock,
            title: '预计剩余时间',
            value: summary.etaText,
          );

          final finishSection = _MetricBlock(
            icon: FluentIcons.flag,
            title: '预计完成时间',
            value: summary.finishTimeText,
            subtitle: summary.finishRelativeText,
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ringAndBar,
                const SizedBox(height: 12),
                Container(height: 1, color: colors.subtleDivider),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: etaSection),
                    const SizedBox(width: 16),
                    Expanded(child: finishSection),
                  ],
                ),
              ],
            );
          }

          return Row(
            children: [
              Expanded(flex: 5, child: ringAndBar),
              Container(
                width: 1,
                height: 46,
                margin: const EdgeInsets.symmetric(horizontal: 20),
                color: colors.subtleDivider,
              ),
              Expanded(flex: 3, child: etaSection),
              Container(
                width: 1,
                height: 46,
                margin: const EdgeInsets.symmetric(horizontal: 20),
                color: colors.subtleDivider,
              ),
              Expanded(flex: 3, child: finishSection),
            ],
          );
        },
      ),
    );
  }
}

class _MetricBlock extends StatelessWidget {
  const _MetricBlock({
    required this.icon,
    required this.title,
    required this.value,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String value;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 17, color: colors.textSecondary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 12.5, color: colors.textSecondary),
              ),
              const SizedBox(height: 3),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: colors.textPrimary,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
