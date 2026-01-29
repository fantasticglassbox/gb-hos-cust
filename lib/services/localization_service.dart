import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/services/api_service.dart';

/// Localization service that loads translations from hotel_setting
/// Supports: Bahasa (ID), English (EN), Chinese (ZH)
class LocalizationService {
  static final LocalizationService _instance = LocalizationService._internal();
  factory LocalizationService() => _instance;
  LocalizationService._internal();

  Map<String, Map<String, String>> _translations = {};
  String _currentLanguage = 'EN'; // Default to English

  /// Get current language code
  String get currentLanguage => _currentLanguage;

  /// Set current language (ID, EN, or ZH)
  Future<void> setLanguage(String languageCode) async {
    if (['ID', 'EN', 'ZH'].contains(languageCode.toUpperCase())) {
      _currentLanguage = languageCode.toUpperCase();
      // Save preference
      await StorageService.saveLanguagePreference(_currentLanguage);
    }
  }

  /// Load saved language preference or use default from hotel settings
  Future<void> loadLanguagePreference() async {
    // First check if user has a saved preference
    final savedLanguage = await StorageService.getLanguagePreference();
    if (savedLanguage != null && ['ID', 'EN', 'ZH'].contains(savedLanguage)) {
      _currentLanguage = savedLanguage;
      return;
    }

    // If no saved preference, use default_lang from hotel settings
    try {
      final cachedSetting = await StorageService.getCachedHotelSetting();
      if (cachedSetting != null && cachedSetting['default_lang'] != null) {
        final defaultLang = cachedSetting['default_lang'] as String;
        if (['ID', 'EN', 'ZH'].contains(defaultLang.toUpperCase())) {
          _currentLanguage = defaultLang.toUpperCase();
          // Save as preference so it persists
          await StorageService.saveLanguagePreference(_currentLanguage);
        }
      }
    } catch (e) {
      debugPrint('Error loading default language from hotel settings: $e');
      // Keep default 'EN' if error
    }
  }

  /// Load localization from hotel setting
  Future<void> loadLocalization() async {
    try {
      // Try to get from cache first
      final cachedSetting = await StorageService.getCachedHotelSetting();
      if (cachedSetting != null && cachedSetting['localization'] != null) {
        _parseLocalization(cachedSetting['localization'] as String);
        // Also check for default_lang in cached setting
        if (cachedSetting['default_lang'] != null) {
          final defaultLang = cachedSetting['default_lang'] as String;
          if (['ID', 'EN', 'ZH'].contains(defaultLang.toUpperCase())) {
            // Only use default_lang if no saved preference exists
            final savedLanguage = await StorageService.getLanguagePreference();
            if (savedLanguage == null) {
              _currentLanguage = defaultLang.toUpperCase();
              await StorageService.saveLanguagePreference(_currentLanguage);
            }
          }
        }
        return;
      }

      // If not in cache, fetch from API
      final hotelSetting = await ApiService.getHotelSetting();
      if (hotelSetting != null) {
        if (hotelSetting.localization != null &&
            hotelSetting.localization!.isNotEmpty) {
          _parseLocalization(hotelSetting.localization!);
        }
        // Cache the setting
        await StorageService.cacheHotelSetting(hotelSetting.toJson());

        // Set default language if no saved preference exists
        if (hotelSetting.defaultLang != null) {
          final savedLanguage = await StorageService.getLanguagePreference();
          if (savedLanguage == null) {
            final defaultLang = hotelSetting.defaultLang!.toUpperCase();
            if (['ID', 'EN', 'ZH'].contains(defaultLang)) {
              _currentLanguage = defaultLang;
              await StorageService.saveLanguagePreference(_currentLanguage);
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Error loading localization: $e');
      // Use empty translations on error
      _translations = {};
    }
  }

  /// Parse localization JSON string
  void _parseLocalization(String localizationJson) {
    try {
      if (localizationJson.isEmpty || localizationJson == '{}') {
        _translations = {};
        return;
      }

      final Map<String, dynamic> parsed = jsonDecode(localizationJson);
      _translations = {};

      // Parse each language - handle both uppercase and lowercase keys
      final languageMap = {
        'ID': ['ID', 'id', 'Id'],
        'EN': ['EN', 'en', 'En'],
        'ZH': ['ZH', 'zh', 'Zh'],
      };

      for (final entry in languageMap.entries) {
        final langCode = entry.key;
        final possibleKeys = entry.value;

        // Try to find the language data with any case variation
        dynamic langData;
        for (final key in possibleKeys) {
          if (parsed.containsKey(key)) {
            langData = parsed[key];
            break;
          }
        }

        if (langData != null && langData is Map) {
          _translations[langCode] = Map<String, String>.from(
            langData.map(
                (key, value) => MapEntry(key.toString(), value.toString())),
          );
        }
      }
    } catch (e) {
      debugPrint('Error parsing localization JSON: $e');
      _translations = {};
    }
  }

  /// Get translated string for a key
  /// Falls back to key if translation not found
  String translate(String key, {Map<String, String>? params}) {
    final langTranslations = _translations[_currentLanguage] ?? {};
    String? translation = langTranslations[key];

    // Fallback to English if current language doesn't have the key
    if (translation == null && _currentLanguage != 'EN') {
      translation = _translations['EN']?[key];
    }

    // Fallback to key itself if no translation found
    translation ??= key;

    // Replace parameters if provided
    if (params != null && translation != null) {
      String result = translation!;
      params.forEach((paramKey, paramValue) {
        // Replace {$paramKey} format (e.g., {$number}, {$count})
        // Build pattern correctly: for paramKey='number', we want to match '{$number}'
        // In Dart string interpolation, '{\$$paramKey}' creates '{$number}' when paramKey='number'
        final pattern = '{\$$paramKey}';
        result = result.replaceAll(pattern, paramValue);
        // Also try without $ for compatibility (in case JSON uses {number} format)
        final patternWithoutDollar = '{$paramKey}';
        result = result.replaceAll(patternWithoutDollar, paramValue);
      });
      translation = result;
    }

    // Ensure we always return a non-null String
    return translation ?? key;
  }

  /// Get all available languages
  List<String> getAvailableLanguages() {
    return _translations.keys.toList();
  }

  /// Check if a language is available
  bool hasLanguage(String languageCode) {
    return _translations.containsKey(languageCode.toUpperCase());
  }

  /// Clear cached translations
  void clear() {
    _translations = {};
    _currentLanguage = 'EN';
  }
}
