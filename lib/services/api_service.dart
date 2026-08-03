import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:gb_hos_cust/models/ad.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/config/app_config.dart';

class Service {
  final int id;
  final String name;
  final String type;
  final int sortOrder;
  final int allowOrder;
  final double price;
  final String description;
  final String imageUrl;
  final List<MenuCategory> categories;

  Service({
    required this.id,
    required this.name,
    required this.type,
    required this.sortOrder,
    required this.allowOrder,
    required this.price,
    required this.description,
    required this.imageUrl,
    required this.categories,
  });

  factory Service.fromJson(Map<String, dynamic> json) {
    var list = json['categories'] as List? ?? [];
    List<MenuCategory> categoriesList =
        list.map((i) => MenuCategory.fromJson(i)).toList();

    return Service(
      id: json['ID'],
      name: json['name'],
      type: json['type'],
      sortOrder: json['sort_order'] is num
          ? (json['sort_order'] as num).toInt()
          : int.tryParse(json['sort_order']?.toString() ?? '') ?? 0,
      allowOrder: json['allow_order'] is num
          ? (json['allow_order'] as num).toInt()
          : int.tryParse(json['allow_order']?.toString() ?? '') ?? 1,
      price: json['price'].toDouble(),
      description: json['description'],
      imageUrl: json['image_url'],
      categories: categoriesList,
    );
  }
}

class Hotel {
  final int id;
  final String name;
  final String? imageUrl;

  Hotel({
    required this.id,
    required this.name,
    this.imageUrl,
  });

  factory Hotel.fromJson(Map<String, dynamic> json) {
    return Hotel(
      id: json['ID'] ?? json['id'] ?? 0,
      name: json['name'] ?? 'Hotel',
      imageUrl: json['image_url'],
    );
  }
}

class MenuCategory {
  final int id;
  final String name;
  final List<MenuItem> items;

  MenuCategory({required this.id, required this.name, required this.items});

  factory MenuCategory.fromJson(Map<String, dynamic> json) {
    var list = json['items'] as List? ?? [];
    List<MenuItem> itemsList = list.map((i) => MenuItem.fromJson(i)).toList();

    return MenuCategory(
      id: json['ID'],
      name: json['name'],
      items: itemsList,
    );
  }
}

class MenuItem {
  final int id;
  final String name;
  final String description;
  final double price;
  final String imageUrl;
  // Surfaces the item in the customer "Featured" carousel at the top of the
  // service menu. Toggled by hotel admins.
  final bool isFeatured;
  final List<MenuModifier> modifiers;

  MenuItem({
    required this.id,
    required this.name,
    required this.description,
    required this.price,
    required this.imageUrl,
    required this.modifiers,
    this.isFeatured = false,
  });

  factory MenuItem.fromJson(Map<String, dynamic> json) {
    var list = json['modifiers'] as List? ?? [];
    List<MenuModifier> modifiersList =
        list.map((i) => MenuModifier.fromJson(i)).toList();

    return MenuItem(
      id: json['ID'],
      name: json['name'],
      description: json['description'],
      price: json['price'].toDouble(),
      imageUrl: json['image_url'] ?? '',
      isFeatured: json['is_featured'] == true,
      modifiers: modifiersList,
    );
  }
}

class MenuModifier {
  final int id;
  final String name;
  final bool multiSelect;
  final List<ModifierOption> options;

  MenuModifier({
    required this.id,
    required this.name,
    required this.multiSelect,
    required this.options,
  });

  factory MenuModifier.fromJson(Map<String, dynamic> json) {
    var list = json['options'] as List? ?? [];
    List<ModifierOption> optionsList =
        list.map((i) => ModifierOption.fromJson(i)).toList();

    return MenuModifier(
      id: json['ID'],
      name: json['name'],
      multiSelect: json['multi_select'],
      options: optionsList,
    );
  }
}

class ModifierOption {
  final int id;
  final String name;
  final double priceDelta;

  ModifierOption(
      {required this.id, required this.name, required this.priceDelta});

