import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/utils/display_size_helper.dart';
import 'package:gb_hos_cust/services/localization_service.dart';

/// Handles FCM notifications for check-in/checkout events
class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  // Stream controllers for check-in/checkout events
  final _checkInController = StreamController<Map<String, dynamic>>.broadcast();
  final _checkOutController = StreamController<void>.broadcast();
  final _orderStatusController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _adsUpdateController = StreamController<void>.broadcast();

  Stream<Map<String, dynamic>> get onCheckIn => _checkInController.stream;
  Stream<void> get onCheckOut => _checkOutController.stream;
  Stream<Map<String, dynamic>> get onOrderStatus =>
      _orderStatusController.stream;
  Stream<void> get onAdsUpdate => _adsUpdateController.stream;

  /// Initialize FCM and set up message handlers
  Future<void> initialize() async {
    // Request permission for iOS
    await _requestPermission();

    // Initialize local notifications
    await _initLocalNotifications();

    // Get and store FCM token
    await _setupToken();

    // Handle foreground messages
    FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

    // Handle background/terminated messages that opened the app
    FirebaseMessaging.onMessageOpenedApp.listen(_handleMessage);

    // Check for initial message (app opened from terminated state via notification)
    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      _handleMessage(initialMessage);
    }
  }

  Future<void> _initLocalNotifications() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (response) {
        debugPrint('Notification tapped: ${response.payload}');
      },
    );

    // Create notification channel for Android with sound
    const androidChannel = AndroidNotificationChannel(
      'order_status_channel_v2',
      'Order Updates',
      description: 'Notifications for order status updates',
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
      enableLights: true,
      sound: RawResourceAndroidNotificationSound('notification_sound'),
    );

    final androidPlugin =
        _localNotifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(androidChannel);
    }
  }

  void _handleForegroundMessage(RemoteMessage message) {
    debugPrint('Foreground FCM message received');
    debugPrint('Foreground FCM data: ${message.data}');
    debugPrint('Foreground FCM notification: ${message.notification?.title}');

    final data = message.data;
    final type = data['type'];

    // Don't show notifications for hotel_setting_update - process silently
    // Hotel setting updates should only show notifications when app is in background
    if (type != 'hotel_setting_update') {
      // Show local notification with sound for other message types
      _showLocalNotification(message);
    }

    // Handle the message data (this triggers check-in/check-out logic and hotel setting updates)
    _handleMessage(message);
  }

  Future<void> _showLocalNotification(RemoteMessage message) async {
    final notification = message.notification;
    final data = message.data;
    final type = data['type'];

    // Determine title and body
    String title = notification?.title ?? 'Notification';
    String body = notification?.body ?? '';

    if (type == 'check_in') {
      final guestName = data['guest_name']?.toString() ?? '';
      title = 'Welcome!';
      body = guestName.isNotEmpty
          ? 'Welcome $guestName! You have been checked in.'
          : 'You have been checked in. Enjoy your stay!';
    } else if (type == 'check_out') {
      title = 'Checked Out';
      body = 'Thank you for staying with us. See you again!';
    } else if (type == 'order_accepted') {
      title = 'Order Accepted';
      body = 'Your order has been accepted and is being prepared.';
    } else if (type == 'order_cancelled') {
      title = 'Order Cancelled';
      body = 'Your order has been cancelled.';
    } else if (notification == null) {
      return; // No notification content
    }

    const androidDetails = AndroidNotificationDetails(
      'order_status_channel_v2',
      'Order Updates',
      channelDescription: 'Notifications for order status updates',
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
      enableLights: true,
      sound: RawResourceAndroidNotificationSound('notification_sound'),
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      sound: 'notification_sound.mp3',
    );

    const details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    await _localNotifications.show(
      message.hashCode,
      title,
      body,
      details,
    );
  }

  Future<void> _requestPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
      sound: true,
    );

    debugPrint('FCM permission status: ${settings.authorizationStatus}');
  }

  Future<void> _setupToken() async {
    try {
      final token = await _messaging.getToken();
      if (token != null) {
        debugPrint('FCM Token: ${token.substring(0, 20)}...');
        // Register/update token with backend
        await _updateTokenOnServer(token);
      }

      // Listen for token refresh
      _messaging.onTokenRefresh.listen(_updateTokenOnServer);
    } catch (e) {
      debugPrint('Error getting FCM token: $e');
    }
  }

  Future<void> _updateTokenOnServer(String token) async {
    try {
      final uuid = await StorageService.getUUID();
      if (uuid != null) {
        await ApiService.registerDevice(uuid, fcmToken: token);
        debugPrint('FCM token updated on server');
      }
    } catch (e) {
      debugPrint('Error updating FCM token on server: $e');
    }
  }

  void _handleMessage(RemoteMessage message) {
    debugPrint('Received FCM message: ${message.data}');

    final data = message.data;
    final type = data['type'];

    switch (type) {
      case 'check_in':
        _handleCheckIn(data);
        break;
      case 'check_out':
        _handleCheckOut(data);
        break;
      case 'order_accepted':
      case 'order_cancelled':
        _handleOrderStatus(data);
        break;
      case 'hotel_setting_update':
        _handleHotelSettingUpdate(data);
        break;
      case 'ads_update':
        _handleAdsUpdate(data);
        break;
      default:
        debugPrint('Unknown message type: $type');
    }
  }

  Future<void> _handleCheckIn(Map<String, dynamic> data) async {
    try {
      debugPrint('_handleCheckIn called with data: $data');

      final checkInId = int.tryParse(data['check_in_id']?.toString() ?? '');
      final roomId = int.tryParse(data['room_id']?.toString() ?? '');
      final guestName = data['guest_name']?.toString() ?? '';
      final checkedInAt = data['checked_in_at']?.toString() ?? '';

      debugPrint('Parsed: checkInId=$checkInId, roomId=$roomId');

      if (checkInId != null && roomId != null) {
        // Store check-in data locally
        await StorageService.saveCheckInData(
          checkInId: checkInId,
          roomId: roomId,
          guestName: guestName,
          checkedInAt: checkedInAt,
        );

        debugPrint('Check-in data saved: checkInId=$checkInId, roomId=$roomId');
      }

      // Always notify listeners so UI can update (even if data was incomplete)
      // UI will re-check storage for actual status
      _checkInController.add(data);
      debugPrint('Check-in event broadcasted to listeners');
    } catch (e) {
      debugPrint('Error handling check-in: $e');
      // Still try to notify listeners on error
      _checkInController.add(data);
    }
  }

  Future<void> _handleCheckOut(Map<String, dynamic> data) async {
    try {
      debugPrint('_handleCheckOut called with data: $data');

      // Clear check-in data on checkout
      await StorageService.clearCheckInData();
      debugPrint('Check-out: local data cleared');

      // Verify data was cleared
      final hasCheckIn = await StorageService.hasActiveCheckIn();
      debugPrint('Check-out: hasActiveCheckIn after clear = $hasCheckIn');

      // Notify listeners
      _checkOutController.add(null);
      debugPrint('Check-out event broadcasted to listeners');
    } catch (e) {
      debugPrint('Error handling check-out: $e');
      // Still notify listeners on error
      _checkOutController.add(null);
    }
  }

  void _handleOrderStatus(Map<String, dynamic> data) {
    debugPrint('Order status update: $data');
    // Notify listeners for in-app notification
    _orderStatusController.add(data);
  }

  Future<void> _handleHotelSettingUpdate(Map<String, dynamic> data) async {
    debugPrint('Hotel setting update: $data');
    try {
      // Reload hotel settings
      final hotelSetting = await ApiService.getHotelSetting();
      if (hotelSetting != null) {
        await StorageService.cacheHotelSetting(hotelSetting.toJson());
        // Reload localization
        await LocalizationService().loadLocalization();
        // Force reload display size (clears cache and reloads)
        await DisplaySizeHelper().forceReload();
        debugPrint('Hotel settings, localization, and display size reloaded');
      }
    } catch (e) {
      debugPrint('Error reloading hotel settings: $e');
    }
  }

  void _handleAdsUpdate(Map<String, dynamic> data) {
    debugPrint('Ads update notification received: $data');
    // Clear ads cache so fresh ads are fetched
    StorageService.clearAdsCache();
    // Notify listeners to refresh ads
    _adsUpdateController.add(null);
  }

  /// Fetch and store active check-in from server (called on app startup)
  Future<bool> syncCheckInStatus() async {
    try {
      debugPrint('[SYNC] Starting check-in sync...');
      final response = await ApiService.getActiveCheckIn();

      if (response == null) {
        debugPrint('[SYNC] Response is null - no hotel/room configured');
        return false;
      }

      debugPrint('[SYNC] Full response: $response');
      debugPrint('[SYNC] Response keys: ${response.keys.toList()}');

      final hasActiveCheckIn = response['has_active_checkin'] == true;
      debugPrint('[SYNC] Has active check-in: $hasActiveCheckIn');

      if (hasActiveCheckIn) {
        final checkin = response['checkin'];
        debugPrint('[SYNC] Checkin data: $checkin');

        if (checkin != null) {
          debugPrint('[SYNC] Checkin keys: ${(checkin as Map).keys.toList()}');

          // Try multiple possible ID field names (Go backend may use different casing)
          final checkInId = checkin['ID'] ??
              checkin['id'] ??
              checkin['Id'] ??
              checkin['check_in_id'];
          final room = response['room'];
          final roomId = room?['ID'] ??
              room?['id'] ??
              room?['Id'] ??
              checkin['room_id'] ??
              checkin['RoomID'] ??
              checkin['RoomId'];

          debugPrint(
              '[SYNC] Extracted checkInId: $checkInId (type: ${checkInId?.runtimeType})');
          debugPrint(
              '[SYNC] Extracted roomId: $roomId (type: ${roomId?.runtimeType})');

          if (checkInId == null) {
            debugPrint(
                '[SYNC] ERROR: checkInId is null! Full checkin: $checkin');
            return false;
          }

          final parsedCheckInId =
              checkInId is int ? checkInId : int.parse(checkInId.toString());
          final parsedRoomId = roomId != null
              ? (roomId is int ? roomId : int.parse(roomId.toString()))
              : 0;

          debugPrint(
              '[SYNC] Saving: checkInId=$parsedCheckInId, roomId=$parsedRoomId');

          await StorageService.saveCheckInData(
            checkInId: parsedCheckInId,
            roomId: parsedRoomId,
            guestName: checkin['guest_name'] ?? checkin['GuestName'] ?? '',
            checkedInAt:
                checkin['checked_in_at'] ?? checkin['CheckedInAt'] ?? '',
          );

          // Verify it was saved
          final savedId = await StorageService.getCheckInId();
          debugPrint('[SYNC] Verified saved check-in ID: $savedId');

          if (savedId == null) {
            debugPrint('[SYNC] ERROR: Failed to save check-in ID!');
            return false;
          }

          return true;
        } else {
          debugPrint(
              '[SYNC] Checkin object is null despite has_active_checkin=true');
        }
      } else {
        // No active check-in, clear any stale data
        await StorageService.clearCheckInData();
        debugPrint('[SYNC] No active check-in, cleared local data');
      }
    } catch (e, stack) {
      debugPrint('[SYNC] Error syncing check-in status: $e');
      debugPrint('[SYNC] Stack trace: $stack');
    }
    return false;
  }

  void dispose() {
    _checkInController.close();
    _checkOutController.close();
    _orderStatusController.close();
    _adsUpdateController.close();
  }
}
