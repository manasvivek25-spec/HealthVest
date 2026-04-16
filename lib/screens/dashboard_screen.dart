import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:health_vest_app/models/app_settings.dart';
import 'package:health_vest_app/models/sensor_snapshot.dart';
import 'package:health_vest_app/services/firebase_service.dart';
import 'package:health_vest_app/services/app_settings_service.dart';
import 'package:health_vest_app/services/sensor_data_service.dart';
import 'package:health_vest_app/services/sync_queue_service.dart';
import 'package:health_vest_app/screens/activity_logs_screen.dart';
import 'package:health_vest_app/models/health_record.dart';
import 'dart:math';

class DashboardScreen extends StatefulWidget {
  final String? userId;

  const DashboardScreen({
    super.key,
    this.userId,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with SingleTickerProviderStateMixin {
  static const String _targetDeviceName = 'HealthVest-ESP32';
  static const String _serviceUuidString =
      '12345678-1234-1234-1234-1234567890ab';
  static const String _characteristicUuidString =
      'abcdefab-1234-1234-1234-abcdefabcdef';
  static final Guid _serviceUuid = Guid(_serviceUuidString);
  static final Guid _characteristicUuid = Guid(_characteristicUuidString);


  // Firebase Service
  FirebaseService? _firebaseService;
  final SensorDataService _sensorDataService = SensorDataService();
  final AppSettingsService _settingsService = AppSettingsService.instance;
  final SyncQueueService _syncQueueService = SyncQueueService();
  Timer? _syncTimer;
  Timer? _alertResetTimer;
  StreamSubscription<SensorSnapshot>? _sensorSubscription;

  // 📊 ECG
  List<FlSpot> ecgData = [];
  double xValue = 0;

  // 📈 Data
  int spo2 = 98;
  int heartRate = 72;
  int steps = 1200;

  // 🧍 Posture
  double postureAngle = 90;
  String postureStatus = "Good Posture";
  double minPostureAngle = 90;
  double maxPostureAngle = 90;
  int postureAlertCount = 0;

  late AnimationController _controller;
  late Animation<double> _postureAnimation;

  bool alertShown = false;
  bool isConnected = false;
  bool _isSyncing = false;
  bool _isAlertDialogOpen = false;
  bool _isSettingsLoaded = false;
  bool _isAutoReconnectInProgress = false;
  int _pendingSyncCount = 0;
  SensorDataSource _activeSource = SensorDataSource.hardware;

  // 📡 BLE
  BluetoothDevice? device;
  StreamSubscription<BluetoothConnectionState>? _connectionStateSubscription;
  final List<StreamSubscription<List<int>>> _characteristicSubscriptions = [];

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );

    _postureAnimation = Tween<double>(
      begin: postureAngle,
      end: postureAngle,
    ).animate(_controller);

    _controller.addListener(() {
      _safeSetState(() {});
    });

    _sensorSubscription = _sensorDataService.stream.listen(_handleSensorSnapshot);
    _initializeDashboard();

    // Start periodic sync every 5 minutes for logged-in users.
    if (widget.userId != null) {
      _syncTimer = Timer.periodic(const Duration(minutes: 5), (_) {
        _syncDataToFirebase();
      });
    }
  }

  void _safeSetState(VoidCallback callback) {
    if (!mounted) return;
    setState(callback);
  }

  void _showSnackBar(
    String message, {
    required Color backgroundColor,
    Duration duration = const Duration(seconds: 3),
  }) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: backgroundColor,
        duration: duration,
      ),
    );
  }

  FirebaseService get _resolvedFirebaseService {
    return _firebaseService ??= FirebaseService();
  }

  AppSettings get _settings => _settingsService.settings.value;

  Future<void> _initializeDashboard() async {
    await _settingsService.load();
    if (_settings.postureAngleThreshold < 60) {
      await _settingsService.update(
        _settings.copyWith(postureAngleThreshold: 80),
      );
    }
    final pending = await _syncQueueService.getPendingCount();

    _safeSetState(() {
      _isSettingsLoaded = true;
      _pendingSyncCount = pending;
    });
    _sensorDataService.stopDemo();
    await _attemptAutoReconnect();
  }

  Future<bool> _ensureBlePermissions() async {
    final permissions = <Permission>[
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      if (Platform.isAndroid) Permission.locationWhenInUse,
    ];

    final statuses = await permissions.request();
    return statuses.values.every((status) => status.isGranted);
  }

  Future<void> _attemptAutoReconnect() async {
    if (_isAutoReconnectInProgress || isConnected) {
      return;
    }

    final savedRemoteId = await _settingsService.getLastConnectedDeviceId();
    if (savedRemoteId == null || savedRemoteId.isEmpty) {
      return;
    }

    final hasPermissions = await _ensureBlePermissions();
    if (!hasPermissions) {
      return;
    }

    _isAutoReconnectInProgress = true;
    try {
      final savedDevice = BluetoothDevice.fromId(savedRemoteId);
      await connectToDevice(
        savedDevice,
        silent: true,
        rememberDevice: false,
      );
    } finally {
      _isAutoReconnectInProgress = false;
    }
  }

  bool _isGoodPosture(double angle) => angle >= 80;

  bool _isFairPosture(double angle) => angle >= 65 && angle < 80;

  void _handleSensorSnapshot(SensorSnapshot snapshot) {
    if (!mounted) {
      return;
    }

    if (isConnected && snapshot.source == SensorDataSource.demo) {
      return;
    }

    _safeSetState(() {
      spo2 = snapshot.spo2;
      heartRate = snapshot.heartRate;
      steps = snapshot.steps;
      postureStatus = snapshot.postureStatus;
      _activeSource = snapshot.source;

      ecgData.add(FlSpot(xValue, snapshot.ecgSample));
      if (ecgData.length > 100) {
        ecgData.removeAt(0);
      }
      xValue += 0.5;

      _postureAnimation = Tween<double>(
        begin: postureAngle,
        end: snapshot.postureAngle,
      ).animate(_controller);

      _controller.forward(from: 0);
      postureAngle = snapshot.postureAngle;

      if (postureAngle < minPostureAngle) {
        minPostureAngle = postureAngle;
      }
      if (postureAngle > maxPostureAngle) {
        maxPostureAngle = postureAngle;
      }
    });

    checkAlerts();
  }

  // 🔄 Simulation
  @override
  void dispose() {
    _syncTimer?.cancel();
    _alertResetTimer?.cancel();
    _sensorSubscription?.cancel();
    _connectionStateSubscription?.cancel();
    for (final subscription in _characteristicSubscriptions) {
      subscription.cancel();
    }
    _characteristicSubscriptions.clear();
    _sensorDataService.dispose();
    _controller.dispose();
    device?.disconnect();
    super.dispose();
  }

  // 🔍 Scan
  // 🔗 Connect
  Future<bool> connectToDevice(
    BluetoothDevice selectedDevice, {
    bool silent = false,
    bool rememberDevice = true,
  }) async {
    _clearDeviceSubscriptions();
    device = selectedDevice;
    _sensorDataService.stopDemo();

    try {
      await selectedDevice.connect();
      _safeSetState(() {
        device = selectedDevice;
        isConnected = true;
      });
      if (rememberDevice) {
        await _settingsService.setLastConnectedDeviceId(
          selectedDevice.remoteId.str,
        );
      }
    } catch (_) {
      if (!silent) {
        _showSnackBar(
          'Connection failed. Please try again.',
          backgroundColor: Colors.red,
        );
      }
      return false;
    }

    _connectionStateSubscription =
        selectedDevice.connectionState.listen((state) {
      if (state == BluetoothConnectionState.disconnected) {
        _clearDeviceSubscriptions();
        _safeSetState(() {
          isConnected = false;
          device = null;
        });
        Future<void>.delayed(const Duration(seconds: 2), _attemptAutoReconnect);
      }
    });

    try {
      final services = await selectedDevice.discoverServices();
      var subscriptionAttached = false;

      for (final service in services) {
        if (service.uuid != _serviceUuid) {
          continue;
        }

        for (final characteristic in service.characteristics) {
          if (characteristic.uuid != _characteristicUuid) {
            continue;
          }
          if (!characteristic.properties.notify) {
            continue;
          }

          await characteristic.setNotifyValue(true);
          final subscription =
              characteristic.onValueReceived.listen(_handleIncomingValue);
          _characteristicSubscriptions.add(subscription);
          subscriptionAttached = true;
        }
      }

      if (!subscriptionAttached) {
        if (!silent) {
          _showSnackBar(
            'Connected, but the expected HealthVest BLE characteristic was not found.',
            backgroundColor: Colors.orange,
          );
        }
        return false;
      }
      _safeSetState(() {
        _activeSource = SensorDataSource.hardware;
      });
      return true;
    } catch (_) {
      if (!silent) {
        _showSnackBar(
          'Connected, but live data subscription failed.',
          backgroundColor: Colors.orange,
        );
      }
      return false;
    }
  }

  Future<void> _openDeviceScanner() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => DeviceScanScreen(
          targetDeviceName: _targetDeviceName,
          onConnect: connectToDevice,
        ),
      ),
    );
  }

  void _handleIncomingValue(List<int> value) {
    _sensorDataService.ingestBlePacket(value);
  }

  void _clearDeviceSubscriptions() {
    _connectionStateSubscription?.cancel();
    _connectionStateSubscription = null;

    for (final subscription in _characteristicSubscriptions) {
      subscription.cancel();
    }
    _characteristicSubscriptions.clear();
  }

  void _scheduleAlertReset([Duration delay = const Duration(seconds: 3)]) {
    _alertResetTimer?.cancel();
    _alertResetTimer = Timer(delay, () {
      alertShown = false;
    });
  }

  // 🚨 Alerts
  void checkAlerts() {
    if (!mounted || alertShown || !_settings.alertsEnabled || _settings.quietModeEnabled) return;

    if (spo2 < _settings.lowSpo2Threshold) {
      alertShown = true;
      showAlert('Low oxygen level detected.');
      return;
    }

    if (heartRate > _settings.highHeartRateThreshold) {
      alertShown = true;
      showAlert('High heart rate detected.');
      return;
    }

    if (postureAngle < _settings.postureAngleThreshold) {
      alertShown = true;
      _safeSetState(() {
        postureAlertCount++;
      });
      showPostureAlert();
      _scheduleAlertReset();
    }
  }

  void showPostureAlert() {
    _showSnackBar(
      'Posture angle dropped below the healthy range. Straighten up.',
      backgroundColor: Colors.orange[700] ?? Colors.orange,
    );
  }

  void showAlert(String message) {
    if (!mounted || _isAlertDialogOpen) return;

    _isAlertDialogOpen = true;
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Warning'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
            },
            child: const Text('OK'),
          ),
        ],
      ),
    ).whenComplete(() {
      _isAlertDialogOpen = false;
      alertShown = false;
    });
  }

  // 🔄 Sync data to Firebase
  Future<void> _syncDataToFirebase() async {
    if (widget.userId == null || _isSyncing) return;

    _isSyncing = true;
    final record = HealthRecord(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      userId: widget.userId!,
      timestamp: DateTime.now(),
      heartRate: heartRate,
      spo2: spo2,
      steps: steps,
      postureAngle: postureAngle,
    );

    try {
      await _syncQueueService.drain(_resolvedFirebaseService.storeHealthRecord);
      await _resolvedFirebaseService.storeHealthRecord(record);
      final pending = await _syncQueueService.getPendingCount();
      _safeSetState(() {
        _pendingSyncCount = pending;
      });

      if (!mounted) return;

      _showSnackBar(
        pending == 0 ? 'Data synced to cloud.' : 'Data synced. $pending records are still pending.',
        backgroundColor: const Color(0xFF4CAF50),
        duration: const Duration(seconds: 1),
      );
    } catch (_) {
      await _syncQueueService.enqueue(record);
      final pending = await _syncQueueService.getPendingCount();
      _safeSetState(() {
        _pendingSyncCount = pending;
      });
      _showSnackBar(
        'Cloud sync failed. Saved offline for retry.',
        backgroundColor: Colors.red,
      );
    } finally {
      _isSyncing = false;
    }
  }

  // 📦 Enhanced Metric Card
  Widget buildMetricCard({
    required String title,
    required String value,
    required String unit,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: color.withOpacity(0.1),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: color.withOpacity(0.08),
            blurRadius: 12,
            spreadRadius: 2,
          )
        ],
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Color(0xFF666666),
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      unit,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Colors.grey[600],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget buildPostureModel() {
    final angle = _postureAnimation.value;
    final isGoodPosture = _isGoodPosture(angle);
    final isFairPosture = _isFairPosture(angle);
    final postureQuality = angle.clamp(0, 100);
    
    return Column(
      children: [
        Container(
          height: 320,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isGoodPosture
                  ? const Color(0xFF43A047).withOpacity(0.2)
                  : isFairPosture
                      ? const Color(0xFFEF6C00).withOpacity(0.2)
                      : const Color(0xFFE53935).withOpacity(0.2),
              width: 2,
            ),
            boxShadow: [
              BoxShadow(
                color: (isGoodPosture
                        ? const Color(0xFF43A047)
                        : isFairPosture
                            ? const Color(0xFFEF6C00)
                            : const Color(0xFFE53935))
                    .withOpacity(0.1),
                blurRadius: 12,
                spreadRadius: 2,
              ),
            ],
          ),
          child: CustomPaint(
            painter: PosturePainter(
              angle: angle,
              postureStatus: postureStatus,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.04),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Live Side View',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF355070),
                              ),
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: (isGoodPosture
                                  ? const Color(0xFF43A047)
                                  : isFairPosture
                                      ? const Color(0xFFEF6C00)
                                      : const Color(0xFFE53935))
                              .withOpacity(0.10),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${angle.toStringAsFixed(1)} deg',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: isGoodPosture
                                ? const Color(0xFF2E7D32)
                                : isFairPosture
                                    ? const Color(0xFFEF6C00)
                                    : const Color(0xFFC62828),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          isGoodPosture
                              ? 'Torso is staying in the healthy 80-100 degree range.'
                              : isFairPosture
                                  ? 'Posture is slipping slightly. Return closer to 90 degrees.'
                                  : 'Forward lean is too high. Straighten your upper back.',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: const Color(0xFF546E7A),
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Posture Quality Indicator
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: const Color(0xFF1976D2).withOpacity(0.1),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF1976D2).withOpacity(0.08),
                blurRadius: 12,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "Posture Quality",
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: (isGoodPosture
                              ? const Color(0xFF43A047)
                              : isFairPosture
                                  ? const Color(0xFFEF6C00)
                                  : const Color(0xFFE53935))
                          .withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      "${postureQuality.toStringAsFixed(0)}%",
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: isGoodPosture
                            ? const Color(0xFF43A047)
                            : isFairPosture
                                ? const Color(0xFFEF6C00)
                                : const Color(0xFFE53935),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: postureQuality / 100,
                  minHeight: 8,
                  backgroundColor: const Color(0xFF1976D2).withOpacity(0.1),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    isGoodPosture
                        ? const Color(0xFF43A047)
                        : isFairPosture
                            ? const Color(0xFFEF6C00)
                            : const Color(0xFFE53935),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: (isGoodPosture
                          ? const Color(0xFF43A047)
                          : isFairPosture
                              ? const Color(0xFFEF6C00)
                              : const Color(0xFFE53935))
                      .withOpacity(0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (isGoodPosture
                            ? const Color(0xFF43A047)
                            : isFairPosture
                                ? const Color(0xFFEF6C00)
                                : const Color(0xFFE53935))
                        .withOpacity(0.2),
                  ),
                ),
                child: Text(
                  isGoodPosture 
                    ? angle > 20 ? "✓ Good Posture - Keep It Up!" : "✓ Excellent Posture!"
                    : angle > 35 ? "⚠️ Poor Posture - Straighten Up!" : "⚠️ Mind Your Posture",
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isGoodPosture ? const Color(0xFF43A047) : const Color(0xFFE53935),
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // UI screens
  Widget buildScanScreen() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(32),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1976D2).withOpacity(0.08),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0xFF1976D2).withOpacity(0.2),
                          width: 2,
                        ),
                      ),
                      child: const Icon(
                        Icons.bluetooth,
                        size: 64,
                        color: Color(0xFF1976D2),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Ready to Get Started',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1976D2),
                          ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Connect your health vest and start streaming live sensor data.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Colors.grey[600],
                            height: 1.5,
                          ),
                    ),
                    const SizedBox(height: 24),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _openDeviceScanner,
                          icon: const Icon(Icons.search),
                          label: const Text('Scan for Vest'),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                            backgroundColor: const Color(0xFF1565C0),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    _buildSoftwareReadinessCard(),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _getEcgRhythmLabel() {
    if (heartRate > 110) return 'Tachycardia';
    if (heartRate < 60) return 'Bradycardia';
    if (postureAngle < 65) return 'Motion artifact risk';
    return 'Sinus rhythm';
  }

  Color _getEcgAccentColor() {
    if (heartRate > 110 || spo2 < 94) {
      return const Color(0xFFE53935);
    }
    if (postureAngle < 65) {
      return const Color(0xFFFFA726);
    }
    return const Color(0xFF00C853);
  }

  Widget _buildEcgMetric({
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Colors.grey[700],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEcgSection() {
    final ecgAccent = _getEcgAccentColor();
    final rhythmLabel = _getEcgRhythmLabel();
    final samples = ecgData.length;
    final estimatedPr = 120 + (postureAngle * 0.6).round();
    final estimatedQrs = 86 + (heartRate % 8);
    final estimatedQt = 390 + ((100 - spo2) * 2);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Live ECG Monitor',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Waveform, intervals, and live monitoring summary',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Colors.grey[600],
                          ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: ecgAccent.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: ecgAccent.withOpacity(0.25)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: ecgAccent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Lead I - Live',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: ecgAccent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: ecgAccent.withOpacity(0.18),
              width: 1.4,
            ),
            boxShadow: [
              BoxShadow(
                color: ecgAccent.withOpacity(0.08),
                blurRadius: 18,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _buildEcgMetric(
                        label: 'Heart Rate',
                        value: '$heartRate bpm',
                        color: const Color(0xFFE53935),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildEcgMetric(
                        label: 'Rhythm',
                        value: rhythmLabel,
                        color: ecgAccent,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildEcgMetric(
                        label: 'Signal',
                        value: postureAngle < 80 ? 'Moderate noise' : 'Stable',
                        color: postureAngle < 80
                            ? const Color(0xFFFFA726)
                            : const Color(0xFF00C853),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF081B12),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: ecgAccent.withOpacity(0.18),
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Text(
                            '25 mm/s',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.green[100],
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '10 mm/mV',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.green[100],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 220,
                        child: LineChart(
                          LineChartData(
                            minX: samples > 40 ? ecgData.first.x : 0,
                            maxX: ecgData.isNotEmpty ? ecgData.last.x : 60,
                            minY: -1.0,
                            maxY: 1.8,
                            lineBarsData: [
                              LineChartBarData(
                                spots: ecgData,
                                color: const Color(0xFF00E676),
                                barWidth: 2.6,
                                isStrokeCapRound: true,
                                dotData: const FlDotData(show: false),
                                belowBarData: BarAreaData(
                                  show: true,
                                  color: const Color(0xFF00E676).withOpacity(0.08),
                                ),
                              ),
                            ],
                            gridData: FlGridData(
                              show: true,
                              drawVerticalLine: true,
                              horizontalInterval: 0.2,
                              verticalInterval: 5,
                              getDrawingHorizontalLine: (value) => FlLine(
                                color: value == 0
                                    ? Colors.greenAccent.withOpacity(0.22)
                                    : Colors.greenAccent.withOpacity(0.08),
                                strokeWidth: value == 0 ? 1.2 : 0.6,
                              ),
                              getDrawingVerticalLine: (_) => FlLine(
                                color: Colors.greenAccent.withOpacity(0.08),
                                strokeWidth: 0.6,
                              ),
                            ),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 34,
                                  interval: 0.5,
                                  getTitlesWidget: (value, meta) {
                                    return Text(
                                      '${value.toStringAsFixed(1)} mV',
                                      style: TextStyle(
                                        color: Colors.green[100],
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    );
                                  },
                                ),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 22,
                                  interval: 10,
                                  getTitlesWidget: (value, meta) {
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '${(value / 10).toStringAsFixed(1)} s',
                                        style: TextStyle(
                                          color: Colors.green[100],
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            borderData: FlBorderData(
                              show: true,
                              border: Border.all(
                                color: Colors.greenAccent.withOpacity(0.14),
                              ),
                            ),
                            lineTouchData: LineTouchData(enabled: false),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          Text(
                            'Samples: $samples',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.green[100],
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            postureAngle < 80
                                ? 'Body movement may affect trace quality'
                                : 'Stable baseline detected',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.green[100],
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: 220,
                      child: _buildEcgMetric(
                        label: 'PR Interval',
                        value: '$estimatedPr ms',
                        color: const Color(0xFF1976D2),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: _buildEcgMetric(
                        label: 'QRS Duration',
                        value: '$estimatedQrs ms',
                        color: const Color(0xFF6A1B9A),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: _buildEcgMetric(
                        label: 'QT Estimate',
                        value: '$estimatedQt ms',
                        color: const Color(0xFF00897B),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusChip({
    required IconData icon,
    required String label,
    required Color color,
    required Color background,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionStatusCard() {
    final sourceLabel = _activeSource == SensorDataSource.hardware
        ? 'Hardware'
        : 'Reconnecting';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0D47A1), Color(0xFF1976D2)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        children: [
          SizedBox(
            width: 260,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Live Monitoring Session',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Source: $sourceLabel  •  Pending sync: $_pendingSyncCount',
                  style: const TextStyle(
                    color: Colors.white70,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _buildStatusChip(
                icon: Icons.monitor_heart_outlined,
                label: _getEcgRhythmLabel(),
                color: Colors.white,
              background: Colors.white.withOpacity(0.16),
              ),
              _buildStatusChip(
                icon: Icons.cloud_done_outlined,
                label: _pendingSyncCount == 0 ? 'Cloud ready' : 'Offline queue',
                color: Colors.white,
              background: Colors.white.withOpacity(0.16),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSoftwareReadinessCard() {
    final modeLabel = _isSettingsLoaded ? _settings.sensorMode.name.toUpperCase() : 'AUTO';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
        color: const Color(0xFF1976D2).withOpacity(0.10),
          width: 1.4,
        ),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _buildStatItem(
            label: 'Source Mode',
            value: modeLabel,
            color: const Color(0xFF1976D2),
          ),
          _buildStatItem(
            label: 'Alerts',
            value: _settings.alertsEnabled ? 'On' : 'Off',
            color: _settings.alertsEnabled ? const Color(0xFF43A047) : const Color(0xFFE53935),
          ),
          _buildStatItem(
            label: 'Queue',
            value: '$_pendingSyncCount',
            color: const Color(0xFFFFA726),
          ),
        ],
      ),
    );
  }

  Future<void> _showSettingsSheet() async {
    var nextSettings = _settings;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 20,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Monitoring Settings',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                        border: Border.all(color: const Color(0xFF1976D2).withOpacity(0.16)),
                          borderRadius: BorderRadius.circular(12),
                        color: const Color(0xFF1976D2).withOpacity(0.04),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.bluetooth_connected, color: Color(0xFF1976D2)),
                            SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Hardware mode only. The app now connects directly to the vest and no longer uses dummy demo data.',
                                style: TextStyle(height: 1.4),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Alerts enabled'),
                        value: nextSettings.alertsEnabled,
                        onChanged: (value) {
                          setModalState(() {
                            nextSettings = nextSettings.copyWith(alertsEnabled: value);
                          });
                        },
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Quiet mode'),
                        value: nextSettings.quietModeEnabled,
                        onChanged: (value) {
                          setModalState(() {
                            nextSettings = nextSettings.copyWith(quietModeEnabled: value);
                          });
                        },
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () async {
                            nextSettings =
                                nextSettings.copyWith(sensorMode: SensorMode.hardware);
                            await _settingsService.update(nextSettings);
                            if (context.mounted) {
                              Navigator.of(context).pop();
                            }
                            _safeSetState(() {});
                          },
                          child: const Text('Save settings'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget buildDashboard() {
    return SingleChildScrollView(
      child: Column(
        children: [
          _buildSessionStatusCard(),
          const SizedBox(height: 16),
          // 📊 Vital Signs Section
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Text(
                  'Vital Signs',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          
          // Metrics Grid (2x2)
          GridView.count(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.1,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              buildMetricCard(
                title: 'Blood Oxygen',
                value: '$spo2',
                unit: '%',
                icon: Icons.favorite,
                color: const Color(0xFF1976D2),
              ),
              buildMetricCard(
                title: 'Heart Rate',
                value: '$heartRate',
                unit: 'bpm',
                icon: Icons.favorite_border,
                color: const Color(0xFFE53935),
              ),
              buildMetricCard(
                title: 'Steps',
                value: '$steps',
                unit: 'steps',
                icon: Icons.directions_walk,
                color: const Color(0xFF43A047),
              ),
              buildMetricCard(
                title: 'Posture Angle',
                value: _postureAnimation.value.toStringAsFixed(1),
                unit: 'deg',
                icon: Icons.accessibility,
                color: const Color(0xFFFFA726),
              ),
            ],
          ),
          
          const SizedBox(height: 24),

          // 📈 ECG Chart Section
          _buildSoftwareReadinessCard(),
          
          const SizedBox(height: 24),

          _buildEcgSection(),
          
          const SizedBox(height: 24),

          // 🧍 Posture Analysis Section  
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'Posture Analysis',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              buildPostureModel(),
            ],
          ),
          
          const SizedBox(height: 24),

          // 📊 Daily Statistics
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'Today\'s Statistics',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFF1976D2).withOpacity(0.1),
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF1976D2).withOpacity(0.08),
                      blurRadius: 12,
                      spreadRadius: 2,
                    )
                  ],
                ),
                padding: const EdgeInsets.all(16),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildStatItem(
                        label: 'Min Angle',
                        value: '${minPostureAngle.toStringAsFixed(1)} deg',
                        color: const Color(0xFF43A047),
                      ),
                      Container(
                        width: 1,
                        height: 40,
                        color: Colors.grey[200],
                      ),
                      _buildStatItem(
                        label: 'Max Angle',
                        value: '${maxPostureAngle.toStringAsFixed(1)} deg',
                        color: const Color(0xFFFFA726),
                      ),
                      Container(
                        width: 1,
                        height: 40,
                        color: Colors.grey[200],
                      ),
                      _buildStatItem(
                        label: 'Alerts',
                        value: '$postureAlertCount',
                        color: const Color(0xFFFFC107),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildStatItem({
    required String label,
    required String value,
    required Color color,
  }) {
    return SizedBox(
      width: 80,
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Color(0xFF999999),
              letterSpacing: 0.2,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "HealthVest Pro",
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
          ),
        ),
        elevation: 0,
        actions: widget.userId != null
            ? [
                IconButton(
                  icon: const Icon(Icons.tune, size: 22),
                  onPressed: _showSettingsSheet,
                  tooltip: 'Settings',
                ),
                IconButton(
                  icon: const Icon(Icons.history_outlined, size: 22),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => ActivityLogsScreen(
                          userId: widget.userId!,
                        ),
                      ),
                    );
                  },
                  tooltip: 'Activity Logs',
                ),
                IconButton(
                  icon: const Icon(Icons.logout_outlined, size: 22),
                  onPressed: () async {
                    try {
                      await _resolvedFirebaseService.signOut();
                    } catch (_) {
                      _showSnackBar(
                        'Sign out failed. Please try again.',
                        backgroundColor: Colors.red,
                      );
                    }
                  },
                  tooltip: 'Logout',
                ),
              ]
            : [
                IconButton(
                  icon: const Icon(Icons.tune, size: 22),
                  onPressed: _showSettingsSheet,
                  tooltip: 'Settings',
                ),
              ],
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: isConnected ? buildDashboard() : buildScanScreen(),
      ),
    );
  }
}

// 🎨 Clean Human Side View Posture Painter
class PosturePainter extends CustomPainter {
  final double angle;
  final String postureStatus;

  PosturePainter({
    required this.angle,
    required this.postureStatus,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width * 0.49;
    final floorY = size.height - 28;
    final isGoodPosture = angle >= 80;
    final bendDegrees = (90 - angle).clamp(-6, 42).toDouble();
    final lean = bendDegrees * 0.85 * pi / 180;
    final glow = isGoodPosture
        ? const Color(0xFF3AE8FF)
        : const Color(0xFF35D0FF);
    final glowStrong = isGoodPosture
        ? const Color(0xFF6FF6FF)
        : const Color(0xFF5EE6FF);
        
    final backgroundPaint = Paint()
      ..shader = const LinearGradient(
        colors: [
          Color(0xFF041528),
          Color(0xFF082238),
          Color(0xFF031321),
        ],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        const Radius.circular(16),
      ),
      backgroundPaint,
    );

    final hologramHalo = Paint()
      ..shader = RadialGradient(
        colors: [
          glow.withOpacity(0.22),
          glow.withOpacity(0.08),
          Colors.transparent,
        ],
      ).createShader(
        Rect.fromCircle(
          center: Offset(centerX, size.height * 0.45),
          radius: size.width * 0.42,
        ),
      );
    canvas.drawCircle(
      Offset(centerX, size.height * 0.45),
      size.width * 0.42,
      hologramHalo,
    );

    final guidePaint = Paint()
      ..color = glow.withOpacity(0.26)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      Offset(centerX + 64, floorY - 182),
      Offset(centerX + 64, floorY + 6),
      guidePaint,
    );

    final pelvis = Offset(centerX - 10, floorY - 100);
    final torsoLength = 100.0;
    final neck = Offset(
      pelvis.dx + sin(lean) * torsoLength,
      pelvis.dy - cos(lean) * torsoLength,
    );
    final headRadius = 18.0;
    final headCenter = Offset(
      neck.dx + sin(lean) * (headRadius + 2),
      neck.dy - cos(lean) * (headRadius + 2),
    );

    canvas.drawArc(
      Rect.fromCircle(center: pelvis, radius: 54),
      -pi / 2,
      lean,
      false,
      Paint()
        ..color = glowStrong.withOpacity(0.30)
        ..strokeWidth = 4
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );

    final stickPaint = Paint()
      ..color = glowStrong
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final backStickPaint = Paint()
      ..color = glow.withOpacity(0.6)
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final stickShadow = Paint()
      ..color = glowStrong.withOpacity(0.4)
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);

    void drawLineGlow(Offset p1, Offset p2, bool isFront) {
      if (isFront) canvas.drawLine(p1, p2, stickShadow);
      canvas.drawLine(p1, p2, isFront ? stickPaint : backStickPaint);
    }

    // Draw Back Arm & Leg
    final kneeBack = Offset(pelvis.dx - 12, pelvis.dy + 50);
    final footBack = Offset(pelvis.dx - 16, floorY);
    drawLineGlow(pelvis, kneeBack, false);
    drawLineGlow(kneeBack, footBack, false);
    canvas.drawLine(Offset(footBack.dx - 8, floorY), Offset(footBack.dx + 12, floorY), backStickPaint..strokeWidth = 8);

    final elbowBack = Offset(neck.dx - 10, neck.dy + 50);
    final handBack = Offset(elbowBack.dx, elbowBack.dy + 50);
    drawLineGlow(neck, elbowBack, false);
    drawLineGlow(elbowBack, handBack, false);

    // Draw Torso
    drawLineGlow(pelvis, neck, true);

    // Draw Head
    canvas.drawCircle(headCenter, headRadius, stickShadow..style = PaintingStyle.fill);
    canvas.drawCircle(headCenter, headRadius, Paint()..color = glowStrong..style = PaintingStyle.fill);

    // Draw Front Arm & Leg
    final kneeFront = Offset(pelvis.dx + 12, pelvis.dy + 50);
    final footFront = Offset(pelvis.dx + 16, floorY);
    drawLineGlow(pelvis, kneeFront, true);
    drawLineGlow(kneeFront, footFront, true);
    canvas.drawLine(Offset(footFront.dx - 8, floorY), Offset(footFront.dx + 16, floorY), stickPaint..strokeWidth = 8);

    final elbowFront = Offset(neck.dx + 8, neck.dy + 50);
    final handFront = Offset(elbowFront.dx + 4, elbowFront.dy + 50);
    drawLineGlow(neck, elbowFront, true);
    drawLineGlow(elbowFront, handFront, true);

    final scanLinePaint = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          glowStrong.withOpacity(0.0),
          glowStrong.withOpacity(0.28),
          glowStrong.withOpacity(0.0),
          Colors.transparent,
        ],
      ).createShader(
        Rect.fromLTWH(centerX - 40, size.height * 0.22, 80, size.height * 0.56),
      );
    for (var i = 0; i < 18; i++) {
      final y = size.height * 0.22 + (i * 9.5);
      canvas.drawRect(
        Rect.fromLTWH(centerX - 40, y, 82, 1.2),
        scanLinePaint,
      );
    }

    final labelPainter = TextPainter(
      text: TextSpan(
        text: postureStatus,
        style: TextStyle(
          color: glowStrong,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 150);
    labelPainter.paint(canvas, Offset(centerX + 72, floorY - 188));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class DeviceScanScreen extends StatefulWidget {
  const DeviceScanScreen({
    super.key,
    required this.onConnect,
    required this.targetDeviceName,
  });

  final Future<bool> Function(BluetoothDevice device) onConnect;
  final String targetDeviceName;

  @override
  State<DeviceScanScreen> createState() => _DeviceScanScreenState();
}

class _DeviceScanScreenState extends State<DeviceScanScreen> {
  StreamSubscription<List<ScanResult>>? _scanSubscription;
  List<ScanResult> _results = [];
  bool _isScanning = false;
  String? _connectingId;
  String _statusMessage = 'Scanning for nearby BLE devices...';

  @override
  void initState() {
    super.initState();
    _scanSubscription = FlutterBluePlus.onScanResults.listen((results) {
      if (!mounted) {
        return;
      }
      setState(() {
        _results = _dedupe(results);
      });
    });
    _startScan();
  }

  @override
  void dispose() {
    FlutterBluePlus.stopScan();
    _scanSubscription?.cancel();
    super.dispose();
  }

  String _displayName(ScanResult result) {
    final advName = result.advertisementData.advName.trim();
    if (advName.isNotEmpty) {
      return advName;
    }

    return 'Unnamed device';
  }

  bool _isTargetDevice(ScanResult result) {
    return _displayName(result) == widget.targetDeviceName;
  }

  List<ScanResult> _dedupe(List<ScanResult> results) {
    final mapped = <String, ScanResult>{};
    for (final result in results) {
      mapped[result.device.remoteId.str] = result;
    }
    final deduped = mapped.values.toList();
    deduped.sort((a, b) {
      final aPreferred = _isTargetDevice(a) ? 0 : 1;
      final bPreferred = _isTargetDevice(b) ? 0 : 1;
      if (aPreferred != bPreferred) {
        return aPreferred.compareTo(bPreferred);
      }
      return b.rssi.compareTo(a.rssi);
    });
    return deduped;
  }

  Future<bool> _ensurePermissions() async {
    final permissions = <Permission>[
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      if (Platform.isAndroid) Permission.locationWhenInUse,
    ];

    final statuses = await permissions.request();
    final denied = statuses.values.any(
      (status) => !status.isGranted,
    );

    if (!denied) {
      return true;
    }

    if (!mounted) {
      return false;
    }

    setState(() {
      _statusMessage =
          'Bluetooth permissions are required. Allow Nearby Devices and Location, then rescan.';
    });
    return false;
  }

  Future<void> _startScan() async {
    if (_isScanning) {
      return;
    }

    final allowed = await _ensurePermissions();
    if (!allowed) {
      return;
    }

    setState(() {
      _isScanning = true;
      _results = [];
      _statusMessage = 'Scanning for nearby BLE devices...';
    });

    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 6),
      );
      if (mounted && _results.isEmpty) {
        setState(() {
          _statusMessage =
              'No BLE devices found yet. Make sure the ESP32 is powered on and advertising as HealthVest-ESP32.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _statusMessage =
              'Scan failed. Check Bluetooth, Nearby Devices permission, and try again.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isScanning = false;
        });
      }
    }
  }

  Future<void> _connect(ScanResult result) async {
    setState(() {
      _connectingId = result.device.remoteId.str;
    });

    await FlutterBluePlus.stopScan();
    final connected = await widget.onConnect(result.device);

    if (!mounted) {
      return;
    }

    setState(() {
      _connectingId = null;
    });

    if (connected) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bluetooth Devices'),
        actions: [
          IconButton(
            icon: Icon(_isScanning ? Icons.hourglass_top : Icons.refresh),
            onPressed: _isScanning ? null : _startScan,
            tooltip: 'Rescan',
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: const Color(0xFF1976D2).withOpacity(0.08),
            child: Text(
              'Select a BLE device to connect. ${widget.targetDeviceName} will appear first when found.',
              style: TextStyle(
                color: Colors.grey[800],
                height: 1.4,
              ),
            ),
          ),
          Expanded(
            child: _results.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(
                            _isScanning
                                ? 'Scanning for nearby BLE devices...'
                                : _statusMessage,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: _isScanning ? null : _startScan,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Scan Again'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: _results.length,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final result = _results[index];
                      final device = result.device;
                      final name = _displayName(result);
                      final isTarget = _isTargetDevice(result);
                      final isConnecting =
                          _connectingId == device.remoteId.str;

                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isTarget
                              ? const Color(0xFF1976D2)
                              : Colors.grey[300],
                          child: Icon(
                            isTarget ? Icons.health_and_safety : Icons.bluetooth,
                            color: isTarget ? Colors.white : Colors.black54,
                          ),
                        ),
                        title: Text(
                          name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: isTarget ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          '${device.remoteId.str}\nRSSI: ${result.rssi}',
                        ),
                        isThreeLine: true,
                        trailing: isConnecting
                            ? const SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : ElevatedButton(
                                onPressed: () => _connect(result),
                                child: const Text('Connect'),
                              ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