  factory ModifierOption.fromJson(Map<String, dynamic> json) {
    return ModifierOption(
      id: json['ID'],
      name: json['name'],
      priceDelta: json['price_delta'].toDouble(),
    );
  }
}

class Order {
  final int id;
  final int hotelId;
  final int userId;
  final int roomId;
  final double totalAmount;
  final String status;
  final DateTime createdAt;
  final List<OrderItem> items;
  // Order-wide note from the guest (e.g. "leave at the door, knock twice").
  // Empty string when none.
  final String notes;

  Order({
    required this.id,
    required this.hotelId,
    required this.userId,
    required this.roomId,
    required this.totalAmount,
    required this.status,
    required this.createdAt,
    required this.items,
    this.notes = '',
  });

  factory Order.fromJson(Map<String, dynamic> json) {
    final List<dynamic> itemsList = json['items'] as List? ?? [];
    List<OrderItem> orderItems =
        itemsList.map((i) => OrderItem.fromJson(i)).toList();

    // Handle total_amount - check for null or calculate from items if missing
    double totalAmount = 0.0;
    if (json['total_amount'] != null) {
      totalAmount = (json['total_amount'] is num)
          ? json['total_amount'].toDouble()
          : double.tryParse(json['total_amount'].toString()) ?? 0.0;
    } else {
      // Calculate total from items if total_amount is missing
      for (final item in orderItems) {
        totalAmount += item.price * item.quantity;
      }
    }

    // Handle CreatedAt - try different field name formats
    // Backend sends time with timezone (e.g., "2025-12-30T02:53:10.611+07:00")
    // DateTime.parse() will handle the timezone and convert to local time automatically
    DateTime createdAt;
    String? dateString;

    if (json['CreatedAt'] != null) {
      dateString = json['CreatedAt'].toString();
    } else if (json['created_at'] != null) {
      dateString = json['created_at'].toString();
    }

    if (dateString != null && dateString.isNotEmpty) {
      try {
        // Parse the date string - DateTime.parse handles ISO 8601 with timezone
        // Format: "2025-12-30T02:53:10.611+07:00" or "2025-12-30 02:53:10.611+07:00"
        // If it has a space instead of T, replace it
        String normalizedDate = dateString;
        if (normalizedDate.contains(' ') && !normalizedDate.contains('T')) {
          normalizedDate = normalizedDate.replaceFirst(' ', 'T');
        }

        // Parse the date - this will automatically handle timezone conversion
        final parsed = DateTime.parse(normalizedDate);

        // If the parsed date is already in local timezone, use it as-is
        // Otherwise, convert to local time
        if (parsed.isUtc) {
          createdAt = parsed.toLocal();
        } else {
          // Already in local time or has timezone offset, use as-is
          createdAt = parsed;
        }
      } catch (e) {
        // If parsing fails, try fallback approaches
        try {
          // Try parsing as-is without normalization
          final parsed = DateTime.parse(dateString);
          createdAt = parsed.isUtc ? parsed.toLocal() : parsed;
        } catch (e2) {
          // Last resort: use current time
          createdAt = DateTime.now();
        }
      }
    } else {
      // Fallback to current time if date is missing
      createdAt = DateTime.now();
    }

    return Order(
      id: json['ID'] ?? 0,
      hotelId: json['hotel_id'] ?? 0,
      userId: json['user_id'] ?? 0,
      roomId: json['room_id'] ?? 0,
      totalAmount: totalAmount,
      status: json['status'] ?? 'pending',
      createdAt: createdAt,
      items: orderItems,
      notes: (json['notes'] ?? '').toString(),
    );
  }
}

class OrderItem {
  final int id;
  final int orderId;
  final int serviceId;
  final int menuItemId;
  final int quantity;
  final double price;
  final String notes;
  final String modifierOptionIds;

  OrderItem({
    required this.id,
    required this.orderId,
    required this.serviceId,
    required this.menuItemId,
    required this.quantity,
    required this.price,
    required this.notes,
    required this.modifierOptionIds,
  });

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    return OrderItem(
      id: json['ID'],
      orderId: json['order_id'],
      serviceId: json['service_id'],
      menuItemId: json['menu_item_id'],
      quantity: json['quantity'],
      price: json['price'].toDouble(),
      notes: json['notes'] ?? '',
      modifierOptionIds: json['modifier_option_ids'] ?? '',
    );
  }
}

