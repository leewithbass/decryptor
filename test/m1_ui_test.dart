import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:batch_cia_cci_decryptor/app/app.dart';
import 'package:batch_cia_cci_decryptor/domain/batch_models.dart';
import 'package:batch_cia_cci_decryptor/features/batch/batch_controller.dart';
import 'package:batch_cia_cci_decryptor/features/history/history_controller.dart';
import 'package:batch_cia_cci_decryptor/services/history_store_service.dart';

class _ReferenceLayoutBatchController extends BatchController {
  @override
  BatchState build() {
    return const BatchState(
      tasks: [
        BatchTask(
          id: 'ref-1',
          path: r'D:\3DS\ROMs\Pokemon_X.cia',
          fileName: 'Pokemon_X.cia',
          kind: TitleKind.base,
          sizeBytes: 1932735283,
          sizeDisplay: '1.8 GB',
          titleId: '0004000000055E00',
          version: 'v0',
          status: TaskStatus.completed,
          progress: 1.0,
          selected: true,
          containerFormat: ContainerFormat.cia,
          encryption: EncryptionState.decrypted,
        ),
        BatchTask(
          id: 'ref-2',
          path: r'D:\3DS\ROMs\Pokemon_X_Update.cia',
          fileName: 'Pokemon_X_Update.cia',
          kind: TitleKind.update,
          sizeBytes: 268435456,
          sizeDisplay: '256 MB',
          titleId: '0004000E00055E00',
          version: 'v5120',
          status: TaskStatus.processing,
          progress: 0.65,
          selected: true,
          containerFormat: ContainerFormat.cia,
          encryption: EncryptionState.encrypted,
        ),
        BatchTask(
          id: 'ref-3',
          path: r'D:\3DS\ROMs\Pokemon_X_DLC.cia',
          fileName: 'Pokemon_X_DLC.cia',
          kind: TitleKind.dlc,
          sizeBytes: 134217728,
          sizeDisplay: '128 MB',
          titleId: '0004008C00055E00',
          version: 'v1024',
          status: TaskStatus.waiting,
          progress: 0.0,
          selected: false,
          containerFormat: ContainerFormat.cia,
          encryption: EncryptionState.encrypted,
        ),
      ],
      outputConfig: OutputConfig(),
      isRunning: false,
      isScanning: false,
      summary: BatchProgressSummary(
        progressFraction: 0.33,
        completedCount: 1,
        totalCount: 3,
        etaText: '00:02:48',
        finishTimeText: '07:38',
        finishRelativeText: '(约 2 分 48 秒)',
      ),
    );
  }
}

class _InMemoryHistoryStore extends HistoryStoreService {
  @override
  Future<List<HistoryRecord>> loadRecords() async => const [];

  @override
  Future<void> saveRecords(List<HistoryRecord> records) async {}
}

void main() {
  Widget buildTestApp() {
    return ProviderScope(
      overrides: [
        batchControllerProvider.overrideWith(_ReferenceLayoutBatchController.new),
        historyStoreServiceProvider.overrideWithValue(_InMemoryHistoryStore()),
      ],
      child: const DecryptorApp(useCustomWindowCaption: false),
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

    expect(find.text('批量处理'), findsWidgets);
    expect(find.text('任务记录'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('3DS 工具集'), findsOneWidget);
    expect(find.text('设置'), findsNothing);

    expect(find.text('Batch CIA CCI Decryptor'), findsWidgets);
    expect(find.text('添加文件'), findsOneWidget);
    expect(find.text('添加目录'), findsOneWidget);
    expect(find.text('导入任务'), findsOneWidget);
    expect(find.text('导出任务'), findsOneWidget);
    expect(find.text('清空列表'), findsOneWidget);

    expect(find.text('文件名称 (3)'), findsOneWidget);
    expect(find.text('Pokemon_X.cia'), findsOneWidget);
    expect(find.text('Pokemon_X_Update.cia'), findsOneWidget);
    expect(find.text('Pokemon_X_DLC.cia'), findsOneWidget);
    expect(find.text('0004000000055E00'), findsOneWidget);

    expect(find.text('输出格式'), findsOneWidget);
    expect(find.text('输出目录'), findsOneWidget);
    expect(find.text('保留原始文件'), findsOneWidget);
    expect(find.text('开始批量处理'), findsOneWidget);
    expect(find.text('打开输出目录'), findsOneWidget);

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

    expect(find.text('Title ID'), findsNothing);
    expect(find.text('Pokemon_X.cia'), findsOneWidget);
  });

  testWidgets('Navigation and clear confirmation work cleanly', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildTestApp());
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('清空列表'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('确认清空列表'), findsOneWidget);
    await tester.tap(find.text('确认清空'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('将 CIA / CCI / 3DS 文件或目录拖拽到此处'), findsOneWidget);

    await tester.tap(find.text('任务记录'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('暂无批次历史记录'), findsOneWidget);

    await tester.tap(find.text('关于'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('许可证与第三方组件声明（M0 审计基线）'), findsOneWidget);
  });
}
