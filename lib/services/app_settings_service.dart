import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:health_vest_app/models/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppSettingsService {
  AppSettingsService._();

  static const _storageKey = 'app_settings_v1';
  static final AppSettingsService instance = AppSettingsService._();

  final ValueNotifier<AppSettings> settings = ValueNotifier(const AppSettings());
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) {
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        settings.value = AppSettings.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      }
    } catch (_) {
      // Shared preferences can be unavailable in tests or early bootstrap.
    } finally {
      _loaded = true;
    }
  }

  Future<void> update(AppSettings next) async {
    settings.value = next;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode(next.toJson()));
    } catch (_) {
      // Keep the in-memory settings even if persistence is unavailable.
    }
  }

  Future<String?> getLastConnectedDeviceId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('last_connected_device_id');
    } catch (_) {
      return null;
    }
  }

  Future<void> setLastConnectedDeviceId(String deviceId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_connected_device_id', deviceId);
    } catch (_) {
      // Ignore errors when saving fails
    }
  }
}
