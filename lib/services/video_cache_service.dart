import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

class VideoCacheService {
  static final VideoCacheService _instance = VideoCacheService._internal();
  factory VideoCacheService() => _instance;
  VideoCacheService._internal();

  // Custom cache manager for videos with longer cache duration
  static final _videoCacheManager = CacheManager(
    Config(
      'video_cache',
      stalePeriod: const Duration(days: 7),
      maxNrOfCacheObjects: 50,
    ),
  );

  // Cache to store local file paths for video URLs
  final Map<String, String> _localPathCache = {};

  /// Pre-cache a video from URL and return local file path
  Future<String?> cacheVideo(String url) async {
    // Return cached path if already downloaded
    if (_localPathCache.containsKey(url)) {
      final cachedPath = _localPathCache[url]!;
      if (await File(cachedPath).exists()) {
        return cachedPath;
      }
      // File was deleted, remove from cache
      _localPathCache.remove(url);
    }

    try {
      debugPrint('VideoCacheService: Downloading video: $url');
      final file = await _videoCacheManager.getSingleFile(url);
      final localPath = file.path;
      _localPathCache[url] = localPath;
      debugPrint('VideoCacheService: Cached video at: $localPath');
      return localPath;
    } catch (e) {
      debugPrint('VideoCacheService: Error caching video: $e');
      return null;
    }
  }

  /// Pre-cache multiple videos (call this when ads are loaded)
  Future<Map<String, String>> cacheVideos(List<String> urls) async {
    final results = <String, String>{};

    for (final url in urls) {
      final localPath = await cacheVideo(url);
      if (localPath != null) {
        results[url] = localPath;
      }
    }

    return results;
  }

  /// Get cached local path for a video URL (returns null if not cached)
  String? getCachedPath(String url) {
    return _localPathCache[url];
  }

  /// Check if a video is already cached
  Future<bool> isCached(String url) async {
    if (_localPathCache.containsKey(url)) {
      return await File(_localPathCache[url]!).exists();
    }
    return false;
  }

  /// Clear all cached videos
  Future<void> clearCache() async {
    await _videoCacheManager.emptyCache();
    _localPathCache.clear();
    debugPrint('VideoCacheService: Cache cleared');
  }
}
