import 'dart:convert';
import 'package:flutter/services.dart';

class AppConfig {
  static AppConfig? _instance;
  static AppConfig get instance {
    _instance ??= AppConfig._();
    return _instance!;
  }

  AppConfig._();

  String? _apiUrl;
  String? _wsUrl;
  bool _initialized = false;

  String get apiUrl => _apiUrl ?? 'https://api-hos.glassbox.id/api';

  String get wsUrl {
    if (_wsUrl != null) return _wsUrl!;
    // Derive WebSocket URL from API URL if not explicitly set
    final api = apiUrl;
    if (api.startsWith('https://')) {
      return api.replaceFirst('https://', 'wss://').replaceFirst('/api', '') +
          '/ws';
    } else if (api.startsWith('http://')) {
      return api.replaceFirst('http://', 'ws://').replaceFirst('/api', '') +
          '/ws';
    }
    return 'wss://api-hos.glassbox.id/ws';
  }

  Future<void> load() async {
    if (_initialized) return;

    try {
      final String configString =
          await rootBundle.loadString('lib/config/config.json');
      final Map<String, dynamic> config = jsonDecode(configString);

      _apiUrl = config['apiUrl'] as String?;
      _wsUrl = config['wsUrl'] as String?;
      _initialized = true;
    } catch (e) {
      // If config file doesn't exist or fails to load, use default
      _apiUrl = 'https://api-hos.glassbox.id/api';
      _initialized = true;
    }
  }
}
