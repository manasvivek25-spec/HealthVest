import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

enum LogLevel { info, warning, error }

class AppLog {
  final String id;
  final String userId;
  final String type;
  final String message;
  final LogLevel level;
  final DateTime timestamp;
  final Map<String, dynamic>? metadata;

  AppLog({
    this.id = '',
    required this.userId,
    required this.type,
    required this.message,
    this.level = LogLevel.info,
    required this.timestamp,
    this.metadata,
  });

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'type': type,
        'message': message,
        'level': level.name,
        'timestamp': Timestamp.fromDate(timestamp),
        'metadata': metadata ?? <String, dynamic>{},
      };

  factory AppLog.fromJson(Map<String, dynamic> json, String id) => AppLog(
        id: id,
        userId: json['userId'] as String? ?? '',
        type: json['type'] as String? ?? '',
        message: json['message'] as String? ?? '',
        level: LogLevel.values.firstWhere(
          (entry) => entry.name == json['level'],
          orElse: () => LogLevel.info,
        ),
        timestamp: (json['timestamp'] as Timestamp).toDate(),
        metadata: json['metadata'] is Map
            ? Map<String, dynamic>.from(json['metadata'] as Map)
            : null,
      );
}

class ActivitySummary {
  final int totalLogins;
  final int totalLogouts;
  final int totalSyncs;
  final int totalErrors;
  final DateTime? lastLogin;
  final DateTime? lastSync;
  final bool usedProfileFallback;

  const ActivitySummary({
    this.totalLogins = 0,
    this.totalLogouts = 0,
    this.totalSyncs = 0,
    this.totalErrors = 0,
    this.lastLogin,
    this.lastSync,
    this.usedProfileFallback = false,
  });

  const ActivitySummary.empty()
      : totalLogins = 0,
        totalLogouts = 0,
        totalSyncs = 0,
        totalErrors = 0,
        lastLogin = null,
        lastSync = null,
        usedProfileFallback = false;

  bool get hasActivity =>
      totalLogins > 0 ||
      totalLogouts > 0 ||
      totalSyncs > 0 ||
      totalErrors > 0 ||
      lastLogin != null ||
      lastSync != null;
}

class LoggingService {
  LoggingService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  CollectionReference<Map<String, dynamic>> _userActivities(String userId) {
    return _firestore
        .collection('users')
        .doc(userId)
        .collection('activities');
  }

  // Writes only to the per-user activity collection so client-side logging
  // keeps working even when /logs is locked down for admin-only access.
  Future<void> logActivity({
    required String type,
    required String message,
    LogLevel level = LogLevel.info,
    Map<String, dynamic>? metadata,
    String? userId,
  }) async {
    final resolvedUserId = userId ?? _auth.currentUser?.uid;
    if (resolvedUserId == null || resolvedUserId.isEmpty) {
      return;
    }

    final log = AppLog(
      userId: resolvedUserId,
      type: type,
      message: message,
      level: level,
      timestamp: DateTime.now(),
      metadata: metadata,
    );

    await _userActivities(resolvedUserId).add(log.toJson());
  }

  Future<void> logLogin(String email, {String? userId}) {
    return logActivity(
      type: 'login',
      message: 'User logged in',
      userId: userId,
      metadata: {
        'email': email,
        'device': 'android',
        'timestamp': DateTime.now().toIso8601String(),
      },
    );
  }

  Future<void> logLogout({String? userId}) {
    return logActivity(
      type: 'logout',
      message: 'User logged out',
      userId: userId,
      metadata: {
        'timestamp': DateTime.now().toIso8601String(),
      },
    );
  }

  Future<void> logDataSync({
    required int recordCount,
    required String status,
    String? userId,
  }) {
    return logActivity(
      type: 'data_sync',
      message: 'Health data synced to cloud',
      userId: userId,
      metadata: {
        'recordCount': recordCount,
        'status': status,
        'timestamp': DateTime.now().toIso8601String(),
      },
    );
  }

  Future<void> logError({
    required String message,
    required String stackTrace,
    String? context,
    String? userId,
  }) {
    return logActivity(
      type: 'error',
      message: message,
      level: LogLevel.error,
      userId: userId,
      metadata: {
        'context': context,
        'stackTrace': stackTrace,
        'timestamp': DateTime.now().toIso8601String(),
      },
    );
  }

  Future<List<AppLog>> getUserActivityLogs(String userId, [int limit = 100]) async {
    final snapshot = await _userActivities(userId)
        .orderBy('timestamp', descending: true)
        .limit(limit)
        .get();

    return snapshot.docs
        .map((doc) => AppLog.fromJson(doc.data(), doc.id))
        .toList();
  }

  Stream<List<AppLog>> getUserActivityLogsStream(String userId, [int limit = 50]) {
    return _userActivities(userId)
        .orderBy('timestamp', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) => snapshot.docs
            .map((doc) => AppLog.fromJson(doc.data(), doc.id))
            .toList());
  }

  Future<List<AppLog>> getAllLogs([int limit = 500]) async {
    final snapshot = await _firestore
        .collection('logs')
        .orderBy('timestamp', descending: true)
        .limit(limit)
        .get();

    return snapshot.docs
        .map((doc) => AppLog.fromJson(doc.data(), doc.id))
        .toList();
  }

  Future<List<AppLog>> getLogsByType(String userId, String type, [int limit = 100]) async {
    final logs = await getUserActivityLogs(userId, 500);
    return logs.where((log) => log.type == type).take(limit).toList();
  }

  Future<ActivitySummary> getActivitySummary(String userId) async {
    final activities = await getUserActivityLogs(userId, 500);
    final profileLastLogin =
        activities.any((log) => log.type == 'login') ? null : await _getProfileLastLogin(userId);

    return _buildSummary(
      activities,
      profileLastLogin: profileLastLogin,
    );
  }

  Stream<ActivitySummary> getActivitySummaryStream(String userId) {
    return getUserActivityLogsStream(userId, 500).asyncMap((activities) async {
      final profileLastLogin = activities.any((log) => log.type == 'login')
          ? null
          : await _getProfileLastLogin(userId);

      return _buildSummary(
        activities,
        profileLastLogin: profileLastLogin,
      );
    });
  }

  ActivitySummary _buildSummary(
    List<AppLog> activities, {
    DateTime? profileLastLogin,
  }) {
    final lastLoginLog = _firstOfType(activities, 'login');
    final lastSyncLog = _firstOfType(activities, 'data_sync');

    return ActivitySummary(
      totalLogins: activities.where((log) => log.type == 'login').length,
      totalLogouts: activities.where((log) => log.type == 'logout').length,
      totalSyncs: activities.where((log) => log.type == 'data_sync').length,
      totalErrors: activities.where((log) => log.type == 'error').length,
      lastLogin: lastLoginLog?.timestamp ?? profileLastLogin,
      lastSync: lastSyncLog?.timestamp,
      usedProfileFallback: lastLoginLog == null && profileLastLogin != null,
    );
  }

  AppLog? _firstOfType(List<AppLog> activities, String type) {
    for (final log in activities) {
      if (log.type == type) {
        return log;
      }
    }
    return null;
  }

  Future<DateTime?> _getProfileLastLogin(String userId) async {
    final userDoc = await _firestore.collection('users').doc(userId).get();
    final userData = userDoc.data();
    final timestamp = userData?['lastLogin'];

    if (timestamp is Timestamp) {
      return timestamp.toDate();
    }
    if (timestamp is DateTime) {
      return timestamp;
    }
    return null;
  }
}
