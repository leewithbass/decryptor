import 'package:fluent_ui/fluent_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../features/about/about_page.dart';
import '../features/batch/batch_page.dart';
import '../features/history/history_page.dart';
import 'theme.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, this.useCustomWindowCaption = true});

  /// Can be disabled in headless widget tests where no native Win32 handle exists.
  final bool useCustomWindowCaption;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final brightness = FluentTheme.of(context).brightness;

    final titleRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: colors.accentBlue,
            borderRadius: BorderRadius.circular(6),
          ),
          child: const Icon(
            FluentIcons.game,
            size: 13,
            color: Colors.white,
          ),
        ),
        const SizedBox(width: 10),
        Text(
          'Batch CIA CCI Decryptor',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
      ],
    );

    return NavigationView(
      titleBar: widget.useCustomWindowCaption
          ? PreferredSize(
              preferredSize: const Size.fromHeight(38),
              child: SizedBox(
                height: 38,
                child: WindowCaption(
                  brightness: brightness,
                  backgroundColor: colors.navigationBackground,
                  title: titleRow,
                ),
              ),
            )
          : TitleBar(
              title: titleRow,
              isBackButtonVisible: false,
            ),
      pane: NavigationPane(
        selected: _selectedIndex,
        onChanged: (index) => setState(() => _selectedIndex = index),
        displayMode: PaneDisplayMode.expanded,
        toggleable: false,
        size: const NavigationPaneSize(openWidth: 168),
        items: [
          PaneItem(
            icon: const Icon(FluentIcons.stack, size: 16),
            title: const Text('批量处理'),
            body: const BatchPage(),
          ),
          PaneItem(
            icon: const Icon(FluentIcons.history, size: 16),
            title: const Text('任务记录'),
            body: HistoryPage(
              onNavigateToBatch: () => setState(() => _selectedIndex = 0),
            ),
          ),
          PaneItem(
            icon: const Icon(FluentIcons.info, size: 16),
            title: const Text('关于'),
            body: const AboutPage(),
          ),
        ],
        footerItems: [
          PaneItemWidgetAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                children: [
                  Icon(
                    FluentIcons.game,
                    size: 16,
                    color: colors.textSecondary.withValues(alpha: 0.75),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '3DS 工具集',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: colors.textSecondary.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
