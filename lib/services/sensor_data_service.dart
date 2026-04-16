import 'dart:async';
import 'dart:math';

import 'package:health_vest_app/models/sensor_snapshot.dart';

class SensorPacketParser {
  const SensorPacketParser();

  SensorSnapshot? parse(List<int> packet, {required int totalSteps}) {
    if (packet.length < 4) {
      return null;
    }

    final spo2 = packet[0].clamp(80, 100);
    final heartRate = packet[1].clamp(40, 180);
    final stepsDelta = packet[2].clamp(0, 8);
    final postureAngle = packet[3].clamp(0, 100).toDouble();
    final ecgSample = packet.length >= 6
        ? ((((packet[4] << 8) | packet[5]) & 0x03FF) / 1023.0) * 2.6 - 1.0
        : ((packet[3] / 100.0) * 2.2) - 1.0;

    return SensorSnapshot(
      timestamp: DateTime.now(),
      heartRate: heartRate,
      spo2: spo2,
      steps: totalSteps + stepsDelta,
      postureAngle: postureAngle,
      ecgSample: ecgSample,
      signalQuality: _qualityFor(postureAngle),
      source: SensorDataSource.hardware,
    );
  }

  SignalQuality _qualityFor(double postureAngle) {
    if (postureAngle < 65) return SignalQuality.poor;
    if (postureAngle < 80) return SignalQuality.moderateNoise;
    return SignalQuality.stable;
  }
}

class SensorDataService {
  SensorDataService({SensorPacketParser? parser})
      : _parser = parser ?? const SensorPacketParser();

  final SensorPacketParser _parser;
  final _controller = StreamController<SensorSnapshot>.broadcast();
  final List<SensorSnapshot> _history = [];

  Timer? _demoTimer;
  double _xValue = 0;
  int _steps = 1200;
  SensorSnapshot? _latest;

  Stream<SensorSnapshot> get stream => _controller.stream;
  List<SensorSnapshot> get history => List.unmodifiable(_history);
  SensorSnapshot? get latest => _latest;

  void startDemo() {
    _demoTimer?.cancel();
    var tick = 0;
    _demoTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      tick++;
      _steps += tick % 2;
      final posture = 76.0 + ((tick % 20) * 1.1);
      emit(
        SensorSnapshot(
          timestamp: DateTime.now(),
          heartRate: 72 + (tick % 6),
          spo2: 96 + (tick % 3),
          steps: _steps,
          postureAngle: posture,
          ecgSample: _generateEcgWave(_xValue),
          signalQuality: posture < 65
              ? SignalQuality.poor
              : posture < 80
                  ? SignalQuality.moderateNoise
                  : SignalQuality.stable,
          source: SensorDataSource.demo,
        ),
      );
      _xValue += 0.5;
    });
  }

  void stopDemo() {
    _demoTimer?.cancel();
    _demoTimer = null;
  }

  void ingestBlePacket(List<int> packet) {
    final parsed = _parser.parse(packet, totalSteps: _steps);
    if (parsed == null) {
      return;
    }
    _steps = parsed.steps;
    emit(parsed);
  }

  void emit(SensorSnapshot snapshot) {
    _latest = snapshot;
    _history.add(snapshot);
    if (_history.length > 180) {
      _history.removeAt(0);
    }
    _controller.add(snapshot);
  }

  void dispose() {
    stopDemo();
    _controller.close();
  }

  double _generateEcgWave(double x) {
    final phase = x % 60;

    if (phase < 8) {
      return 0.08 * sin(phase * 0.65);
    }
    if (phase < 12) {
      return 0.28 * sin((phase - 8) * pi / 4);
    }
    if (phase < 16) {
      return -0.18 + ((phase - 12) * 0.04);
    }
    if (phase < 18) {
      return 1.55 - (phase - 16) * 0.5;
    }
    if (phase < 20) {
      return -0.72 + (phase - 18) * 0.32;
    }
    if (phase < 28) {
      return 0.12 * sin((phase - 20) * pi / 8);
    }
    if (phase < 40) {
      return 0.02 * sin((phase - 28) * 0.8);
    }
    if (phase < 52) {
      return 0.36 * sin((phase - 40) * pi / 12);
    }
    return 0.03 * sin((phase - 52) * 0.9);
  }
}
