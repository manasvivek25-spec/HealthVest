import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:health_vest_app/models/health_record.dart';
import 'package:health_vest_app/services/logging_service.dart';

class FirebaseService {
  FirebaseService({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    LoggingService? logger,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _firestore = firestore ?? FirebaseFirestore.instance,
        _logger = logger ?? LoggingService();

  static const Duration _authRecoveryTimeout = Duration(seconds: 3);

  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;
  final LoggingService _logger;

  User? get currentUser => _auth.currentUser;

  Stream<User?> get authStateChanges => _auth.authStateChanges();

  bool _verifyUserOwnership(String userId) {
    if (!isAuthenticated()) {
      throw FirebaseAuthException(
        code: 'not-authenticated',
        message: 'Please sign in to continue.',
      );
    }

    if (currentUser!.uid != userId) {
      throw FirebaseAuthException(
        code: 'permission-denied',
        message: 'You can only access your own data.',
      );
    }

    return true;
  }

  bool isAuthenticated() {
    return currentUser != null;
  }

  Future<User> signUp(String email, String password, String displayName) async {
    final normalizedName = displayName.trim();
    final user = await _runAuthOperation(
      action: () => _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      ),
      operation: 'sign up',
    );

    final now = DateTime.now();

    await _upsertUserProfile(
      user: user,
      email: email,
      displayName: normalizedName,
      createdAt: now,
      lastLogin: now,
    );
    await _updateDisplayName(user, normalizedName);

    await _logger.logActivity(
      userId: user.uid,
      type: 'signup',
      message: 'New user account created',
      metadata: {
        'email': email,
        'displayName': normalizedName,
        'timestamp': now.toIso8601String(),
      },
    );

    return _auth.currentUser ?? user;
  }

  Future<User> signIn(String email, String password) async {
    final user = await _runAuthOperation(
      action: () => _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      ),
      operation: 'sign in',
    );

    final now = DateTime.now();
    await _upsertUserProfile(
      user: user,
      email: user.email ?? email,
      lastLogin: now,
    );
    await _logger.logLogin(email, userId: user.uid);

    return _auth.currentUser ?? user;
  }

  Future<void> signOut() async {
    final userId = _auth.currentUser?.uid;

    try {
      if (userId != null) {
        await _logger.logLogout(userId: userId);
      }
    } catch (_) {
      // Logout should still proceed even if activity logging fails.
    }

    try {
      await _auth.signOut();
    } catch (error, stackTrace) {
      await _logger.logError(
        userId: userId,
        message: 'Sign out failed: $error',
        stackTrace: stackTrace.toString(),
        context: 'signOut',
      );
      rethrow;
    }
  }

  Future<UserProfile?> getUserProfile(String uid) async {
    _verifyUserOwnership(uid);

    final doc = await _firestore.collection('users').doc(uid).get();
    if (!doc.exists) {
      return null;
    }

    final data = doc.data();
    if (data == null) {
      return null;
    }

    return UserProfile.fromJson(data, uid);
  }

  Future<void> storeHealthRecord(HealthRecord record) async {
    _verifyUserOwnership(record.userId);

    try {
      await _firestore
          .collection('users')
          .doc(record.userId)
          .collection('healthRecords')
          .doc(record.id)
          .set(record.toJson());

      await _logger.logDataSync(
        userId: record.userId,
        recordCount: 1,
        status: 'success',
      );
    } catch (error, stackTrace) {
      await _logger.logError(
        userId: record.userId,
        message: 'Failed to store health record: $error',
        stackTrace: stackTrace.toString(),
        context: 'storeHealthRecord',
      );
      rethrow;
    }
  }

  Future<List<HealthRecord>> getHealthRecords(
    String userId, {
    Duration lookback = const Duration(hours: 24),
  }) async {
    _verifyUserOwnership(userId);

    final cutoffTime = DateTime.now().subtract(lookback);
    final snapshot = await _firestore
        .collection('users')
        .doc(userId)
        .collection('healthRecords')
        .where('timestamp', isGreaterThan: Timestamp.fromDate(cutoffTime))
        .orderBy('timestamp', descending: true)
        .limit(500)
        .get();

    return snapshot.docs
        .map((doc) => HealthRecord.fromJson(doc.data(), doc.id))
        .toList();
  }

  Stream<List<HealthRecord>> getHealthRecordsStream(
    String userId, {
    Duration lookback = const Duration(hours: 24),
  }) {
    _verifyUserOwnership(userId);

    final cutoffTime = DateTime.now().subtract(lookback);

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('healthRecords')
        .where('timestamp', isGreaterThan: Timestamp.fromDate(cutoffTime))
        .orderBy('timestamp', descending: true)
        .limit(500)
        .snapshots()
        .map((snapshot) => snapshot.docs
            .map((doc) => HealthRecord.fromJson(doc.data(), doc.id))
            .toList());
  }

