import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gb_hos_cust/screens/startup_screen.dart';
import 'package:gb_hos_cust/config/app_config.dart';
import 'package:gb_hos_cust/services/notification_service.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/utils/display_size_helper.dart';
import 'package:gb_hos_cust/utils/idle_detector.dart';

// Handle background messages (must be top-level function)
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint('Background message: ${message.data}');

  final data = message.data;
  final type = data['type'];

  try {
    final prefs = await SharedPreferences.getInstance();

    if (type == 'check_in') {
      // Save check-in data in background
      final checkInId = int.tryParse(data['check_in_id']?.toString() ?? '');
      final roomId = int.tryParse(data['room_id']?.toString() ?? '');
      final guestName = data['guest_name']?.toString() ?? '';
      final checkedInAt = data['checked_in_at']?.toString() ?? '';

      if (checkInId != null && roomId != null) {
        await prefs.setInt('check_in_id', checkInId);
        await prefs.setInt('room_id', roomId);
        await prefs.setString('check_in_guest_name', guestName);
        await prefs.setString('check_in_at', checkedInAt);
        debugPrint('Background: Check-in data saved');
      }
    } else if (type == 'check_out') {
      // Clear check-in data in background
      await prefs.remove('check_in_id');
      await prefs.remove('room_id');
      await prefs.remove('check_in_guest_name');
      await prefs.remove('check_in_at');
      debugPrint('Background: Check-in data cleared');
    } else if (type == 'hotel_setting_update') {
      // Reload hotel settings in background
      debugPrint('Background: Hotel setting update received');
      try {
        final hotelSetting = await ApiService.getHotelSetting();
        if (hotelSetting != null) {
          await StorageService.cacheHotelSetting(hotelSetting.toJson());
          // Reload localization
          await LocalizationService().loadLocalization();
          // Reload saved language preference
          await LocalizationService().loadLanguagePreference();
          // Reload display size
          await DisplaySizeHelper().loadDisplaySize();
          debugPrint(
              'Background: Hotel settings, localization, and display size reloaded');
        }
      } catch (e) {
        debugPrint('Background: Error reloading hotel settings: $e');
      }
    }
  } catch (e) {
    debugPrint('Background handler error: $e');
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Enable fullscreen mode (immersive mode)
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.immersiveSticky,
    overlays: [],
  );

  // Initialize Firebase
  await Firebase.initializeApp();

  // Set up background message handler
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  // Load app config
  await AppConfig.instance.load();

  // Initialize notification service
  await NotificationService().initialize();

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Glassbox Hospitality',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      debugShowCheckedModeBanner: false,
      // Single navigator key so the idle detector can navigate without a
      // page-specific BuildContext.
      navigatorKey: IdleDetector.navigatorKey,
      // Wrap the whole Navigator (every route + modal sheets) in the idle
      // detector so pointer input on any screen resets the timer.
      builder: (context, child) => IdleDetector(child: child ?? const SizedBox.shrink()),
      home: const StartupScreen(),
    );
  }
}