class ApiService {
  // API URL loaded from config.json
  static String get baseUrl => AppConfig.instance.apiUrl;

  // --- Chat API ---

  static Future<Map<String, dynamic>> createChat(int roomId) async {
    final response = await http.post(
      Uri.parse('$baseUrl/chats'),
      headers: await _getHeaders(),
      body: jsonEncode({'room_id': roomId}),
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to create chat: ${response.statusCode}');
    }
  }

  static Future<Map<String, dynamic>> getChat(int chatId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/chats/$chatId'),
      headers: await _getHeaders(),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to get chat: ${response.statusCode}');
    }
  }

  static Future<List<Map<String, dynamic>>> getChats({int? roomId}) async {
    final uri = Uri.parse('$baseUrl/chats').replace(
        queryParameters: roomId != null ? {'room_id': '$roomId'} : null);
    final response = await http.get(uri, headers: await _getHeaders());

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = jsonDecode(response.body);
      return jsonList.cast<Map<String, dynamic>>();
    } else {
      throw Exception('Failed to load chats: ${response.statusCode}');
    }
  }

  static Future<Map<String, String>> _getHeaders() async {
    final token = await StorageService.getToken();
    final headers = {'Content-Type': 'application/json'};
    if (token != null) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  static Future<List<Ad>> getAds() async {
    // Try to get cached ads first
    final cachedAdsData = await StorageService.getCachedAdsData();
    if (cachedAdsData != null) {
      try {
        return cachedAdsData.map((item) => Ad.fromJson(item)).toList();
      } catch (e) {
        // If cached data is corrupted, continue to fetch fresh data
        await StorageService.clearAdsCache();
      }
    }

    // Fetch fresh ads from API
    final hotelId = await StorageService.getHotelId();
    if (hotelId == null) {
      return [];
    }

    final uri = Uri.parse('$baseUrl/ads').replace(queryParameters: {
      'hotel_id': hotelId.toString(),
    });

    try {
      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode == 200) {
        List<dynamic> body = jsonDecode(response.body);
        final ads = body.map((dynamic item) => Ad.fromJson(item)).toList();

        // Cache the ads data
        final adsData = body.cast<Map<String, dynamic>>();
        await StorageService.cacheAdsData(adsData);

        return ads;
      } else {
        // If API fails and we have cached data, return empty list (don't use stale data on API failure)
        return [];
      }
    } catch (e) {
      // If network fails and we have cached data, return cached data as fallback
      if (cachedAdsData != null) {
        try {
          return cachedAdsData.map((item) => Ad.fromJson(item)).toList();
        } catch (e) {
          return [];
        }
      }
      return [];
    }
  }

  static Future<List<Service>> getServices() async {
    final hotelId = await StorageService.getHotelId();
    final uri = Uri.parse('$baseUrl/services')
        .replace(queryParameters: {'hotel_id': hotelId?.toString() ?? '1'});

    final response = await http.get(uri, headers: await _getHeaders());

    if (response.statusCode == 200) {
      List<dynamic> body = jsonDecode(response.body);
      final services =
          body.map((dynamic item) => Service.fromJson(item)).toList();
      // Enforce deterministic order in app: position first, then ID.
      services.sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        if (byOrder != 0) return byOrder;
        return a.id.compareTo(b.id);
      });
      return services;
    } else {
      throw Exception('Failed to load services');
    }
  }

  static Future<Hotel?> getHotelDetails() async {
    final hotelId = await StorageService.getHotelId();
    if (hotelId == null) return null;

    final response = await http.get(
      Uri.parse('$baseUrl/hotels'),
      headers: await _getHeaders(),
    );

    if (response.statusCode == 200) {
      final List<dynamic> body = jsonDecode(response.body);
      for (final item in body) {
        final hotel = Hotel.fromJson(item as Map<String, dynamic>);
        if (hotel.id == hotelId) return hotel;
      }
      return null;
    } else {
      return null;
    }
  }

  static Future<Service> getService(int id) async {
    final response = await http.get(Uri.parse('$baseUrl/services/$id'),
        headers: await _getHeaders());

    if (response.statusCode == 200) {
      return Service.fromJson(jsonDecode(response.body));
    } else {
      throw Exception('Failed to load service');
    }
  }

  static Future<void> createOrder(
      int serviceId, int menuItemId, int quantity, double price,
      {List<int>? modifierOptionIds, String? notes}) async {
    await createOrderBatch(
      totalAmount: price * quantity,
      items: [
        {
          'service_id': serviceId,
          'menu_item_id': menuItemId,
          'quantity': quantity,
          'price': price,
          'notes': notes ?? 'Mobile App Order',
          'modifier_option_ids': modifierOptionIds ?? []
        }
      ],
    );
  }

  static Future<void> createOrderBatch({
    required double totalAmount,
    required List<Map<String, dynamic>> items,
    String orderNotes = '',
  }) async {
    final hotelId = await StorageService.getHotelId();
    final roomNumber = await StorageService.getRoomNumber();
    var checkInId = await StorageService.getCheckInId();

    // If check-in ID is missing, try to fetch it now
    if (checkInId == null) {
      debugPrint('[ORDER] Check-in ID missing, attempting sync...');
      final response = await getActiveCheckIn();
      if (response != null && response['has_active_checkin'] == true) {
        final checkin = response['checkin'];
        if (checkin != null) {
          final fetchedId = checkin['ID'] ?? checkin['id'] ?? checkin['Id'];
          final room = response['room'];
          final roomId = room?['ID'] ?? room?['id'] ?? checkin['room_id'] ?? 0;

          if (fetchedId != null) {
            final parsedCheckInId =
                fetchedId is int ? fetchedId : int.parse(fetchedId.toString());
            final parsedRoomId =
                roomId is int ? roomId : int.parse(roomId.toString());

            await StorageService.saveCheckInData(
              checkInId: parsedCheckInId,
              roomId: parsedRoomId,
              guestName: checkin['guest_name'] ?? '',
              checkedInAt: checkin['checked_in_at'] ?? '',
            );
            checkInId = parsedCheckInId;
            debugPrint('[ORDER] Synced check-in ID: $checkInId');
          }
        }
      }
    }

    // Build debug info for error logging
    final debugInfo = StringBuffer();
    debugInfo.writeln('=== ORDER DEBUG INFO ===');
    debugInfo.writeln('Timestamp: ${DateTime.now().toIso8601String()}');
    debugInfo.writeln('Base URL: $baseUrl');
    debugInfo.writeln('Hotel ID: $hotelId');
    debugInfo.writeln('Room Number: $roomNumber');
    debugInfo.writeln('Check-in ID: $checkInId');
    debugInfo.writeln('Total Amount: $totalAmount');
    debugInfo.writeln('Items Count: ${items.length}');
    debugInfo.writeln('Items: ${jsonEncode(items)}');

    if (hotelId == null) {
      debugInfo.writeln('ERROR: Hotel ID is null');
      throw Exception(
          'Hotel ID not found. Please restart the app.\n\n$debugInfo');
    }
    if (roomNumber == null || roomNumber.trim().isEmpty) {
      debugInfo.writeln('ERROR: Room number is null or empty');
      throw Exception(
          'Room number not found. Please restart the app or contact reception.\n\n$debugInfo');
    }
    if (checkInId == null) {
      debugInfo.writeln('ERROR: Check-in ID is null');
      throw Exception(
          'No active check-in. Please wait for reception to check you in.\n\n$debugInfo');
    }

    try {
      final requestBody = {
        'hotel_id': hotelId,
        'room_number': roomNumber,
        'check_in_id': checkInId,
        'total_amount': totalAmount,
        'status': 'pending',
        if (orderNotes.trim().isNotEmpty) 'notes': orderNotes.trim(),
        'items': items,
      };
      debugInfo.writeln('Request Body: ${jsonEncode(requestBody)}');

      final headers = await _getHeaders();
      debugInfo.writeln('Headers: ${headers.keys.join(', ')}');

      final response = await http
          .post(
        Uri.parse('$baseUrl/orders'),
        headers: headers,
        body: jsonEncode(requestBody),
      )
          .timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          debugInfo.writeln('ERROR: Request timed out after 10 seconds');
          throw Exception(
              'Request timeout. Please check your connection.\n\n$debugInfo');
        },
      );

      debugInfo.writeln('Response Status: ${response.statusCode}');
      debugInfo.writeln('Response Body: ${response.body}');

      if (response.statusCode == 201) {
        return; // Success
      } else {
        String errorMsg = 'Failed to create order';
        try {
          final errorBody = jsonDecode(response.body);
          if (errorBody['error'] != null) {
            errorMsg = errorBody['error'].toString();
          }
        } catch (_) {
          errorMsg = 'Server returned ${response.statusCode}';
        }
        debugInfo.writeln('ERROR: $errorMsg');
        throw Exception('$errorMsg (${response.statusCode})\n\n$debugInfo');
      }
    } on SocketException catch (e) {
      debugInfo.writeln('SocketException: ${e.message}');
      throw Exception('No internet connection: ${e.message}\n\n$debugInfo');
    } on TimeoutException catch (e) {
      debugInfo.writeln('TimeoutException: ${e.message}');
      throw Exception('Request timeout: ${e.message}\n\n$debugInfo');
    } on FormatException catch (e) {
      debugInfo.writeln('FormatException: ${e.message}');
      throw Exception('Invalid server response: ${e.message}\n\n$debugInfo');
    } catch (e) {
      if (e.toString().contains('Failed host lookup') ||
          e.toString().contains('SocketException')) {
        debugInfo.writeln('Network error: $e');
        throw Exception(
            'No internet connection. Please check your network.\n\n$debugInfo');
      }
      rethrow;
    }
  }

  static Future<List<Order>> getOrders() async {
    final checkInId = await StorageService.getCheckInId();
    final roomNumber = await StorageService.getRoomNumber();
    final hotelId = await StorageService.getHotelId();

    final params = <String, String>{
      // Prefer check_in_id if available (new flow)
      if (checkInId != null) 'check_in_id': checkInId.toString(),
      // Fallback to room_number for legacy support
      if (checkInId == null &&
          roomNumber != null &&
          roomNumber.trim().isNotEmpty)
        'room_number': roomNumber,
      if (checkInId == null) 'active_stay_only': 'true',
      if (hotelId != null && checkInId == null) 'hotel_id': hotelId.toString(),
    };

    final uri = Uri.parse('$baseUrl/orders/guest').replace(
      queryParameters: params.isNotEmpty ? params : null,
    );

    final response = await http.get(
      uri,
      headers: await _getHeaders(),
    );

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = jsonDecode(response.body);
      return jsonList.map((json) => Order.fromJson(json)).toList();
    } else {
      throw Exception('Failed to load orders');
    }
  }

  /// Fetch active check-in for this device's room
  static Future<Map<String, dynamic>?> getActiveCheckIn() async {
    final hotelId = await StorageService.getHotelId();
    final deviceRoomId = await StorageService.getDeviceRoomId();
    final roomNumber = await StorageService.getRoomNumber();

    debugPrint(
        '[API] getActiveCheckIn - hotelId: $hotelId, deviceRoomId: $deviceRoomId, roomNumber: $roomNumber');

    if (hotelId == null) {
      debugPrint('[API] getActiveCheckIn - Missing hotelId, returning null');
      return null;
    }

    // Need at least room_id or room_number
    if (deviceRoomId == null &&
        (roomNumber == null || roomNumber.trim().isEmpty)) {
      debugPrint(
          '[API] getActiveCheckIn - Missing both deviceRoomId and roomNumber, returning null');
      return null;
    }

    try {
      // Build query parameters - prefer room_id over room_number
      final queryParams = <String, String>{
        'hotel_id': hotelId.toString(),
      };

      if (deviceRoomId != null) {
        // Use room_id (preferred by backend)
        queryParams['room_id'] = deviceRoomId.toString();
      } else if (roomNumber != null && roomNumber.trim().isNotEmpty) {
        // Fallback to room_number
        queryParams['room_number'] = roomNumber;
      }

      final uri = Uri.parse('$baseUrl/checkins/active')
          .replace(queryParameters: queryParams);

      debugPrint('[API] getActiveCheckIn - Calling: $uri');

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      debugPrint('[API] getActiveCheckIn - Status: ${response.statusCode}');
      debugPrint('[API] getActiveCheckIn - Body: ${response.body}');

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[API] Error fetching active check-in: $e');
    }
    return null;
  }

  // --- Device Auth (Auto Registration) ---

  static Future<void> registerDevice(String uuid,
      {String? name,
      String? fcmToken,
      String? deviceType,
      String? manufacturer,
      String? model,
      String? brand}) async {
    try {
      final response = await http
          .post(
        Uri.parse('$baseUrl/public/devices/register'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'uuid': uuid,
          'name': name,
          if (fcmToken != null) 'fcm_token': fcmToken,
          if (deviceType != null) 'device_type': deviceType,
          if (manufacturer != null) 'manufacturer': manufacturer,
          if (model != null) 'model': model,
          if (brand != null) 'brand': brand,
        }),
      )
          .timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          throw Exception('Request timeout. Please check your connection.');
        },
      );

      if (response.statusCode != 200 && response.statusCode != 201) {
        throw Exception(
            'Failed to register device: ${response.statusCode} - ${response.body}');
      }

      // Log success for debugging
      print('Device registered successfully: $uuid');
    } on SocketException catch (e) {
      throw Exception('No internet connection: ${e.message}');
    } on TimeoutException catch (e) {
      throw Exception('Request timeout: ${e.message}');
    } catch (e) {
      if (e.toString().contains('Failed host lookup') ||
          e.toString().contains('SocketException')) {
        throw Exception('No internet connection. Please check your network.');
      }
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> checkDeviceStatus(String uuid) async {
    final response = await http.get(
      Uri.parse('$baseUrl/public/devices/status?uuid=$uuid'),
      headers: {'Content-Type': 'application/json'},
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to check device status: ${response.body}');
    }
  }

  // --- Facilities ---

  static Future<List<Facility>> getFacilities() async {
    final hotelId = await StorageService.getHotelId();
    if (hotelId == null) {
      return [];
    }

    final uri = Uri.parse('$baseUrl/facilities').replace(queryParameters: {
      'hotel_id': hotelId.toString(),
    });

    final response = await http.get(
      uri,
      headers: await _getHeaders(),
    );

    if (response.statusCode == 200) {
      List<dynamic> body = jsonDecode(response.body);
      return body.map((dynamic item) => Facility.fromJson(item)).toList();
    } else {
      throw Exception('Failed to load facilities');
    }
  }

  static Future<List<POI>> getPOIs() async {
    final hotelId = await StorageService.getHotelId();
    if (hotelId == null) {
      return [];
    }

    final uri = Uri.parse('$baseUrl/pois').replace(
      queryParameters: {'hotel_id': hotelId.toString()},
    );

    final response = await http.get(
      uri,
      headers: await _getHeaders(),
    );

    if (response.statusCode == 200) {
      List<dynamic> body = jsonDecode(response.body);
      return body.map((dynamic item) => POI.fromJson(item)).toList();
    } else {
      throw Exception('Failed to load POIs');
    }
  }

  // --- Chat ---

  /// Creates or fetches the chat thread for the given room and target.
  /// `target` is 'reception' (default — always allowed) or 'restaurant'
  /// (requires an active order on the current check-in; server returns 403
  /// otherwise).
  static Future<Map<String, dynamic>> createOrGetChat(
    int roomId, {
    String target = 'reception',
  }) async {
    final checkInId = await StorageService.getCheckInId();

    final response = await http.post(
      Uri.parse('$baseUrl/chats'),
      headers: await _getHeaders(),
      body: jsonEncode({
        'room_id': roomId,
        'target': target,
        if (checkInId != null) 'check_in_id': checkInId,
      }),
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      throw Exception('Failed to create/get chat: ${response.statusCode}');
    }
  }

  static Future<List<Map<String, dynamic>>> getChatMessages(int chatId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/chats/$chatId/messages'),
      headers: await _getHeaders(),
    );

    if (response.statusCode == 200) {
      final List<dynamic> body = jsonDecode(response.body);
      return body.cast<Map<String, dynamic>>();
    } else {
      throw Exception('Failed to load messages: ${response.statusCode}');
    }
  }

  static Future<int?> getRoomIdByNumber(String roomNumber) async {
    try {
      final hotelId = await StorageService.getHotelId();
      if (hotelId == null) return null;

      final response = await http.get(
        Uri.parse('$baseUrl/rooms').replace(
          queryParameters: {'hotel_id': hotelId.toString()},
        ),
        headers: await _getHeaders(),
      );

      if (response.statusCode == 200) {
        final List<dynamic> rooms = jsonDecode(response.body);
        for (final room in rooms) {
          if (room['number'] == roomNumber || room['Number'] == roomNumber) {
            return (room['ID'] ?? room['id'] ?? 0) as int;
          }
        }
      }
    } catch (e) {
      print('Error getting room ID: $e');
    }
    return null;
  }

  // --- Hotel Settings ---

  static Future<HotelSetting?> getHotelSetting() async {
    final hotelId = await StorageService.getHotelId();
    if (hotelId == null) return null;

    try {
      final response = await http.get(
        Uri.parse('$baseUrl/hotel-settings/by-hotel/$hotelId'),
        headers: await _getHeaders(),
      );

      if (response.statusCode == 200) {
        final setting = HotelSetting.fromJson(jsonDecode(response.body));
        // Cache the setting
        await StorageService.cacheHotelSetting(setting.toJson());
        return setting;
      }
    } catch (e) {
      print('Error getting hotel setting: $e');
    }
    return null;
  }
}

