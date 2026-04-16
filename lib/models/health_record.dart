import 'package:cloud_firestore/cloud_firestore.dart';

class HealthRecord {
  final String id;
  final String userId;
  final DateTime timestamp;
  final int heartRate;
  final int spo2;
  final int steps;
  final double postureAngle;

  HealthRecord({
    required this.id,
    required this.userId,
    required this.timestamp,
    required this.heartRate,
    required this.spo2,
    required this.steps,
    required this.postureAngle,
  });

  // Convert to Firestore JSON
  Map<String, dynamic> toJson() {
    return {
      'userId': userId,
      'timestamp': Timestamp.fromDate(timestamp),
      'heartRate': heartRate,
      'spo2': spo2,
      'steps': steps,
      'postureAngle': postureAngle,
    };
  }

  // Create from Firestore document
  factory HealthRecord.fromJson(Map<String, dynamic> json, String docId) {
    return HealthRecord(
      id: docId,
      userId: json['userId'] as String,
      timestamp: (json['timestamp'] as Timestamp).toDate(),
      heartRate: json['heartRate'] as int,
      spo2: json['spo2'] as int,
      steps: json['steps'] as int,
      postureAngle: (json['postureAngle'] as num).toDouble(),
    );
  }
}

class UserProfile {
  final String uid;
  final String email;
  final String displayName;
  final DateTime createdAt;
  final DateTime? lastLogin;

  UserProfile({
    required this.uid,
    required this.email,
    required this.displayName,
    required this.createdAt,
    this.lastLogin,
  });

  Map<String, dynamic> toJson() {
    return {
      'uid': uid,
      'email': email,
      'displayName': displayName,
      'createdAt': Timestamp.fromDate(createdAt),
      if (lastLogin != null) 'lastLogin': Timestamp.fromDate(lastLogin!),
    };
  }

  factory UserProfile.fromJson(Map<String, dynamic> json, String uid) {
    return UserProfile(
      uid: uid,
      email: json['email'] as String? ?? '',
      displayName: json['displayName'] as String? ?? '',
      createdAt: json['createdAt'] is Timestamp
          ? (json['createdAt'] as Timestamp).toDate()
          : DateTime.now(),
      lastLogin: json['lastLogin'] is Timestamp
          ? (json['lastLogin'] as Timestamp).toDate()
          : null,
    );
  }
}
