import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/batch_models.dart';
import 'atomic_file_writer.dart';

class HistoryStoreService {
  HistoryStoreService({this.overrideFilePath});

  static const int currentSchemaVersion = 1;
  final String? overrideFilePath;

  Future<String> _resolveStorePath() async {
    if (overrideFilePath != null) return overrideFilePath!;
    final supportDir = await getApplicationSupportDirectory();
    return p.join(supportDir.path, 'history.json');
  }

  Future<List<HistoryRecord>> loadRecords() async {
    try {
      final path = await _resolveStorePath();
      final file = File(path);
      if (!await file.exists()) {
        return const [];
      }

      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const [];

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      if (decoded['schemaVersion'] != currentSchemaVersion) {
        return const [];
      }

      final rawRecords = decoded['records'];
      if (rawRecords is! List) return const [];

      final records = <HistoryRecord>[];
      for (final item in rawRecords) {
        if (item is Map<String, dynamic>) {
          records.add(HistoryRecord.fromJson(item));
        } else if (item is Map) {
          records.add(HistoryRecord.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      return records;
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveRecords(List<HistoryRecord> records) async {
    final path = await _resolveStorePath();
    final payload = <String, dynamic>{
      'schemaVersion': currentSchemaVersion,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'records': records.map((r) => r.toJson()).toList(),
    };
    final encoded = const JsonEncoder.withIndent('  ').convert(payload);
    await writeStringAtomically(path, encoded);
  }

  Future<void> exportRecordLog(String targetPath, HistoryRecord record) async {
    final sb = StringBuffer()
      ..writeln('Batch CIA CCI Decryptor - 批次日志')
      ..writeln('========================================')
      ..writeln('批次时间: ${record.batchTime}')
      ..writeln('输出目录: ${record.outputDirectory}')
      ..writeln('输出格式: ${record.formatLabel}')
      ..writeln('耗时: ${record.durationText}')
      ..writeln(
        '统计: 成功 ${record.successCount}, 失败 ${record.failedCount}, 取消 ${record.cancelledCount}',
      )
      ..writeln('摘要: ${record.details}');

    if (record.failedTasks.isNotEmpty) {
      sb.writeln('\n失败任务列表:');
      for (final task in record.failedTasks) {
        sb.writeln(
          '- ${task.fileName} (${task.path}) -> ${task.errorMessage ?? '未知错误'}',
        );
      }
    }

    if (record.logLines.isNotEmpty) {
      sb.writeln('\n详细日志:');
      for (final line in record.logLines) {
        sb.writeln(line);
      }
    }

    await writeStringAtomically(targetPath, sb.toString());
  }
}
