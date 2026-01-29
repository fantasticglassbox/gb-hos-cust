import 'package:flutter/foundation.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/services/device_info_service.dart';

class AuthService {
  // Returns true if authenticated and assigned (Active with room), false if pending/registered
  static Future<bool> initAuth() async {
    // 1. Check if we have a valid token
    final token = await StorageService.getToken();
    if (token != null && token.isNotEmpty) {
      // 2. Verify device is actually assigned to a room and hotel
      final hotelId = await StorageService.getHotelId();
      final deviceRoomId = await StorageService.getDeviceRoomId();
      
      // If missing hotel_id or room_id, device is not properly assigned
      if (hotelId == null || hotelId == 0 || deviceRoomId == null || deviceRoomId == 0) {
        debugPrint('[AUTH] Device has token but missing hotel_id or room_id, re-checking status with server...');
        final uuid = await StorageService.getUUID();
        if (uuid != null) {
          // Re-check status with server to get assignment data
          final isAssigned = await pollStatus();
          if (!isAssigned) {
            // Device is not assigned, clear invalid auth data
            debugPrint('[AUTH] Device is not assigned to a room, clearing auth data...');
            await StorageService.clear();
            return false;
          }
          // pollStatus() updated the auth data, verify it's complete now
          final updatedHotelId = await StorageService.getHotelId();
          final updatedRoomId = await StorageService.getDeviceRoomId();
          if (updatedHotelId == null || updatedHotelId == 0 || updatedRoomId == null || updatedRoomId == 0) {
            debugPrint('[AUTH] Device still not assigned after status check, clearing auth...');
            await StorageService.clear();
            return false;
          }
        } else {
          // No UUID either, clear and start fresh
          debugPrint('[AUTH] No UUID found, clearing auth data...');
          await StorageService.clear();
          return false;
        }
      }
      
      // Device has token, hotel_id, and room_id - considered authenticated and assigned
      return true;
    }

    // 2. Get Device ID (persistent across reinstalls)
    final deviceInfoService = DeviceInfoService();
    final deviceInfo = await deviceInfoService.getDeviceInfo();
    final deviceId = deviceInfo.deviceId;

    // Store device ID for future use
    await StorageService.saveUUID(deviceId);

    // 3. Get FCM token before registering device
    String? fcmToken;
    try {
      final messaging = FirebaseMessaging.instance;
      fcmToken = await messaging.getToken();
      debugPrint('[AUTH] FCM token obtained: ${fcmToken != null ? fcmToken.substring(0, 20) + "..." : "null"}');
    } catch (e) {
      debugPrint('[AUTH] Failed to get FCM token: $e');
      // Continue registration even if FCM token fails (it can be updated later)
    }

    // 4. Auto-Register with device information and FCM token
    try {
      await ApiService.registerDevice(
        deviceId,
        name: deviceInfo.displayName,
        fcmToken: fcmToken,
        deviceType: deviceInfo.deviceType,
        manufacturer: deviceInfo.manufacturer,
        model: deviceInfo.model,
        brand: deviceInfo.brand,
      );
      debugPrint('[AUTH] Device registered successfully with FCM token');
    } catch (e) {
      // Ignore if already registered or network error (will retry on poll)
      debugPrint('[AUTH] Registration attempt failed: $e');
    }

    return false;
  }

  // Polls status. Returns true if activated and assigned (has room_id), false if still pending.
  static Future<bool> pollStatus() async {
    final uuid = await StorageService.getUUID();
    if (uuid == null) return false;

    try {
      final statusData = await ApiService.checkDeviceStatus(uuid);
      if (statusData['status'] == 'Active') {
        final token = statusData['token'];
        final hotelId = statusData['hotel_id'];
        final roomId = statusData['room_id'];
        final roomNumber = statusData['room_number'];
        final deviceName = statusData['device_name'];

        // Only return true if device has token AND is assigned to a room
        if (token != null && hotelId != null && roomId != null) {
          final hotelIdInt = hotelId is int ? hotelId : int.tryParse(hotelId.toString()) ?? 0;
          final roomIdInt = roomId is int ? roomId : int.tryParse(roomId.toString()) ?? 0;
          
          // Verify device is actually assigned (has valid hotel_id and room_id)
          if (hotelIdInt > 0 && roomIdInt > 0) {
            await StorageService.saveAuthData(
              token: token,
              hotelId: hotelIdInt,
              roomId: roomIdInt,
              roomNumber: roomNumber ?? '',
              deviceName: deviceName ?? '',
            );
            return true;
          } else {
            debugPrint('[AUTH] Device is Active but not assigned to a room (hotel_id=$hotelIdInt, room_id=$roomIdInt)');
          }
        }
      } else {
        debugPrint('[AUTH] Device status is not Active: ${statusData['status']}');
      }
    } catch (e) {
      print("Polling error: $e");
      // If device is not found on server (e.g. initial registration failed due to network),
      // try to register it again.
      if (e.toString().contains('Device not found')) {
        debugPrint("[AUTH] Device not found on server. Retrying registration...");
        try {
          // Try to get FCM token for retry registration
          String? fcmToken;
          try {
            final messaging = FirebaseMessaging.instance;
            fcmToken = await messaging.getToken();
          } catch (tokenError) {
            debugPrint('[AUTH] Failed to get FCM token for retry: $tokenError');
          }
          await ApiService.registerDevice(uuid, name: "New Tablet", fcmToken: fcmToken);
        } catch (regError) {
          debugPrint("[AUTH] Retry registration failed: $regError");
        }
      }
    }
    return false;
  }

  static Future<String?> getDeviceUUID() async {
    return await StorageService.getUUID();
  }

  static Future<void> logout() async {
    await StorageService.clear();
  }
}
