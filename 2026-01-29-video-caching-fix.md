# Video Caching Fix - S3 Bandwidth Optimization

**Date:** 2026-01-29
**Branch:** `fix/video-caching-s3-optimization`
**Author:** Claude Code (AI Assistant)

---

## Problem

Video ads in the `AdsScreen` were causing excessive S3 bandwidth usage, leading to high billing costs.

### Root Cause

The `PageView.builder` widget in `AdsScreen` disposes of off-screen widgets and recreates them when they come back into view. Combined with:

1. **No video caching** - `VideoAdPlayer` used `VideoPlayerController.networkUrl()` which streams directly from S3
2. **Carousel auto-rotation** - Ads cycle every 10 seconds via `_scheduleNextAd()`
3. **Widget recreation** - Every time a video ad cycles back into view, a new `VideoAdPlayer` is created, triggering a fresh download from S3

### Impact (Before Fix)

| Metric | Value |
|--------|-------|
| Video size (example) | 10 MB |
| Carousel cycle | ~30 seconds |
| Downloads per hour | 120 |
| Downloads per day | 2,880 |
| **Daily bandwidth per device** | **~28 GB** |
| **141 hotel room tablets** | **~3.9 TB/day** |

---

## Solution

Implemented local video caching so videos are downloaded once and played from local storage.

### Files Changed

#### 1. `pubspec.yaml`
**Change:** Added `flutter_cache_manager` dependency

```yaml
# Added:
flutter_cache_manager: ^3.4.1
```

#### 2. `lib/services/video_cache_service.dart` (NEW FILE)
**Change:** Created a new service to handle video caching

**Features:**
- Downloads videos to local storage using `flutter_cache_manager`
- Caches videos for 7 days (configurable via `stalePeriod`)
- Maintains in-memory map of URL to local file path
- Provides methods: `cacheVideo()`, `cacheVideos()`, `getCachedPath()`, `isCached()`, `clearCache()`

#### 3. `lib/components/video_ad_player.dart`
**Change:** Modified to support playing from local file

**Before:**
```dart
class VideoAdPlayer extends StatefulWidget {
  final String videoUrl;
  // Always streamed from network
}
```

**After:**
```dart
class VideoAdPlayer extends StatefulWidget {
  final String? videoUrl;
  final String? localPath;  // NEW: Cached local file path
  // Prefers local path, falls back to network URL
}
```

#### 4. `lib/screens/ads_screen.dart`
**Changes:**
- Added `VideoCacheService` integration
- Added `_videoCachePaths` map to store cached video paths
- Added `_preCacheVideos()` method called when ads are fetched
- Added `_listenForAdsUpdate()` to handle ad refresh notifications
- Added `_refreshAds()` method to refresh ads and re-cache videos
- Modified `itemBuilder` to pass local path to `VideoAdPlayer`

**Key additions:**
```dart
final _videoCacheService = VideoCacheService();
final Map<String, String> _videoCachePaths = {};

Future<void> _preCacheVideos(List<Ad> ads) async {
  final videoUrls = ads
      .where((ad) => ad.imageUrl.toLowerCase().endsWith('.mp4'))
      .map((ad) => ad.imageUrl)
      .toList();
  final cachedPaths = await _videoCacheService.cacheVideos(videoUrls);
  _videoCachePaths.addAll(cachedPaths);
}
```

#### 5. `lib/services/notification_service.dart`
**Changes:**
- Added `_adsUpdateController` stream controller
- Added `onAdsUpdate` stream getter
- Added `ads_update` case in `_handleMessage()` switch
- Added `_handleAdsUpdate()` method
- Updated `dispose()` to close the new controller

**Purpose:** Allows backend to push notifications when ads are updated, triggering devices to refresh their ads and re-cache videos.

---

## How to Push New Ads

From your backend, send a Firebase push notification with:

```json
{
  "type": "ads_update"
}
```

This triggers all devices to:
1. Clear the ads API cache (`StorageService.clearAdsCache()`)
2. Fetch fresh ads from the API
3. Download and cache any new video files locally

---

## Impact (After Fix)

| Metric | Before | After |
|--------|--------|-------|
| Daily bandwidth per device | ~28 GB | ~10 MB (initial download only) |
| 141 devices daily bandwidth | ~3.9 TB | ~1.4 GB |
| Monthly S3 egress (estimated) | ~117 TB | ~42 GB |

**Estimated cost reduction: ~99.7%**

---

## Testing Checklist

- [ ] Verify videos play correctly from cache
- [ ] Verify carousel rotation works as before
- [ ] Verify new ads are downloaded when `ads_update` notification is received
- [ ] Verify fallback to network works if cache file is missing
- [ ] Test on Android devices
- [ ] Test on iOS devices
- [ ] Monitor S3 bandwidth after deployment

---

## Notes

- Video cache is stored for 7 days by default
- Maximum 50 videos can be cached (configurable in `VideoCacheService`)
- Images already use `CachedNetworkImage` and were not affected by this issue
- The fix is backward compatible - if caching fails, videos still play from network