  Future<Map<String, dynamic>> getDailySummary(String userId, DateTime date) async {
    _verifyUserOwnership(userId);

    final startOfDay = DateTime(date.year, date.month, date.day);
    final endOfDay = startOfDay.add(const Duration(days: 1));

    try {
      final snapshot = await _firestore
          .collection('users')
          .doc(userId)
          .collection('healthRecords')
          .where(
            'timestamp',
            isGreaterThanOrEqualTo: Timestamp.fromDate(startOfDay),
          )
          .where(
            'timestamp',
            isLessThan: Timestamp.fromDate(endOfDay),
          )
          .get();

      if (snapshot.docs.isEmpty) {
        return _emptyDailySummary();
      }

      final records = snapshot.docs
          .map((doc) => HealthRecord.fromJson(doc.data(), doc.id))
          .toList();

      int totalHeartRate = 0;
      int totalSpo2 = 0;
      int totalSteps = 0;
      double totalAngle = 0;

      for (final record in records) {
        totalHeartRate += record.heartRate;
        totalSpo2 += record.spo2;
        totalSteps += record.steps;
        totalAngle += record.postureAngle;
      }

      return {
        'avgHeartRate': (totalHeartRate / records.length).round(),
        'avgSpo2': (totalSpo2 / records.length).round(),
        'totalSteps': totalSteps,
        'avgPostureAngle': (totalAngle / records.length).toStringAsFixed(1),
        'recordCount': records.length,
      };
    } catch (error, stackTrace) {
      await _logger.logError(
        userId: userId,
        message: 'Failed to build daily summary: $error',
        stackTrace: stackTrace.toString(),
        context: 'getDailySummary',
      );
      return _emptyDailySummary();
    }
  }

  Map<String, dynamic> _emptyDailySummary() {
    return {
      'avgHeartRate': 0,
      'avgSpo2': 0,
      'totalSteps': 0,
      'avgPostureAngle': '0.0',
      'recordCount': 0,
    };
  }

  Future<User> _runAuthOperation({
    required Future<UserCredential> Function() action,
    required String operation,
  }) async {
    try {
      final credential = await action();
      return _resolveAuthenticatedUser(
        operation: operation,
        credential: credential,
      );
    } on FirebaseAuthException catch (error, stackTrace) {
      await _logger.logError(
        userId: _auth.currentUser?.uid,
        message: 'Firebase auth failed during $operation: ${error.code}',
        stackTrace: stackTrace.toString(),
        context: operation,
      );
      rethrow;
    } catch (error, stackTrace) {
      final recoveredUser = await _recoverUserFromKnownPigeonError(
        operation: operation,
        error: error,
      );
      if (recoveredUser != null) {
        return recoveredUser;
      }

      await _logger.logError(
        userId: _auth.currentUser?.uid,
        message: 'Unexpected auth failure during $operation: $error',
        stackTrace: stackTrace.toString(),
        context: operation,
      );
      rethrow;
    }
  }

  Future<User> _resolveAuthenticatedUser({
    required String operation,
    UserCredential? credential,
  }) async {
    final existingUser = credential?.user ?? _auth.currentUser;
    if (existingUser != null) {
      return existingUser;
    }

    return authStateChanges
        .where((user) => user != null)
        .cast<User>()
        .first
        .timeout(
          _authRecoveryTimeout,
          onTimeout: () => throw StateError(
            'Firebase Auth did not finish $operation in time.',
          ),
        );
  }

  Future<User?> _recoverUserFromKnownPigeonError({
    required String operation,
    required Object error,
  }) async {
    if (!_isKnownPigeonUserDetailsError(error)) {
      return null;
    }

    try {
      return await _resolveAuthenticatedUser(operation: operation);
    } catch (_) {
      return null;
    }
  }

  bool _isKnownPigeonUserDetailsError(Object error) {
    final message = error.toString();
    return message.contains('PigeonUserDetails') &&
        (message.contains('List<Object?>') ||
            message.contains('List<dynamic>') ||
            message.contains("type 'List"));
  }

  Future<void> _upsertUserProfile({
    required User user,
    required String email,
    required DateTime lastLogin,
    String? displayName,
    DateTime? createdAt,
  }) async {
    final userRef = _firestore.collection('users').doc(user.uid);
    final snapshot = await userRef.get();
    final existingData = snapshot.data();

    final resolvedCreatedAt = createdAt ??
        _toDateTime(existingData?['createdAt']) ??
        user.metadata.creationTime ??
        lastLogin;

    final resolvedDisplayName = _resolveDisplayName(
      displayName: displayName,
      existingData: existingData,
      user: user,
    );

    await userRef.set(
      UserProfile(
        uid: user.uid,
        email: email,
        displayName: resolvedDisplayName,
        createdAt: resolvedCreatedAt,
        lastLogin: lastLogin,
      ).toJson(),
      SetOptions(merge: true),
    );
  }

  String _resolveDisplayName({
    required Map<String, dynamic>? existingData,
    required User user,
    String? displayName,
  }) {
    final normalizedName = displayName?.trim();
    if (normalizedName != null && normalizedName.isNotEmpty) {
      return normalizedName;
    }

    final existingName = (existingData?['displayName'] as String?)?.trim();
    if (existingName != null && existingName.isNotEmpty) {
      return existingName;
    }

    final authName = user.displayName?.trim();
    if (authName != null && authName.isNotEmpty) {
      return authName;
    }

    return 'HealthVest User';
  }

  Future<void> _updateDisplayName(User user, String displayName) async {
    if (displayName.isEmpty || user.displayName == displayName) {
      return;
    }

    try {
      await user.updateDisplayName(displayName);
      await user.reload();
    } catch (_) {
      // Firestore profile remains the source of truth if auth profile update fails.
    }
  }

  DateTime? _toDateTime(Object? value) {
    if (value is Timestamp) {
      return value.toDate();
    }
    if (value is DateTime) {
      return value;
    }
    return null;
  }
}