class Facility {
  final int id;
  final String name;
  final String imageUrl; // Deprecated, kept for backward compatibility
  final List<String> imageUrls;
  final String? openingTime;
  final String? closingTime;
  final String? description;

  Facility({
    required this.id,
    required this.name,
    required this.imageUrl,
    required this.imageUrls,
    this.openingTime,
    this.closingTime,
    this.description,
  });

  factory Facility.fromJson(Map<String, dynamic> json) {
    List<String> imageUrlsList = [];

    // Parse image_urls from JSON string or array
    if (json['image_urls'] != null) {
      if (json['image_urls'] is String) {
        try {
          imageUrlsList = List<String>.from(jsonDecode(json['image_urls']));
        } catch (e) {
          print('Error parsing image_urls: $e');
        }
      } else if (json['image_urls'] is List) {
        imageUrlsList = List<String>.from(json['image_urls']);
      }
    }

    // Backward compatibility: if no image_urls but has image_url, add it
    if (imageUrlsList.isEmpty &&
        json['image_url'] != null &&
        json['image_url'].toString().isNotEmpty) {
      imageUrlsList = [json['image_url']];
    }

    return Facility(
      id: json['ID'] ?? json['id'] ?? 0,
      name: json['name'] ?? '',
      imageUrl: json['image_url'] ?? '',
      imageUrls: imageUrlsList,
      openingTime: json['opening_time'],
      closingTime: json['closing_time'],
      description: json['description'],
    );
  }

