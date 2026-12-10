import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/batch_models.dart';
import '../../services/history_store_service.dart';

final historyStoreServiceProvider = Provider<HistoryStoreService>(
  (ref) => HistoryStoreService(),
);

final historyControllerProvider =
    NotifierProvider<HistoryController, List<HistoryRecord>>(
      HistoryController.new,
    );

class HistoryController extends Notifier<List<HistoryRecord>> {
  bool _loaded = false;
  Future<void>? _pendingLoad;

  @override
  List<HistoryRecord> build() {
    if (!_loaded) {
      _loaded = true;
      Future.microtask(loadFromDisk);
    }
    return const [];
  }

  HistoryStoreService get _store => ref.read(historyStoreServiceProvider);

  Future<void> loadFromDisk() {
    return _pendingLoad ??= _doLoad();
  }

  Future<void> _doLoad() async {
    try {
      final records = await _store.loadRecords();
      state = records;
    } finally {
      _pendingLoad = null;
    }
  }

  Future<void> addRecord(HistoryRecord record) async {
    final updated = [record, ...state];
    state = updated;
    await _store.saveRecords(updated);
  }

  Future<void> clearHistory() async {
    state = const [];
    await _store.saveRecords(const []);
  }

  Future<String?> exportLogWithPicker(HistoryRecord record) async {
    final sanitizedTime = record.batchTime.replaceAll(RegExp(r'[:\s]+'), '-');
    final location = await getSaveLocation(
      acceptedTypeGroups: const [
        XTypeGroup(label: '日志文件', extensions: ['log', 'txt']),
      ],
      suggestedName: 'batch-log-$sanitizedTime.log',
      confirmButtonText: '导出日志',
    );
    if (location == null) return null;
    await _store.exportRecordLog(location.path, record);
    return location.path;
  }
}
