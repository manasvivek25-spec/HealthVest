import 'dart:convert';

import 'package:health_vest_app/models/health_record.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SyncQueueService {
  static const _storageKey = 'pending_health_records_v1';

  Future<List<HealthRecord>> loadPendingRecords() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawItems = prefs.getStringList(_storageKey) ?? const <String>[];
      return rawItems
          .map((entry) => _decodeRecord(jsonDecode(entry) as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const <HealthRecord>[];
    }
  }

  Future<int> getPendingCount() async {
    final records = await loadPendingRecords();
    return records.length;
  }

  Future<void> enqueue(HealthRecord record) async {
    final records = await loadPendingRecords();
    final updated = [...records, record];
    await _write(updated);
  }

  Future<void> drain(Future<void> Function(HealthRecord record) upload) async {
    final pending = await loadPendingRecords();
    if (pending.isEmpty) {
      return;
    }

    final failed = <HealthRecord>[];
    for (final record in pending) {
      try {
        await upload(record);
      } catch (_) {
        failed.add(record);
      }
    }

    await _write(failed);
  }

  Future<void> _write(List<HealthRecord> records) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _storageKey,
        records.map((record) => jsonEncode(_encodeRecord(record))).toList(),
      );
    } catch (_) {
      // Keep the app usable even if local storage is unavailable.
    }
  }

  Map<String, dynamic> _encodeRecord(HealthRecord record) {
    return {
      'id': record.id,
      'userId': record.userId,
      'timestamp': record.timestamp.toIso8601String(),
      'heartRate': record.heartRate,
      'spo2': record.spo2,
      'steps': record.steps,
      'postureAngle': record.postureAngle,
    };
  }

  HealthRecord _decodeRecord(Map<String, dynamic> json) {
    return HealthRecord(
      id: json['id'] as String,
      userId: json['userId'] as String,
      timestamp: DateTime.parse(json['timestamp'] as String),
      heartRate: json['heartRate'] as int,
      spo2: json['spo2'] as int,
      steps: json['steps'] as int,
      postureAngle: (json['postureAngle'] as num).toDouble(),
    );
  }
}
