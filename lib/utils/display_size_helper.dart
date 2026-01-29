import 'package:flutter/foundation.dart';
import 'package:gb_hos_cust/services/storage_service.dart';

/// Helper class to manage display size scaling for accessibility
/// Supports: normal, large, extra_large
class DisplaySizeHelper {
  static final DisplaySizeHelper _instance = DisplaySizeHelper._internal();
  factory DisplaySizeHelper() => _instance;
  DisplaySizeHelper._internal();

  String _currentSize = 'normal';
  Future<void>? _loadFuture;
  bool _isLoading = false;
  bool _hasLoaded = false;

  /// Get current display size
  String get currentSize => _currentSize;

  /// Load display size from storage
  Future<void> loadDisplaySize() async {
    // If already loading, wait for the existing load
    if (_isLoading && _loadFuture != null) {
      return _loadFuture!;
    }

    // If already loaded, return immediately
    if (_hasLoaded) {
      return;
    }

    _isLoading = true;
    _loadFuture = _doLoadDisplaySize();
    await _loadFuture;
    _isLoading = false;
    _hasLoaded = true;
  }

  Future<void> _doLoadDisplaySize() async {
    final size = await StorageService.getDisplaySize();
    _currentSize = size;
    debugPrint('[DisplaySizeHelper] Loaded display size: $_currentSize');
    debugPrint(
        '[DisplaySizeHelper] Font scale: $fontScale, Icon scale: $iconScale, Spacing scale: $spacingScale');
  }

  /// Force reload display size (clears cache and reloads)
  Future<void> forceReload() async {
    _hasLoaded = false;
    _isLoading = false;
    _loadFuture = null;
    await loadDisplaySize();
  }

  /// Ensure display size is loaded (loads if not already loaded)
  Future<void> ensureLoaded() async {
    if (!_hasLoaded) {
      await loadDisplaySize();
    } else if (_isLoading && _loadFuture != null) {
      await _loadFuture;
    }
  }

  /// Get font scale multiplier based on display size
  double get fontScale {
    switch (_currentSize) {
      case 'large':
        return 1.4; // 40% larger - more noticeable
      case 'extra_large':
        return 1.8; // 80% larger - very noticeable
      default:
        return 1.0; // normal
    }
  }

  /// Get icon scale multiplier based on display size
  double get iconScale {
    switch (_currentSize) {
      case 'large':
        return 1.35; // 35% larger - more noticeable
      case 'extra_large':
        return 1.7; // 70% larger - very noticeable
      default:
        return 1.0; // normal
    }
  }

  /// Get spacing scale multiplier based on display size
  double get spacingScale {
    switch (_currentSize) {
      case 'large':
        return 1.25; // 25% larger spacing - more noticeable
      case 'extra_large':
        return 1.5; // 50% larger spacing - very noticeable
      default:
        return 1.0; // normal
    }
  }

  /// Scale a font size value
  double scaleFontSize(double baseSize) {
    return baseSize * fontScale;
  }

  /// Scale an icon size value
  double scaleIconSize(double baseSize) {
    return baseSize * iconScale;
  }

  /// Scale a spacing/padding value
  double scaleSpacing(double baseSize) {
    return baseSize * spacingScale;
  }
}
