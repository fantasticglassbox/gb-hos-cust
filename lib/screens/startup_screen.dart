import 'dart:async';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:gb_hos_cust/screens/ads_screen.dart';
import 'package:gb_hos_cust/services/auth_service.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/notification_service.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/utils/display_size_helper.dart';

class StartupScreen extends StatefulWidget {
  const StartupScreen({super.key});

  @override
  State<StartupScreen> createState() => _StartupScreenState();
}

class _StartupScreenState extends State<StartupScreen> {
  String _statusMessage = "Initializing...";
  String? _uuid;
  String _appVersion = '';
  Timer? _timer;
  StreamSubscription? _checkInSubscription;
  StreamSubscription? _checkOutSubscription;

  @override
  void initState() {
    super.initState();
    _loadVersion();
    _setupNotificationListeners();
    _startSetup();
  }

  Future<void> _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (!mounted) return;
    setState(() {
      _appVersion = 'v${info.version} (${info.buildNumber})';
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _checkInSubscription?.cancel();
    _checkOutSubscription?.cancel();
    super.dispose();
  }

  void _setupNotificationListeners() {
    final notificationService = NotificationService();

    // Listen for check-in events
    _checkInSubscription = notificationService.onCheckIn.listen((data) {
      debugPrint('Check-in event received: $data');
      // Could show a welcome message or refresh UI
    });

    // Listen for check-out events
    _checkOutSubscription = notificationService.onCheckOut.listen((_) {
      debugPrint('Check-out event received');
      // Optionally navigate back to a "waiting for check-in" state
      // For now, just clear data - user can still browse services
    });
  }

  Future<void> _startSetup() async {
    setState(() => _statusMessage = "Checking registration...");

    // 1. Init Auth (Check Token or Register UUID)
    final isAuthenticated = await AuthService.initAuth();
    _uuid = await AuthService.getDeviceUUID();

    if (isAuthenticated) {
      // Sync check-in status from server (required for placing orders)
      setState(() => _statusMessage = "Syncing check-in status...");
      final syncResult = await NotificationService().syncCheckInStatus();
      debugPrint('[STARTUP] syncCheckInStatus result: $syncResult');

      // Verify check-in ID was stored
      final checkInId = await StorageService.getCheckInId();
      debugPrint('[STARTUP] Check-in ID after sync: $checkInId');

      // Retry sync once if check-in ID is missing but sync reported success
      if (checkInId == null && syncResult) {
        debugPrint('[STARTUP] Retrying sync - ID missing despite success');
        await NotificationService().syncCheckInStatus();
        final retryId = await StorageService.getCheckInId();
        debugPrint('[STARTUP] Check-in ID after retry: $retryId');
      }

      // Load hotel settings
      await _loadHotelSettings();
      // Force load display size to ensure we have the latest value
      await DisplaySizeHelper().forceReload();

      // Final verification
      final hasCheckIn = await StorageService.hasActiveCheckIn();
      final finalCheckInId = await StorageService.getCheckInId();
      if (hasCheckIn) {
        final guestName = await StorageService.getCheckInGuestName();
        debugPrint(
            '[STARTUP] Active check-in: ID=$finalCheckInId, guest=$guestName');
      } else {
        debugPrint('[STARTUP] No active check-in - device ready for guest');
      }

      _navigateToAds();
    } else {
      setState(() => _statusMessage = "Waiting for activation...");
      _startPolling();
    }
  }

  Future<void> _loadHotelSettings() async {
    setState(() => _statusMessage = "Loading settings...");
    try {
      final hotelSetting = await ApiService.getHotelSetting();
      if (hotelSetting != null) {
        await StorageService.cacheHotelSetting(hotelSetting.toJson());
        // Load translations after caching settings
        await LocalizationService().loadLocalization();
        // Load saved language preference
        await LocalizationService().loadLanguagePreference();
      }
    } catch (e) {
      // Ignore errors - settings are optional
      debugPrint('Error loading hotel settings: $e');
    }
  }

  void _startPolling() {
    _timer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      final isActivated = await AuthService.pollStatus();
      if (isActivated) {
        timer.cancel();

        // Sync check-in status after activation (required for placing orders)
        setState(() => _statusMessage = "Syncing check-in status...");
        await NotificationService().syncCheckInStatus();

        // Verify check-in ID
        final checkInId = await StorageService.getCheckInId();
        debugPrint('[STARTUP-POLL] Check-in ID after sync: $checkInId');

        // Load hotel settings after activation
        await _loadHotelSettings();
        // Force load display size to ensure we have the latest value
        await DisplaySizeHelper().forceReload();

        _navigateToAds();
      }
    });
  }

  void _navigateToAds() {
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => const AdsScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.tablet_android, size: 80, color: Colors.teal),
              const SizedBox(height: 24),
              const CircularProgressIndicator(color: Colors.teal),
              const SizedBox(height: 24),
              Text(
                _statusMessage,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
              ),
              if (_uuid != null) ...[
                const SizedBox(height: 16),
                const Text("Device ID:", style: TextStyle(color: Colors.grey)),
                const SizedBox(height: 4),
                SelectableText(
                  _uuid!,
                  style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2),
                ),
                const SizedBox(height: 8),
                const Text(
                  "Please provide this ID to the System Administrator",
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
              ],
              if (_appVersion.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text(
                  _appVersion,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.grey,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
