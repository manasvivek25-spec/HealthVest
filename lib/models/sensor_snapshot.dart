enum SignalQuality {
  stable,
  moderateNoise,
  poor,
}

enum SensorDataSource {
  demo,
  hardware,
}

class SensorSnapshot {
  const SensorSnapshot({
    required this.timestamp,
    required this.heartRate,
    required this.spo2,
    required this.steps,
    required this.postureAngle,
    required this.ecgSample,
    required this.signalQuality,
    required this.source,
  });

  final DateTime timestamp;
  final int heartRate;
  final int spo2;
  final int steps;
  final double postureAngle;
  final double ecgSample;
  final SignalQuality signalQuality;
  final SensorDataSource source;

  String get postureStatus {
    if (postureAngle >= 80) return 'Good posture';
    if (postureAngle >= 65) return 'Needs correction';
    return 'Bad posture';
  }

  String get rhythmLabel {
    if (heartRate > 110) return 'Tachycardia';
    if (heartRate < 60) return 'Bradycardia';
    if (signalQuality == SignalQuality.poor) return 'Artifact risk';
    return 'Sinus rhythm';
  }
}
