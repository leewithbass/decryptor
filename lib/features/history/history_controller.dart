import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/batch_models.dart';

final historyControllerProvider =
    NotifierProvider<HistoryController, List<HistoryRecord>>(
      HistoryController.new,
    );

class HistoryController extends Notifier<List<HistoryRecord>> {
  @override
  List<HistoryRecord> build() {
    return const [
      HistoryRecord(
        id: 'hist-1',
        batchTime: '2026-12-09 21:14',
        successCount: 3,
        failedCount: 0,
        cancelledCount: 0,
        outputDirectory: r'D:\3DS\Decrypted',
        formatLabel: '自动识别（推荐）',
        durationText: '00:04:12',
        details:
            'M1 模拟历史记录：共处理 3 个文件（本体 1 / 更新 1 / DLC 1），全部成功完成。',
      ),
      HistoryRecord(
        id: 'hist-2',
        batchTime: '2026-12-08 18:40',
        successCount: 1,
        failedCount: 1,
        cancelledCount: 0,
        outputDirectory: r'D:\3DS\Decrypted',
        formatLabel: '解密 CCI (.cci)',
        durationText: '00:01:35',
        details:
            'M1 模拟历史记录：Fire_Emblem_Awakening.cia 已完成；Damaged_Sample.3ds 模拟校验失败（头部魔数异常）。',
        failedTasks: [
          BatchTask(
            id: 'hist-fail-1',
            path: r'D:\3DS\ROMs\Damaged_Sample.3ds',
            fileName: 'Damaged_Sample.3ds',
            kind: TitleKind.unknown,
            sizeBytes: 536870912,
            sizeDisplay: '512 MB',
            titleId: '未知',
            version: '未知',
            status: TaskStatus.failed,
            progress: 0.0,
            selected: true,
            errorMessage: '模拟失败：无法识别有效的 NCSD/NCCH 文件头',
          ),
        ],
      ),
    ];
  }
}
