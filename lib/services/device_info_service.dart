import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class DeviceInfo {
  final String deviceId;
  final String deviceType; // 'android' or 'ios'
  final String? manufacturer;
  final String? model;
  final String? brand; // Android only
  final String? deviceName; // iOS only

  DeviceInfo({
    required this.deviceId,
    required this.deviceType,
    this.manufacturer,
    this.model,
    this.brand,
    this.deviceName,
  });

  String get displayName {
    if (deviceType == 'android') {
      return '${manufacturer ?? brand ?? 'Unknown'} ${model ?? 'Device'}';
    } else {
      return deviceName ?? model ?? 'iOS Device';
    }
  }
}

class DeviceInfoService {
  static final DeviceInfoService _instance = DeviceInfoService._internal();
  factory DeviceInfoService() => _instance;
  DeviceInfoService._internal();

  static const _uuid = Uuid();
  static const _deviceUuidKey = 'device_uuid';

  DeviceInfo? _cachedInfo;

  /// Get device information including persistent device ID
  /// Uses a pure UUID that is stored persistently and guaranteed to be unique
  Future<DeviceInfo> getDeviceInfo() async {
    if (_cachedInfo != null) {
      return _cachedInfo!;
    }

    final deviceInfoPlugin = DeviceInfoPlugin();
    
    // Get or create a persistent UUID
    final deviceId = await _getOrCreateDeviceUuid();

    if (Platform.isAndroid) {
      final androidInfo = await deviceInfoPlugin.androidInfo;
      _cachedInfo = DeviceInfo(
        deviceId: deviceId,
        deviceType: 'android',
        manufacturer: androidInfo.manufacturer,
        model: androidInfo.model,
        brand: androidInfo.brand,
      );
    } else if (Platform.isIOS) {
      final iosInfo = await deviceInfoPlugin.iosInfo;
      _cachedInfo = DeviceInfo(
        deviceId: deviceId,
        deviceType: 'ios',
        manufacturer: 'Apple',
        model: iosInfo.model,
        deviceName: iosInfo.name,
      );
    } else {
      _cachedInfo = DeviceInfo(
        deviceId: deviceId,
        deviceType: Platform.operatingSystem,
      );
    }

    debugPrint(
        'Device Info: ${_cachedInfo!.deviceId} - ${_cachedInfo!.displayName}');
    return _cachedInfo!;
  }

  /// Get or create a persistent UUID for this device
  Future<String> _getOrCreateDeviceUuid() async {
    final prefs = await SharedPreferences.getInstance();
    
    // Try to get existing UUID
    String? storedUuid = prefs.getString(_deviceUuidKey);
    
    if (storedUuid != null && storedUuid.isNotEmpty) {
      return storedUuid;
    }
    
    // Generate a new UUID v4 (random UUID)
    final newUuid = _uuid.v4();
    
    // Store it persistently
    await prefs.setString(_deviceUuidKey, newUuid);
    debugPrint('Generated new device UUID: $newUuid');
    
    return newUuid;
  }

  /// Get just the device ID (for backward compatibility)
  Future<String> getDeviceId() async {
    final info = await getDeviceInfo();
    return info.deviceId;
  }
}