  // Get the primary image URL (first from imageUrls, fallback to imageUrl)
  String get primaryImageUrl {
    if (imageUrls.isNotEmpty) {
      return imageUrls[0];
    }
    return imageUrl;
  }
}

class POI {
  final int id;
  final String title;
  final String type; // "normal" or "webview"
  final String? description;
  final String? imageUrl; // Deprecated, kept for backward compatibility
  final List<String> imageUrls; // Array of image URLs
  final String? url;

  POI({
    required this.id,
    required this.title,
    required this.type,
    this.description,
    this.imageUrl,
    required this.imageUrls,
    this.url,
  });

  factory POI.fromJson(Map<String, dynamic> json) {
    List<String> imageUrlsList = [];

    // Parse image_urls from JSON string or array
    if (json['image_urls'] != null) {
      if (json['image_urls'] is String) {
        try {
          imageUrlsList = List<String>.from(jsonDecode(json['image_urls']));
        } catch (e) {
          print('Error parsing image_urls: $e');
        }
      } else if (json['image_urls'] is List) {
        imageUrlsList = List<String>.from(json['image_urls']);
      }
    }

    // Backward compatibility: if no image_urls but has image_url, add it
    if (imageUrlsList.isEmpty &&
        json['image_url'] != null &&
        json['image_url'].toString().isNotEmpty) {
      imageUrlsList = [json['image_url']];
    }

    return POI(
      id: json['ID'] ?? json['id'] ?? 0,
      title: json['title'] ?? '',
      type: json['type'] ?? 'normal',
      description: json['description'],
      imageUrl: json['image_url'],
      imageUrls: imageUrlsList,
      url: json['url'],
    );
  }

