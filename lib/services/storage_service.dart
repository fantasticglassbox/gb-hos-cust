import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

class StorageService {
  static const String keyToken = 'auth_token';
  static const String keyHotelId = 'hotel_id';
  static const String keyRoomNumber = 'room_number';
  static const String keyDeviceRoomId =
      'device_room_id'; // Device's assigned room ID
  static const String keyDeviceName = 'device_name';
  static const String keyUUID = 'device_uuid';

  // Check-in data (cleared on checkout)
  static const String keyCheckInId = 'check_in_id';
  static const String keyCheckInGuestName = 'check_in_guest_name';
  static const String keyCheckInAt = 'check_in_at';
  static const String keyRoomId =
      'room_id'; // Check-in room ID (same as device room when checked in)

  // Ads caching
  static const String keyAdsData = 'ads_data';
  static const String keyAdsTimestamp = 'ads_timestamp';
  static const Duration adsCacheDuration =
      Duration(minutes: 30); // Cache ads for 30 minutes

  // Hotel Settings caching
  static const String keyHotelSettingData = 'hotel_setting_data';

  // Language preference
  static const String keyLanguagePreference = 'language_preference';

  // "How to order" walkthrough — stores the check-in id it was last shown for
  // so every new guest in the room gets it once, without nagging the same
  // guest on every menu visit.
  static const String keyOrderGuideSeenFor = 'order_guide_seen_for';

