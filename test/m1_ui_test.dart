import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:batch_cia_cci_decryptor/app/app.dart';

void main() {
  Widget buildTestApp() {
    return const ProviderScope(
      child: DecryptorApp(useCustomWindowCaption: false),
    );
  }

  testWidgets('M1 main layout matches UI reference and shares total progress', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildTestApp());
    await tester.pump(const Duration(milliseconds: 300));

    // Navigation items (no settings entry)
    expect(find.text('批量处理'), findsWidgets);
    expect(find.text('任务记录'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('3DS 工具集'), findsOneWidget);
    expect(find.text('设置'), findsNothing);

    // Header & toolbar
    expect(find.text('Batch CIA CCI Decryptor'), findsWidgets);
    expect(find.text('添加文件'), findsOneWidget);
    expect(find.text('添加目录'), findsOneWidget);
    expect(find.text('导入任务'), findsOneWidget);
    expect(find.text('导出任务'), findsOneWidget);
    expect(find.text('清空列表'), findsOneWidget);

    // Initial 3 mock rows
    expect(find.text('文件名称 (3)'), findsOneWidget);
    expect(find.text('Pokemon_X.cia'), findsOneWidget);
    expect(find.text('Pokemon_X_Update.cia'), findsOneWidget);
    expect(find.text('Pokemon_X_DLC.cia'), findsOneWidget);
    expect(find.text('0004000000055E00'), findsOneWidget);

    // Output config & actions
    expect(find.text('输出格式'), findsOneWidget);
    expect(find.text('输出目录'), findsOneWidget);
    expect(find.text('保留原始文件'), findsOneWidget);
    expect(find.text('开始批量处理'), findsOneWidget);
    expect(find.text('打开输出目录'), findsOneWidget);

    // Total progress card: ring & bar share exact 33%
    expect(find.text('总任务进度'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('33%'), findsOneWidget);
    expect(find.text('00:02:48'), findsOneWidget);
    expect(find.text('07:38'), findsOneWidget);

    final progressRing = tester.widget<ProgressRing>(
      find.byType(ProgressRing).last,
    );
    final progressBar = tester.widget<ProgressBar>(
      find.byType(ProgressBar).last,
    );
    expect(progressRing.value, equals(progressBar.value));
    expect(progressRing.value, closeTo(33.0, 0.01));
  });

  testWidgets('Responsive window resizing hides Title ID when narrow without overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final size in const [
      Size(1200, 800),
      Size(900, 680),
      Size(760, 580),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(buildTestApp());
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    }

    // At 760px total width (minus ~168px nav pane), table width < 740 hides Title ID.
    expect(find.text('Title ID'), findsNothing);
    expect(find.text('Pokemon_X.cia'), findsOneWidget);
  });

  testWidgets('Navigation, clear confirmation, and simulated batch start/cancel work', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildTestApp());
    await tester.pump(const Duration(milliseconds: 300));

    // Start simulated batch -> toggles button to 取消处理
    await tester.tap(find.text('开始批量处理'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('取消处理'), findsOneWidget);

    // Cancel simulated batch -> restores 开始批量处理
    await tester.tap(find.text('取消处理'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('开始批量处理'), findsOneWidget);

    // Clear list confirmation dialog
    await tester.tap(find.text('清空列表'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('确认清空列表'), findsOneWidget);
    await tester.tap(find.text('确认清空'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('将 CIA / CCI / 3DS 文件或目录拖拽到此处'), findsOneWidget);

    // Navigate to History and About
    await tester.tap(find.text('任务记录'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('失败任务重新加入'), findsOneWidget);

    await tester.tap(find.text('关于'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('许可证与第三方组件声明（M0 审计基线）'), findsOneWidget);
  });
}
