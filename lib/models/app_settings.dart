enum SensorMode {
  auto,
  demo,
  hardware,
}

class AppSettings {
  const AppSettings({
    this.sensorMode = SensorMode.hardware,
    this.lowSpo2Threshold = 92,
    this.highHeartRateThreshold = 120,
    this.postureAngleThreshold = 80,
    this.alertsEnabled = true,
    this.quietModeEnabled = false,
    this.showOnboarding = true,
  });

  final SensorMode sensorMode;
  final int lowSpo2Threshold;
  final int highHeartRateThreshold;
  final int postureAngleThreshold;
  final bool alertsEnabled;
  final bool quietModeEnabled;
  final bool showOnboarding;

  AppSettings copyWith({
    SensorMode? sensorMode,
    int? lowSpo2Threshold,
    int? highHeartRateThreshold,
    int? postureAngleThreshold,
    bool? alertsEnabled,
    bool? quietModeEnabled,
    bool? showOnboarding,
  }) {
    return AppSettings(
      sensorMode: sensorMode ?? this.sensorMode,
      lowSpo2Threshold: lowSpo2Threshold ?? this.lowSpo2Threshold,
      highHeartRateThreshold:
          highHeartRateThreshold ?? this.highHeartRateThreshold,
      postureAngleThreshold:
          postureAngleThreshold ?? this.postureAngleThreshold,
      alertsEnabled: alertsEnabled ?? this.alertsEnabled,
      quietModeEnabled: quietModeEnabled ?? this.quietModeEnabled,
      showOnboarding: showOnboarding ?? this.showOnboarding,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'sensorMode': sensorMode.name,
      'lowSpo2Threshold': lowSpo2Threshold,
      'highHeartRateThreshold': highHeartRateThreshold,
      'postureAngleThreshold': postureAngleThreshold,
      'alertsEnabled': alertsEnabled,
      'quietModeEnabled': quietModeEnabled,
      'showOnboarding': showOnboarding,
    };
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final modeName = json['sensorMode'] as String?;
    return AppSettings(
      sensorMode: SensorMode.values.firstWhere(
        (mode) => mode.name == modeName,
        orElse: () => SensorMode.auto,
      ),
      lowSpo2Threshold: json['lowSpo2Threshold'] as int? ?? 92,
      highHeartRateThreshold: json['highHeartRateThreshold'] as int? ?? 120,
      postureAngleThreshold: json['postureAngleThreshold'] as int? ?? 80,
      alertsEnabled: json['alertsEnabled'] as bool? ?? true,
      quietModeEnabled: json['quietModeEnabled'] as bool? ?? false,
      showOnboarding: json['showOnboarding'] as bool? ?? true,
    );
  }
}