  static Future<void> saveAuthData({
    required String token,
    required int hotelId,
    required int roomId,
    required String roomNumber,
    required String deviceName,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyToken, token);
    await prefs.setInt(keyHotelId, hotelId);
    await prefs.setInt(keyDeviceRoomId, roomId);
    await prefs.setString(keyRoomNumber, roomNumber);
    await prefs.setString(keyDeviceName, deviceName);
  }

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyToken);
  }

  static Future<int?> getHotelId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(keyHotelId);
  }

  static Future<String?> getRoomNumber() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyRoomNumber);
  }

  /// Get the device's assigned room ID (set during device activation)
  static Future<int?> getDeviceRoomId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(keyDeviceRoomId);
  }

  static Future<String?> getUUID() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyUUID);
  }

  static Future<void> saveUUID(String uuid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyUUID, uuid);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    // Do NOT clear UUID on logout, it should persist for the device
    final uuid = prefs.getString(keyUUID);
    await prefs.clear();
    if (uuid != null) {
      await prefs.setString(keyUUID, uuid);
    }
  }

  // --- Check-in data management ---

  /// Save check-in data when guest checks in
  static Future<void> saveCheckInData({
    required int checkInId,
    required int roomId,
    required String guestName,
    required String checkedInAt,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(keyCheckInId, checkInId);
    await prefs.setInt(keyRoomId, roomId);
    await prefs.setString(keyCheckInGuestName, guestName);
    await prefs.setString(keyCheckInAt, checkedInAt);
  }

  /// Get current check-in ID
  static Future<int?> getCheckInId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(keyCheckInId);
  }

  /// Get current room ID
  static Future<int?> getRoomId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(keyRoomId);
  }

  /// Get guest name for current check-in
  static Future<String?> getCheckInGuestName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyCheckInGuestName);
  }

  /// Check if there's an active check-in stored
  static Future<bool> hasActiveCheckIn() async {
    final checkInId = await getCheckInId();
    return checkInId != null && checkInId > 0;
  }

  /// Clear check-in data (called on checkout)
  static Future<void> clearCheckInData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyCheckInId);
    await prefs.remove(keyRoomId);
    await prefs.remove(keyCheckInGuestName);
    await prefs.remove(keyCheckInAt);
    // Also clear any cached orders/messages data
    await clearAdsCache();
  }

  // Ads caching methods
  static Future<void> cacheAdsData(List<Map<String, dynamic>> adsData) async {
    final prefs = await SharedPreferences.getInstance();
    final timestamp = DateTime.now().millisecondsSinceEpoch;

    await prefs.setString(keyAdsData, jsonEncode(adsData));
    await prefs.setInt(keyAdsTimestamp, timestamp);
  }

  static Future<List<Map<String, dynamic>>?> getCachedAdsData() async {
    final prefs = await SharedPreferences.getInstance();

    final cachedData = prefs.getString(keyAdsData);
    final timestamp = prefs.getInt(keyAdsTimestamp);

    if (cachedData == null || timestamp == null) {
      return null;
    }

    // Check if cache is expired
    final cacheTime = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final now = DateTime.now();

    if (now.difference(cacheTime) > adsCacheDuration) {
      // Cache expired, clear it
      await clearAdsCache();
      return null;
    }

    try {
      final List<dynamic> decoded = jsonDecode(cachedData);
      return decoded.cast<Map<String, dynamic>>();
    } catch (e) {
      // Invalid cache data, clear it
      await clearAdsCache();
      return null;
    }
  }

  static Future<void> clearAdsCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyAdsData);
    await prefs.remove(keyAdsTimestamp);
  }

  static Future<bool> isAdsCacheValid() async {
    final cachedData = await getCachedAdsData();
    return cachedData != null;
  }

  // Hotel Settings caching methods
  static Future<void> cacheHotelSetting(
      Map<String, dynamic> settingData) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyHotelSettingData, jsonEncode(settingData));
  }

  static Future<Map<String, dynamic>?> getCachedHotelSetting() async {
    final prefs = await SharedPreferences.getInstance();
    final cachedData = prefs.getString(keyHotelSettingData);

    if (cachedData == null) {
      return null;
    }

    try {
      return jsonDecode(cachedData) as Map<String, dynamic>;
    } catch (e) {
      await clearHotelSettingCache();
      return null;
    }
  }

  static Future<void> clearHotelSettingCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyHotelSettingData);
  }

  static Future<String?> getAppBackgroundImage() async {
    final setting = await getCachedHotelSetting();
    if (setting != null) {
      return setting['app_background_image'] as String?;
    }
    return null;
  }

  static Future<String> getDefaultLayout() async {
    final setting = await getCachedHotelSetting();
    if (setting != null && setting['default_layout'] != null) {
      return setting['default_layout'] as String;
    }
    return 'list'; // Default to list
  }

  static Future<int> getNoItemSection() async {
    final setting = await getCachedHotelSetting();
    if (setting != null && setting['no_item_section'] != null) {
      return setting['no_item_section'] as int;
    }
    return 2; // Default to 2 items per section
  }

  static Future<String> getDisplaySize() async {
    final setting = await getCachedHotelSetting();
    if (setting != null && setting['display_size'] != null) {
      return setting['display_size'] as String;
    }
    return 'normal'; // Default to normal
  }

  // Language preference methods
  static Future<void> saveLanguagePreference(String languageCode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyLanguagePreference, languageCode.toUpperCase());
  }

  static Future<String?> getLanguagePreference() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyLanguagePreference);
  }

  // "How to order" walkthrough methods
  //
  // The tablet lives in the room, not in a guest's pocket, so a plain
  // "seen once, ever" flag would hide the walkthrough from every guest after
  // the first. Tying it to the check-in id resets it at each new stay.
  static String _orderGuideStayKey(int? checkInId) =>
      checkInId?.toString() ?? 'no_checkin';

  /// Whether the current guest has already been shown the ordering guide.
  static Future<bool> hasSeenOrderGuide() async {
    final prefs = await SharedPreferences.getInstance();
    final seenFor = prefs.getString(keyOrderGuideSeenFor);
    if (seenFor == null) return false;
    return seenFor == _orderGuideStayKey(prefs.getInt(keyCheckInId));
  }

  /// Remember that the current guest has seen the ordering guide.
  static Future<void> markOrderGuideSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      keyOrderGuideSeenFor,
      _orderGuideStayKey(prefs.getInt(keyCheckInId)),
    );
  }

  // Cart storage methods
  static String _getCartKey(int serviceId) => 'cart_service_$serviceId';

  /// Save cart for a specific service
  /// Cart data format: List of maps with itemId, quantity, and selectedModifiers
  static Future<void> saveCart(
      int serviceId, Map<String, dynamic> cartData) async {
    final prefs = await SharedPreferences.getInstance();
    final cartKey = _getCartKey(serviceId);
    await prefs.setString(cartKey, jsonEncode(cartData));
  }

  /// Load cart for a specific service
  /// Returns a map where keys are item IDs (as strings) and values are cart item data
  static Future<Map<String, dynamic>?> loadCart(int serviceId) async {
    final prefs = await SharedPreferences.getInstance();
    final cartKey = _getCartKey(serviceId);
    final cartData = prefs.getString(cartKey);

    if (cartData == null) {
      return null;
    }

    try {
      final decoded = jsonDecode(cartData);
      return decoded as Map<String, dynamic>;
    } catch (e) {
      // Invalid cart data, clear it
      await clearCart(serviceId);
      return null;
    }
  }

  /// Clear cart for a specific service
  static Future<void> clearCart(int serviceId) async {
    final prefs = await SharedPreferences.getInstance();
    final cartKey = _getCartKey(serviceId);
    await prefs.remove(cartKey);
  }
}