  // Get the primary image URL (first from imageUrls, fallback to imageUrl)
  String? get primaryImageUrl {
    if (imageUrls.isNotEmpty) {
      return imageUrls[0];
    }
    return imageUrl;
  }
}

class CallExtension {
  final String title;
  final String subtitle;
  final String extension;

  CallExtension({
    required this.title,
    required this.subtitle,
    required this.extension,
  });

  factory CallExtension.fromJson(Map<String, dynamic> json) {
    return CallExtension(
      title: json['title'] ?? '',
      subtitle: json['subtitle'] ?? '',
      extension: json['extension'] ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      'subtitle': subtitle,
      'extension': extension,
    };
  }
}

class HotelSetting {
  final int id;
  final int hotelId;
  final String appBackgroundImage;
  final String? poiImage;
  final String? localization;
  final String? defaultLang;
  final String defaultLayout;
  final int noItemSection;
  final String displaySize;
  final List<CallExtension>? callExtensions;

  HotelSetting({
    required this.id,
    required this.hotelId,
    required this.appBackgroundImage,
    this.poiImage,
    this.localization,
    this.defaultLang,
    this.defaultLayout = 'list',
    this.noItemSection = 2,
    this.displaySize = 'normal',
    this.callExtensions,
  });

  factory HotelSetting.fromJson(Map<String, dynamic> json) {
    List<CallExtension>? extensions;
    if (json['call_extensions'] != null) {
      try {
        String extensionsStr = json['call_extensions'] is String
            ? json['call_extensions']
            : jsonEncode(json['call_extensions']);
        if (extensionsStr.isNotEmpty) {
          final List<dynamic> extensionsList = jsonDecode(extensionsStr);
          extensions = extensionsList
              .map((e) => CallExtension.fromJson(e as Map<String, dynamic>))
              .toList();
        }
      } catch (e) {
        print('Error parsing call_extensions: $e');
      }
    }

    return HotelSetting(
      id: json['ID'] ?? json['id'] ?? 0,
      hotelId: json['hotel_id'] ?? 0,
      appBackgroundImage: json['app_background_image'] ?? '',
      poiImage: json['poi_image'],
      localization: json['localization'],
      defaultLang: json['default_lang'],
      defaultLayout: json['default_layout'] ?? 'list',
      noItemSection: json['no_item_section'] ?? 2,
      displaySize: json['display_size'] ?? 'normal',
      callExtensions: extensions,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'ID': id,
      'hotel_id': hotelId,
      'app_background_image': appBackgroundImage,
      'localization': localization,
      'default_lang': defaultLang,
      'default_layout': defaultLayout,
      'no_item_section': noItemSection,
      'display_size': displaySize,
      'call_extensions': callExtensions?.map((e) => e.toJson()).toList(),
    };
  }
}
