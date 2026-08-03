import 'dart:async';
import 'package:flutter/material.dart';
import 'package:gb_hos_cust/models/ad.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/services/notification_service.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/services/video_cache_service.dart';
import 'package:gb_hos_cust/screens/home_screen.dart';
import 'package:gb_hos_cust/components/video_ad_player.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:gb_hos_cust/utils/idle_detector.dart';

class AdsScreen extends StatefulWidget {
  const AdsScreen({super.key});

  @override
  State<AdsScreen> createState() => _AdsScreenState();
}

class _AdsScreenState extends State<AdsScreen> with WidgetsBindingObserver {
  List<Ad> _ads = [];
  bool _isLoading = true;
  bool _hasActiveCheckIn = false;
  int _currentIndex = 0;
  Timer? _carouselTimer;
  final PageController _pageController = PageController();
  StreamSubscription<Map<String, dynamic>>? _checkInSubscription;
  StreamSubscription<void>? _checkOutSubscription;
  StreamSubscription<void>? _adsUpdateSubscription;
  final _localizationService = LocalizationService();
  final _videoCacheService = VideoCacheService();

  // Map of video URL to local cached path
  final Map<String, String> _videoCachePaths = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // While ads are showing we don't want the idle timer to fire and re-push
    // AdsScreen on top of itself.
    IdleDetector.suppress();
    _checkActiveCheckIn();
    _fetchAds();
    _listenForCheckIn();
    _listenForCheckOut();
    _listenForAdsUpdate();
    _loadLocalization();
  }

  Future<void> _loadLocalization() async {
    await _localizationService.loadLocalization();
    await _localizationService.loadLanguagePreference();
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    IdleDetector.release();
    _carouselTimer?.cancel();
    _pageController.dispose();
    _checkInSubscription?.cancel();
    _checkOutSubscription?.cancel();
    _adsUpdateSubscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      debugPrint('AdsScreen: App resumed, syncing check-in status...');
      _syncAndCheckStatus();
    }
  }

  Future<void> _syncAndCheckStatus() async {
    // Sync from server to get latest status (handles background notifications)
    await NotificationService().syncCheckInStatus();

    // Re-check local storage
    final hasCheckIn = await StorageService.hasActiveCheckIn();
    debugPrint('AdsScreen: After sync, hasActiveCheckIn = $hasCheckIn');

    if (mounted) {
      if (hasCheckIn && !_hasActiveCheckIn) {
        // Check-in happened while in background, navigate to home
        setState(() => _hasActiveCheckIn = true);
        _navigateToHome();
      } else if (!hasCheckIn && _hasActiveCheckIn) {
        // Check-out happened while in background, lock screen
        setState(() => _hasActiveCheckIn = false);
      }
    }
  }

  Future<void> _checkActiveCheckIn() async {
    final hasCheckIn = await StorageService.hasActiveCheckIn();
    if (mounted) {
      setState(() => _hasActiveCheckIn = hasCheckIn);
    }
    debugPrint('AdsScreen: hasActiveCheckIn = $hasCheckIn');
  }

  void _listenForCheckIn() {
    _checkInSubscription = NotificationService().onCheckIn.listen((data) async {
      debugPrint('AdsScreen: Check-in event received: $data');

      // Re-check storage to confirm check-in was saved
      final hasCheckIn = await StorageService.hasActiveCheckIn();
      debugPrint('AdsScreen: After event, hasActiveCheckIn = $hasCheckIn');

      if (mounted && hasCheckIn) {
        setState(() => _hasActiveCheckIn = true);
        // Auto-navigate to HomeScreen when checked in by reception
        _navigateToHome();
      }
    });
  }

  void _listenForCheckOut() {
    _checkOutSubscription = NotificationService().onCheckOut.listen((_) {
      debugPrint('AdsScreen: Check-out event received, locking screen');
      if (mounted) {
        setState(() => _hasActiveCheckIn = false);
      }
    });
  }

  void _listenForAdsUpdate() {
    _adsUpdateSubscription = NotificationService().onAdsUpdate.listen((_) {
      debugPrint('AdsScreen: Ads update received, refreshing ads...');
      _refreshAds();
    });
  }

  /// Refresh ads and re-cache videos (called when ads are updated from server)
  Future<void> _refreshAds() async {
    // Clear existing video cache paths (new videos will be downloaded)
    _videoCachePaths.clear();

    // Cancel carousel while refreshing
    _carouselTimer?.cancel();

    if (mounted) {
      setState(() => _isLoading = true);
    }

    // Fetch fresh ads (will bypass cache since it was cleared)
    await _fetchAds();
  }

  Future<void> _fetchAds() async {
    try {
      final ads = await ApiService.getAds();
      if (mounted) {
        // Filter ads by period (only show ads that are currently active)
        final activeAds = ads.where((ad) => ad.isCurrentlyActive()).toList();

        // Pre-cache all video ads
        await _preCacheVideos(activeAds);

        setState(() {
          _ads = activeAds;
          _isLoading = false;
        });
        // Wait for PageView to be built before starting carousel
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _startCarousel();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Pre-cache all video ads to local storage
  Future<void> _preCacheVideos(List<Ad> ads) async {
    final videoUrls = ads
        .where((ad) => ad.imageUrl.toLowerCase().endsWith('.mp4'))
        .map((ad) => ad.imageUrl)
        .toList();

    if (videoUrls.isEmpty) return;

    debugPrint('AdsScreen: Pre-caching ${videoUrls.length} video(s)...');

    final cachedPaths = await _videoCacheService.cacheVideos(videoUrls);
    _videoCachePaths.addAll(cachedPaths);

    debugPrint('AdsScreen: Cached ${cachedPaths.length} video(s) locally');
  }

  void _startCarousel() {
    if (_ads.isEmpty) return;
    _scheduleNextAd();
  }

  void _scheduleNextAd() {
    // Cancel existing timer
    _carouselTimer?.cancel();

    if (_ads.isEmpty || !_pageController.hasClients) return;

    // Get duration for current ad (default to 10 seconds)
    final currentAd = _ads[_currentIndex];
    final durationSeconds =
        currentAd.durationSeconds > 0 ? currentAd.durationSeconds : 10;

    // Schedule next ad based on current ad's duration
    _carouselTimer = Timer(Duration(seconds: durationSeconds), () {
      if (_pageController.hasClients && _ads.isNotEmpty) {
        int nextIndex = (_currentIndex + 1) % _ads.length;
        _pageController.animateToPage(
          nextIndex,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  void _onTapScreen() {
    // Only navigate if there's an active check-in
    if (!_hasActiveCheckIn) return;
    _navigateToHome();
  }

  void _navigateToHome() {
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) =>
            const HomeScreen(),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }

    if (_ads.isEmpty) {
      // Fallback if no ads
      return Scaffold(
        backgroundColor: Colors.black,
        body: InkWell(
          onTap: _onTapScreen,
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!_hasActiveCheckIn) ...[
                  Icon(
                    Icons.hourglass_empty,
                    size: 64,
                    color: Colors.white.withOpacity(0.7),
                  ),
                  const SizedBox(height: 24),
                ],
                Text(
                  _hasActiveCheckIn
                      ? _localizationService.translate('tap_to_start')
                      : _localizationService.translate('waiting_for_checkin'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.9),
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 2,
                  ),
                ),
                if (!_hasActiveCheckIn) ...[
                  const SizedBox(height: 12),
                  Text(
                    _localizationService.translate('contact_reception'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.6),
                      fontSize: 14,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: _onTapScreen,
        child: Stack(
          children: [
            // Carousel
            PageView.builder(
              controller: _pageController,
              itemCount: _ads.length,
              onPageChanged: (index) {
                setState(() => _currentIndex = index);
                // Restart timer with new ad's duration
                _scheduleNextAd();
              },
              itemBuilder: (context, index) {
                final ad = _ads[index];
                final isVideo = ad.imageUrl.toLowerCase().endsWith('.mp4');

                if (isVideo) {
                  // Use cached local path if available
                  final localPath = _videoCachePaths[ad.imageUrl];
                  return VideoAdPlayer(
                    videoUrl: ad.imageUrl,
                    localPath: localPath,
                  );
                }
                return CachedNetworkImage(
                  imageUrl: ad.imageUrl,
                  fit: BoxFit.cover,
                  errorWidget: (context, url, error) =>
                      Container(color: Colors.black),
                );
              },
            ),

            // Gradient Overlay for Text Visibility
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              height: 200,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withOpacity(0.8),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),

            // Call to Action
            Positioned(
              bottom: 50,
              left: 0,
              right: 0,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_hasActiveCheckIn)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Icon(
                          Icons.hourglass_empty,
                          size: 32,
                          color: Colors.white.withOpacity(0.7),
                        ),
                      ),
                    Text(
                      _hasActiveCheckIn
                          ? _localizationService.translate('tap_to_start')
                          : _localizationService
                              .translate('waiting_for_checkin'),
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.9),
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 2,
                        shadows: [
                          Shadow(
                            blurRadius: 10,
                            color: Colors.black.withOpacity(0.5),
                          ),
                        ],
                      ),
                    ),
                    if (!_hasActiveCheckIn)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _localizationService.translate('contact_reception'),
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.6),
                            fontSize: 14,
                            shadows: [
                              Shadow(
                                blurRadius: 10,
                                color: Colors.black.withOpacity(0.5),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
