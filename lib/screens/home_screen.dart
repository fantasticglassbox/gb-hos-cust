import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:gb_hos_cust/components/how_to_order_guide.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/notification_service.dart';
import 'package:gb_hos_cust/screens/ads_screen.dart';
import 'package:gb_hos_cust/screens/chat_screen.dart';
import 'package:gb_hos_cust/screens/service_detail_screen.dart';
import 'package:gb_hos_cust/screens/poi_list_screen.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/screens/orders_screen.dart';
import 'package:gb_hos_cust/utils/display_size_helper.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:cached_network_image/cached_network_image.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late Future<List<Service>> _servicesFuture;
  late Future<List<Facility>> _facilitiesFuture;
  late Future<List<POI>> _poisFuture;
  Hotel? _hotel;
  String? _roomNumber;
  String? _appBackgroundImage;
  String? _poiImage;
  String _defaultLayout = 'list';
  int _noItemSection = 2;
  List<CallExtension>? _callExtensions;

  // Default icon for call-extension rows. The accent colour now matches the
  // dock's red phone button so both share one visual identity.
  static const IconData _defaultCallIcon = Icons.phone;

  // Display size helper for accessibility
  final _displaySize = DisplaySizeHelper();
  bool _displaySizeLoaded = false;

  // Localization service
  final _localizationService = LocalizationService();

  // Restaurant chat is only visible to the guest while at least one of their
  // orders is still in flight (pending / confirmed / in_progress). The flag is
  // refreshed on app resume, on every order-status push, and on a slow timer
  // as a belt-and-suspenders fallback for the "just placed an order" case.
  bool _hasActiveOrder = false;
  Timer? _orderPollTimer;

  // In-app notification state
  final _notificationService = NotificationService();
  final _audioPlayer = AudioPlayer();
  StreamSubscription<Map<String, dynamic>>? _orderStatusSubscription;
  StreamSubscription<Map<String, dynamic>>? _checkInSubscription;
  StreamSubscription<void>? _checkOutSubscription;
  bool _showInAppNotification = false;
  String _notificationTitle = '';
  String _notificationBody = '';
  Color _notificationColor = const Color(0xFF06A77D);
  IconData _notificationIcon = Icons.check_circle;
  Timer? _notificationTimer;
  VoidCallback? _notificationTapAction;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _servicesFuture = ApiService.getServices();
    _facilitiesFuture = ApiService.getFacilities();
    _poisFuture = ApiService.getPOIs();
    _loadRoomNumber();
    _loadHotel();
    _loadAppBackgroundImage();
    _loadPOIImage();
    _loadLayoutSettings();
    _loadCallExtensions();
    // Load display size immediately - it should already be loaded from startup screen
    // but ensure it's loaded to trigger rebuild with correct scaling
    _loadDisplaySize();
    _listenForOrderStatusUpdates();
    _listenForCheckIn();
    _listenForCheckOut();
    _refreshActiveOrderFlag();
    // Belt-and-suspenders refresh for the "guest just placed an order" case,
    // since the customer app doesn't get a push for their own order creation.
    _orderPollTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _refreshActiveOrderFlag(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _orderStatusSubscription?.cancel();
    _checkInSubscription?.cancel();
    _checkOutSubscription?.cancel();
    _notificationTimer?.cancel();
    _orderPollTimer?.cancel();
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _refreshActiveOrderFlag() async {
    try {
      final orders = await ApiService.getOrders();
      const openStatuses = {'pending', 'confirmed', 'in_progress'};
      final hasActive =
          orders.any((o) => openStatuses.contains(o.status.toLowerCase()));
      if (mounted && hasActive != _hasActiveOrder) {
        setState(() => _hasActiveOrder = hasActive);
      }
    } catch (_) {
      // Network blip — leave the previous flag in place; the next tick retries.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      debugPrint('HomeScreen: App resumed, checking check-in status...');
      _checkStatusOnResume();
    } else if (state == AppLifecycleState.paused) {
      debugPrint('HomeScreen: App paused');
    }
  }

  Future<void> _checkStatusOnResume() async {
    // Sync from server to get latest status (handles background notifications)
    await _notificationService.syncCheckInStatus();
    _refreshActiveOrderFlag();

    // Check if still checked in
    final hasCheckIn = await StorageService.hasActiveCheckIn();
    debugPrint('HomeScreen: After sync, hasActiveCheckIn = $hasCheckIn');

    if (mounted && !hasCheckIn) {
      // Checked out while in background, navigate to AdsScreen
      debugPrint('HomeScreen: No active check-in, navigating to AdsScreen');
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const AdsScreen()),
        (route) => false,
      );
    }
  }

  void _listenForOrderStatusUpdates() {
    _orderStatusSubscription =
        _notificationService.onOrderStatus.listen((data) {
      _showOrderStatusNotification(data);
      // A status push usually means an order moved into/out of the "active"
      // window, so re-check whether the Restaurant chat should be visible.
      _refreshActiveOrderFlag();
    });
  }

  void _listenForCheckIn() {
    _checkInSubscription = _notificationService.onCheckIn.listen((data) {
      _showCheckInNotification(data);
      // Reload room number in case it changed
      _loadRoomNumber();
    });
  }

  void _listenForCheckOut() {
    _checkOutSubscription = _notificationService.onCheckOut.listen((_) {
      debugPrint(
          'HomeScreen: Check-out event received, navigating to AdsScreen');
      // Navigate back to AdsScreen and clear navigation stack
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (context) => const AdsScreen()),
          (route) => false, // Remove all previous routes
        );
      }
    });
  }

  void _showCheckInNotification(Map<String, dynamic> data) {
    final guestName = data['guest_name']?.toString() ?? '';

    setState(() {
      _showInAppNotification = true;
      _notificationTitle =
          guestName.isNotEmpty ? 'Welcome, $guestName!' : 'Welcome!';
      _notificationBody = 'You have been checked in. Enjoy your stay!';
      _notificationColor = const Color(0xFF0E3A6A);
      _notificationIcon = Icons.hotel;
      _notificationTapAction = null; // No action for welcome notification
    });

    // Play notification sound
    _playNotificationSound();

    // Auto-hide after 8 seconds
    _notificationTimer?.cancel();
    _notificationTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) {
        setState(() => _showInAppNotification = false);
      }
    });
  }

  Future<void> _playNotificationSound() async {
    try {
      await _audioPlayer.play(AssetSource('notification_sound.mp3'));
    } catch (e) {
      debugPrint('Error playing notification sound: $e');
    }
  }

  void _showOrderStatusNotification(Map<String, dynamic> data) {
    final type = data['type']?.toString() ?? '';
    final orderId = data['order_id']?.toString() ?? '';

    String title;
    String body;
    Color color;
    IconData icon;

    if (type == 'order_accepted') {
      title =
          orderId.isNotEmpty ? 'Order #$orderId Accepted' : 'Order Accepted';
      body = 'Your order is being prepared';
      color = const Color(0xFF06A77D);
      icon = Icons.check_circle;
    } else if (type == 'order_cancelled') {
      title =
          orderId.isNotEmpty ? 'Order #$orderId Cancelled' : 'Order Cancelled';
      body = 'Your order has been cancelled';
      color = const Color(0xFFE63946);
      icon = Icons.cancel;
    } else {
      return; // Unknown type, don't show notification
    }

    setState(() {
      _showInAppNotification = true;
      _notificationTitle = title;
      _notificationBody = body;
      _notificationColor = color;
      _notificationIcon = icon;
      _notificationTapAction = () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const OrdersScreen()),
        );
      };
    });

    // Play notification sound
    _playNotificationSound();

    // Auto-hide after 8 seconds
    _notificationTimer?.cancel();
    _notificationTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) {
        setState(() => _showInAppNotification = false);
      }
    });
  }

  void _onNotificationTap() {
    _notificationTimer?.cancel();
    setState(() => _showInAppNotification = false);
    _notificationTapAction?.call();
  }

  void _dismissNotification() {
    _notificationTimer?.cancel();
    setState(() => _showInAppNotification = false);
  }

  Future<void> _loadAppBackgroundImage() async {
    final backgroundImage = await StorageService.getAppBackgroundImage();
    if (mounted && backgroundImage != null && backgroundImage.isNotEmpty) {
      setState(() {
        _appBackgroundImage = backgroundImage;
      });
    }
  }

  Future<void> _loadPOIImage() async {
    try {
      final hotelSetting = await ApiService.getHotelSetting();
      if (mounted &&
          hotelSetting?.poiImage != null &&
          hotelSetting!.poiImage!.isNotEmpty) {
        setState(() {
          _poiImage = hotelSetting.poiImage;
        });
      }
    } catch (e) {
      debugPrint('Error loading POI image: $e');
    }
  }

  Future<void> _loadLayoutSettings() async {
    final defaultLayout = await StorageService.getDefaultLayout();
    final noItemSection = await StorageService.getNoItemSection();
    if (mounted) {
      setState(() {
        _defaultLayout = defaultLayout;
        _noItemSection = noItemSection;
      });
    }
  }

  Future<void> _loadCallExtensions() async {
    try {
      final hotelSetting = await ApiService.getHotelSetting();
      if (mounted && hotelSetting?.callExtensions != null) {
        setState(() {
          _callExtensions = hotelSetting!.callExtensions;
        });
      }
    } catch (e) {
      debugPrint('Error loading call extensions: $e');
    }
  }

  Future<void> _loadDisplaySize() async {
    // Force reload to ensure we have the latest value
    await _displaySize.forceReload();
    debugPrint('[HomeScreen] Display size loaded: ${_displaySize.currentSize}');
    debugPrint(
        '[HomeScreen] Font scale: ${_displaySize.fontScale}, Icon scale: ${_displaySize.iconScale}, Spacing scale: ${_displaySize.spacingScale}');
    if (mounted) {
      setState(() {
        _displaySizeLoaded = true; // Mark as loaded and trigger rebuild
      });
    }
  }

  Future<void> _loadRoomNumber() async {
    final roomNumber = await StorageService.getRoomNumber();
    if (mounted) {
      setState(() {
        _roomNumber = roomNumber;
      });
    }
  }

  Future<void> _loadHotel() async {
    final hotel = await ApiService.getHotelDetails();
    if (mounted) {
      setState(() {
        _hotel = hotel;
      });
    }
  }

  Widget _buildInAppNotification() {
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      top: _showInAppNotification
          ? MediaQuery.of(context).padding.top + 16
          : -120,
      left: 16,
      right: 16,
      child: Material(
        color: Colors.transparent,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.15),
                blurRadius: 20,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: InkWell(
            onTap: _onNotificationTap,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: _notificationColor.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _notificationIcon,
                      color: _notificationColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _notificationTitle,
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 15,
                            color: Color(0xFF1A1A2E),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _notificationBody,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: Color(0xFF6B7280),
                          ),
                        ),
                        if (_notificationTapAction != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Tap to view orders',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                              color: _notificationColor,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _dismissNotification,
                    icon: const Icon(
                      Icons.close,
                      color: Colors.grey,
                      size: 20,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasBackgroundImage =
        _appBackgroundImage != null && _appBackgroundImage!.isNotEmpty;

    // Idle-back-to-ads behaviour is provided globally by the IdleDetector in
    // MaterialApp.builder so pushed routes (menu / modal sheets) reset the
    // timer too — wrapping per-screen here would miss those pointer events.
    return Scaffold(
        backgroundColor:
            hasBackgroundImage ? Colors.transparent : const Color(0xFFF5F7FB),
        body: Stack(
          children: [
            // Background image for the body
            if (hasBackgroundImage)
              Positioned.fill(
                child: CachedNetworkImage(
                  imageUrl: _appBackgroundImage!,
                  fit: BoxFit.cover,
                  errorWidget: (context, url, error) =>
                      Container(color: const Color(0xFFF5F7FB)),
                ),
              ),
            // Semi-transparent overlay when background image is present
            if (hasBackgroundImage)
              Positioned.fill(
                child: Container(
                  color: Colors.white.withOpacity(0.1),
                ),
              ),
            Column(
              children: [
                // Static header section
                _buildHero(context),
                // Scrollable content
                Expanded(
                  child: CustomScrollView(
                    controller: ScrollController(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _localizationService
                                        .translate('curated_services'),
                                    style: TextStyle(
                                      fontSize: _displaySize.scaleFontSize(22),
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                  // TextButton.icon(
                                  //   onPressed: () {
                                  //     Navigator.push(
                                  //       context,
                                  //       MaterialPageRoute(
                                  //         builder: (context) => const OrdersScreen(),
                                  //       ),
                                  //     );
                                  //   },
                                  //   icon: Icon(Icons.shopping_bag_outlined,
                                  //       size: _displaySize.scaleIconSize(18),
                                  //       color: const Color(0xFF1A1A2E)),
                                  //   label: Text(
                                  //     _localizationService.translate('my_orders'),
                                  //     style: TextStyle(
                                  //       color: const Color(0xFF1A1A2E),
                                  //       fontWeight: FontWeight.w700,
                                  //       fontSize: _displaySize.scaleFontSize(14),
                                  //       letterSpacing: 0.2,
                                  //     ),
                                  //   ),
                                  //   style: TextButton.styleFrom(
                                  //     foregroundColor: const Color(0xFF1A1A2E),
                                  //     textStyle: TextStyle(
                                  //       fontWeight: FontWeight.w700,
                                  //       fontSize: _displaySize.scaleFontSize(14),
                                  //     ),
                                  //   ),
                                  // )
                                ],
                              ),
                              SizedBox(height: _displaySize.scaleSpacing(12)),
                              _buildCuratedServices(),
                            ],
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                          child: _buildFacilitiesSection(),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                          child: _buildPOISection(),
                        ),
                      ),
                      const SliverToBoxAdapter(child: SizedBox(height: 120)),
                    ],
                  ),
                ),
              ],
            ),
            _buildBottomDock(context),
            // In-app notification overlay
            _buildInAppNotification(),
          ],
        ),
      );
  }

  Widget _buildHero(BuildContext context) {
    // Floating welcome card: rounded on every side, soft shadow beneath,
    // sits *inside* the screen with margin so the screen background frames
    // it. Replaces the previous full-bleed navy slab — feels like a
    // greeting note instead of a banking-app top bar.
    final tod = _timeOfDay();
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        child: Container(
          decoration: BoxDecoration(
            // Near-white surface with the faintest warm tint so the card
            // belongs to the same family as the white service cards and
            // bottom dock below it. The warmth comes from accents (icon
            // tile, halo shadow, time-of-day glyph) rather than from the
            // surface fighting the rest of the palette.
            color: const Color(0xFFFBF9F4),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFFEFE9DD), width: 1),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF1A1A2E).withOpacity(0.06),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
              BoxShadow(
                color: tod.glow.withOpacity(0.10),
                blurRadius: 26,
                spreadRadius: -6,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Time-of-day icon + greeting + room caption now live in
                    // a single column. Room number is no longer in a chip box
                    // — it sits as a soft second line under the greeting so
                    // the card reads as one warm sentence instead of two
                    // stacked widgets.
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: tod.glow.withOpacity(0.18),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(tod.icon,
                              color: tod.glow, size: 19),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _greetingForNow(),
                                style: const TextStyle(
                                  color: Color(0xFF1A1A2E),
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.2,
                                  height: 1.1,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 3),
                              Text(
                                _roomLine(),
                                style: TextStyle(
                                  color: const Color(0xFF1A1A2E)
                                      .withOpacity(0.62),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.2,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // GH avatar dropped — the tablet lives in a specific hotel room
              // so it's pure decoration. Right side keeps only the language
              // pill, which gives the card breathing room and pulls focus
              // back to the greeting on the left.
              _buildLanguageSelectorLight(),
            ],
          ),
        ),
      ),
    );
  }

  // Returns the soft "Kamar 103" caption that sits beneath the greeting on
  // the welcome card. Plain text, no chip — the previous boxed chip made the
  // card feel like a form. Falls back to the localised "Room unknown" copy
  // when check-in hasn't supplied the room number yet.
  String _roomLine() {
    if (_roomNumber == null) {
      return _localizationService.translate('room_unknown', fallback: 'Room');
    }
    return _localizationService
        .translate('room_number', params: {'number': _roomNumber!});
  }

  // Light-surface version of the language picker. Calls back into the same
  // dialog as the dark variant so language switching keeps working.
  Widget _buildLanguageSelectorLight() {
    return InkWell(
      onTap: () => _showLanguageDialog(context),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A2E).withOpacity(0.05),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE5DFD2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.language,
                color: Color(0xFF1A1A2E), size: 16),
            const SizedBox(width: 6),
            Text(
              _localizationService.currentLanguage,
              style: const TextStyle(
                color: Color(0xFF1A1A2E),
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Bundles the visual cues that change with the hour: which icon to show
  // next to the greeting, its tint, and the colour of the radial glow behind
  // the header. Keeps the four daypart branches in one place.
  ({IconData icon, Color iconColor, Color glow}) _timeOfDay() {
    final h = DateTime.now().hour;
    if (h < 11) {
      return (
        icon: Icons.wb_sunny_outlined,
        iconColor: const Color(0xFFFFD37A),
        glow: const Color(0xFFFFB347),
      );
    } else if (h < 15) {
      return (
        icon: Icons.wb_sunny_rounded,
        iconColor: const Color(0xFFFFE36A),
        glow: const Color(0xFFFFC23B),
      );
    } else if (h < 18) {
      return (
        icon: Icons.wb_twilight,
        iconColor: const Color(0xFFFFB370),
        glow: const Color(0xFFE07A23),
      );
    }
    return (
      icon: Icons.nightlight_round,
      iconColor: const Color(0xFFCCE0FF),
      glow: const Color(0xFF6B83FF),
    );
  }

  // _greetingForNow returns a localised time-of-day salutation. Keys carry
  // English fallbacks so a hotel without translations still gets sensible
  // copy; ID/ZH ought to be added via the localization patch.
  String _greetingForNow() {
    final h = DateTime.now().hour;
    String key;
    String fallback;
    if (h < 11) {
      key = 'good_morning';
      fallback = 'Good morning';
    } else if (h < 15) {
      key = 'good_afternoon';
      fallback = 'Good afternoon';
    } else if (h < 18) {
      key = 'good_evening_early';
      fallback = 'Good evening';
    } else {
      key = 'good_night';
      fallback = 'Good evening';
    }
    return _localizationService.translate(key, fallback: fallback);
  }

  // Avatar-only variant of the hotel logo — no name text, so it cannot
  // overflow. Drops in next to the language selector on the right.
  Widget _buildHotelAvatar() {
    final hasImage = (_hotel?.imageUrl ?? '').isNotEmpty;
    final name = _hotel?.name ?? 'Hotel';
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          colors: [Color(0xFF15C2D5), Color(0xFF0E3A6A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.white.withOpacity(0.18), width: 1.2),
      ),
      child: ClipOval(
        child: hasImage
            ? CachedNetworkImage(
                imageUrl: _hotel!.imageUrl!,
                fit: BoxFit.cover,
                errorWidget: (context, url, error) => _buildLogoFallback(name),
              )
            : _buildLogoFallback(name),
      ),
    );
  }

  Widget _buildDefaultHeroImage() {
    return Opacity(
      opacity: 0.7,
      child: Image.asset(
        'assets/hero-hospitality.jpg',
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0C1D36), Color(0xFF0E3A6A)],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLogoFallback(String name) {
    final initials = name.isNotEmpty
        ? name
            .trim()
            .split(' ')
            .map((p) => p.isNotEmpty ? p[0] : '')
            .take(2)
            .join()
        : 'H';
    return Container(
      color: Colors.transparent,
      child: Center(
        child: Text(
          initials.toUpperCase(),
          style: TextStyle(
            color: Colors.white.withOpacity(0.9),
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
      ),
    );
  }

  void _showLanguageDialog(BuildContext context) {
    final currentLang = _localizationService.currentLanguage;
    final availableLanguages = _localizationService.getAvailableLanguages();

    // If no languages loaded yet, show default options
    final languages =
        availableLanguages.isNotEmpty ? availableLanguages : ['EN', 'ID', 'ZH'];

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              Icon(Icons.language,
                  color: const Color(0xFF0E3A6A),
                  size: _displaySize.scaleIconSize(24)),
              SizedBox(width: _displaySize.scaleSpacing(10)),
              Text(
                _localizationService.translate('language') != 'language'
                    ? _localizationService.translate('language')
                    : 'Language',
                style: TextStyle(
                  fontSize: _displaySize.scaleFontSize(20),
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF1A1A2E),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: languages.map((langCode) {
              final isSelected = langCode == currentLang;
              String langName;
              switch (langCode) {
                case 'ID':
                  langName = 'Bahasa Indonesia';
                  break;
                case 'ZH':
                  langName = '中文 (Chinese)';
                  break;
                default:
                  langName = 'English';
              }

              return InkWell(
                onTap: () async {
                  if (langCode != currentLang) {
                    await _localizationService.setLanguage(langCode);
                    if (mounted) {
                      setState(() {}); // Trigger rebuild to update UI
                    }
                  }
                  Navigator.of(context).pop();
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF0E3A6A).withOpacity(0.1)
                        : Colors.grey.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSelected
                          ? const Color(0xFF0E3A6A)
                          : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          langName,
                          style: TextStyle(
                            fontSize: _displaySize.scaleFontSize(16),
                            fontWeight:
                                isSelected ? FontWeight.w700 : FontWeight.w600,
                            color: const Color(0xFF1A1A2E),
                          ),
                        ),
                      ),
                      if (isSelected)
                        Icon(
                          Icons.check_circle,
                          color: const Color(0xFF0E3A6A),
                          size: _displaySize.scaleIconSize(24),
                        ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  Widget _buildFacilitiesSection() {
    return FutureBuilder<List<Facility>>(
      future: _facilitiesFuture,
      builder: (context, snapshot) {
        if (snapshot.hasData && snapshot.data!.isNotEmpty) {
          final facilities = snapshot.data!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _localizationService.translate('hotel_facilities'),
                    style: TextStyle(
                      fontSize: _displaySize.scaleFontSize(22),
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.2,
                      color: const Color(0xFF1A1A2E),
                    ),
                  ),
                  Text(
                    _localizationService.translate('facilities_available',
                        params: {'count': facilities.length.toString()}),
                    style: TextStyle(
                      color: const Color(0xFF6B7280),
                      fontSize: _displaySize.scaleFontSize(12),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Amenities you can enjoy during your stay',
                style: TextStyle(
                  color: Color(0xFF6B7280),
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 14),
              FutureBuilder<String>(
                future: StorageService.getDefaultLayout(),
                builder: (context, layoutSnapshot) {
                  final layout = layoutSnapshot.data ?? 'list';

                  if (layout == 'list') {
                    // List layout: Single column, top-down
                    return Column(
                      children: facilities.map((facility) {
                        return Padding(
                          padding: EdgeInsets.only(
                              bottom: _displaySize.scaleSpacing(16)),
                          child: _buildFacilityListCard(facility),
                        );
                      }).toList(),
                    );
                  } else {
                    // Grid layout
                    return FutureBuilder<int>(
                      future: StorageService.getNoItemSection(),
                      builder: (context, itemCountSnapshot) {
                        final itemsPerRow = itemCountSnapshot.data ?? 2;

                        return GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: itemsPerRow,
                            mainAxisSpacing: _displaySize.scaleSpacing(16),
                            crossAxisSpacing: _displaySize.scaleSpacing(16),
                            childAspectRatio:
                                0.65, // Adjusted for larger images without description
                          ),
                          itemCount: facilities.length,
                          itemBuilder: (context, index) {
                            final facility = facilities[index];
                            return _buildFacilityCard(facility);
                          },
                        );
                      },
                    );
                  }
                },
              ),
              SizedBox(height: _displaySize.scaleSpacing(24)),
            ],
          );
        }
        return const SizedBox.shrink();
      },
    );
  }

  Widget _buildFacilitiesRow(List<Facility> facilities) {
    final count = facilities.length;

    return SizedBox(
      height: 260,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: facilities.asMap().entries.map((entry) {
          final index = entry.key;
          final facility = entry.value;
          return Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                right: index < count - 1 ? _displaySize.scaleSpacing(16) : 0,
              ),
              child: _buildFacilityCard(facility, width: double.infinity),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildCuratedServices() {
    return FutureBuilder<List<Service>>(
      future: _servicesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SizedBox(
            height: 170,
            child: Center(child: CircularProgressIndicator()),
          );
        }

        if (snapshot.hasError) {
          return const SizedBox.shrink();
        }

        final services = snapshot.data ?? [];
        if (services.isEmpty) return const SizedBox.shrink();

        return FutureBuilder<String>(
          future: StorageService.getDefaultLayout(),
          builder: (context, layoutSnapshot) {
            final layout = layoutSnapshot.data ?? 'list';
            final curated = services;

            if (layout == 'list') {
              // List layout: Single column, top-down
              return Column(
                children: curated.map((service) {
                  return Padding(
                    padding:
                        EdgeInsets.only(bottom: _displaySize.scaleSpacing(12)),
                    child: _buildCuratedServiceListCard(service),
                  );
                }).toList(),
              );
            } else {
              // Grid layout
              return FutureBuilder<int>(
                future: StorageService.getNoItemSection(),
                builder: (context, itemCountSnapshot) {
                  final itemsPerRow = itemCountSnapshot.data ?? 2;

                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: itemsPerRow,
                      mainAxisSpacing: _displaySize.scaleSpacing(14),
                      crossAxisSpacing: _displaySize.scaleSpacing(14),
                      childAspectRatio:
                          1.1, // Adjusted for larger images without description
                    ),
                    itemCount: curated.length,
                    itemBuilder: (context, index) {
                      final service = curated[index];
                      return _buildCuratedServiceCard(service);
                    },
                  );
                },
              );
            }
          },
        );
      },
    );
  }

  Widget _buildCuratedServiceCardExpanded(Service service) {
    final base = _getColorForType(service.type);
    final startColor = base;
    final endColor = _darken(base, 0.14);
    final icon = _getIconForType(service.type);
    final tag = _getBadgeForType(service.type);
    final title = service.name;
    final subtitle = service.description.isNotEmpty
        ? service.description
        : _getSubtitleForType(service.type);
    final hasImage = service.imageUrl.isNotEmpty;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => _openServiceDetail(service),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.13),
                blurRadius: 12,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Background: Image or Gradient - Full size
                Positioned.fill(
                  child: hasImage
                      ? CachedNetworkImage(
                          imageUrl: service.imageUrl,
                          width: double.infinity,
                          height: double.infinity,
                          fit: BoxFit.cover,
                          errorWidget: (context, url, error) {
                            // Fallback to gradient on error
                            return Container(
                              width: double.infinity,
                              height: double.infinity,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [startColor, endColor],
                                ),
                              ),
                            );
                          },
                        )
                      : Container(
                          width: double.infinity,
                          height: double.infinity,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [startColor, endColor],
                            ),
                          ),
                        ),
                ),
                // Dark overlay for text readability - only at top
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 120,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.7),
                        ],
                      ),
                    ),
                  ),
                ),
                // Content - positioned at top
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: EdgeInsets.symmetric(
                              horizontal: _displaySize.scaleSpacing(10),
                              vertical: _displaySize.scaleSpacing(6)),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(
                                _displaySize.scaleSpacing(12)),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: _displaySize.scaleFontSize(12),
                            ),
                          ),
                        ),
                        SizedBox(height: _displaySize.scaleSpacing(8)),
                        Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: Colors.white.withOpacity(0.2),
                              radius: _displaySize.scaleSpacing(22),
                              child: Icon(icon,
                                  color: Colors.white,
                                  size: _displaySize.scaleIconSize(22)),
                            ),
                            SizedBox(width: _displaySize.scaleSpacing(8)),
                            Expanded(
                              child: Text(
                                title,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: _displaySize.scaleFontSize(18),
                                  fontWeight: FontWeight.w800,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _darken(Color c, [double amount = 0.12]) {
    final hsl = HSLColor.fromColor(c);
    final lightness = (hsl.lightness - amount).clamp(0.0, 1.0);
    return hsl.withLightness(lightness).toColor();
  }

  Widget _buildCuratedServiceListCard(Service service) {
    final base = _getColorForType(service.type);
    final startColor = base;
    final endColor = _darken(base, 0.14);
    final icon = _getIconForType(service.type);
    final tag = _getBadgeForType(service.type);
    final title = service.name;
    final subtitle = service.description.isNotEmpty
        ? service.description
        : _getSubtitleForType(service.type);
    final hasImage = service.imageUrl.isNotEmpty;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
      child: InkWell(
        onTap: () => _openServiceDetail(service),
        borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
        child: Container(
          height: 180,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.13),
                blurRadius: 12,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Background: Image or Gradient - Full size
                Positioned.fill(
                  child: hasImage
                      ? CachedNetworkImage(
                          imageUrl: service.imageUrl,
                          width: double.infinity,
                          height: double.infinity,
                          fit: BoxFit.cover,
                          errorWidget: (context, url, error) {
                            // Fallback to gradient on error
                            return Container(
                              width: double.infinity,
                              height: double.infinity,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [startColor, endColor],
                                ),
                              ),
                            );
                          },
                        )
                      : Container(
                          width: double.infinity,
                          height: double.infinity,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [startColor, endColor],
                            ),
                          ),
                        ),
                ),
                // Dark overlay for text readability
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.7),
                        ],
                      ),
                    ),
                  ),
                ),
                // Content - positioned at bottom
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Padding(
                    padding: EdgeInsets.all(_displaySize.scaleSpacing(16)),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: Colors.white.withOpacity(0.2),
                          radius: _displaySize.scaleSpacing(22),
                          child: Icon(icon,
                              color: Colors.white,
                              size: _displaySize.scaleIconSize(22)),
                        ),
                        SizedBox(width: _displaySize.scaleSpacing(12)),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: _displaySize.scaleFontSize(18),
                                  fontWeight: FontWeight.w800,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (subtitle.isNotEmpty) ...[
                                SizedBox(height: _displaySize.scaleSpacing(4)),
                                Text(
                                  subtitle,
                                  style: TextStyle(
                                    color: Colors.white.withOpacity(0.9),
                                    fontSize: _displaySize.scaleFontSize(13),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        Container(
                          padding: EdgeInsets.symmetric(
                              horizontal: _displaySize.scaleSpacing(10),
                              vertical: _displaySize.scaleSpacing(6)),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(
                                _displaySize.scaleSpacing(12)),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: _displaySize.scaleFontSize(12),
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
        ),
      ),
    );
  }

  Widget _buildCuratedServiceCard(Service service) {
    final base = _getColorForType(service.type);
    final startColor = base;
    final endColor = _darken(base, 0.14);
    final icon = _getIconForType(service.type);
    final tag = _getBadgeForType(service.type);
    final title = service.name;
    final subtitle = service.description.isNotEmpty
        ? service.description
        : _getSubtitleForType(service.type);
    final hasImage = service.imageUrl.isNotEmpty;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openServiceDetail(service),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.13),
                blurRadius: 12,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Background: Image or Gradient - Full size
                Positioned.fill(
                  child: hasImage
                      ? CachedNetworkImage(
                          imageUrl: service.imageUrl,
                          width: double.infinity,
                          height: double.infinity,
                          fit: BoxFit.cover,
                          errorWidget: (context, url, error) {
                            // Fallback to gradient on error
                            return Container(
                              width: double.infinity,
                              height: double.infinity,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [startColor, endColor],
                                ),
                              ),
                            );
                          },
                        )
                      : Container(
                          width: double.infinity,
                          height: double.infinity,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [startColor, endColor],
                            ),
                          ),
                        ),
                ),
                // Dark overlay for text readability - only at top
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 100,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.7),
                        ],
                      ),
                    ),
                  ),
                ),
                // Content - positioned at top
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Padding(
                    padding: EdgeInsets.all(_displaySize.scaleSpacing(16)),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: Colors.white.withOpacity(0.2),
                          radius: _displaySize.scaleSpacing(22),
                          child: Icon(icon,
                              color: Colors.white,
                              size: _displaySize.scaleIconSize(22)),
                        ),
                        SizedBox(width: _displaySize.scaleSpacing(8)),
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: _displaySize.scaleFontSize(18),
                              fontWeight: FontWeight.w800,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openServiceDetail(Service service) async {
    // Guests were arriving at the menu without realising it was something you
    // could order from, so the first time each guest opens an orderable menu
    // we explain the three steps on the way in — while they are still asking
    // "what do I do here?" rather than after they have given up. Shown once
    // per check-in; the menu's "?" button brings it back on demand.
    if (service.allowOrder == 1 && !await StorageService.hasSeenOrderGuide()) {
      if (!mounted) return;
      await StorageService.markOrderGuideSeen();
      if (!mounted) return;
      await HowToOrderGuide.show(context);
    }
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ServiceDetailScreen(
          serviceId: service.id,
          serviceName: service.name,
        ),
      ),
    );
  }

  Widget _buildPremiumServiceCard(
    BuildContext context,
    String title,
    IconData icon,
    Color color, {
    int? serviceId,
    bool isOrderCard = false,
    String? subtitle,
    String? badge,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          if (isOrderCard) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => const OrdersScreen(),
              ),
            );
          } else if (serviceId != null) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ServiceDetailScreen(
                  serviceId: serviceId,
                  serviceName: title,
                ),
              ),
            );
          }
        },
        borderRadius: BorderRadius.circular(20),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.05),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
            border: isOrderCard
                ? Border.all(color: color.withOpacity(0.1), width: 2)
                : null,
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          color,
                          color.withOpacity(0.7),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: color.withOpacity(0.25),
                          blurRadius: 12,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Icon(icon,
                        color: Colors.white,
                        size: _displaySize.scaleIconSize(26)),
                  ),
                  if (badge != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        badge,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w700,
                          fontSize: _displaySize.scaleFontSize(12),
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: _displaySize.scaleSpacing(14)),
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: _displaySize.scaleFontSize(17),
                  color: const Color(0xFF1A1A2E),
                  letterSpacing: 0.3,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.grey[700],
                    height: 1.3,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStaticGrid() {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
        childAspectRatio: 0.85,
      ),
      itemCount: 5, // 4 static + 1 order
      itemBuilder: (context, index) {
        if (index == 4) {
          return _buildPremiumServiceCard(
            context,
            _localizationService.translate('my_orders'),
            Icons.shopping_bag,
            const Color(0xFF1A1A2E),
            isOrderCard: true,
            subtitle: _localizationService.translate('track_your_requests'),
            badge: _localizationService.translate('view'),
          );
        }

        final services = [
          {
            'name': 'Food',
            'icon': Icons.restaurant,
            'color': Colors.orange,
            'subtitle': 'Room dining & snacks',
            'badge': '30–40m'
          },
          {
            'name': 'Massage',
            'icon': Icons.spa,
            'color': Colors.purple,
            'subtitle': 'In-room or spa center',
            'badge': 'Book'
          },
          {
            'name': 'Laundry',
            'icon': Icons.local_laundry_service,
            'color': Colors.blue,
            'subtitle': 'Pickup in ~10 minutes',
            'badge': 'Pickup'
          },
          {
            'name': 'Cleaning',
            'icon': Icons.cleaning_services,
            'color': Colors.teal,
            'subtitle': 'Room refresh & turndown',
            'badge': 'Request'
          },
        ];
        final service = services[index];
        return _buildPremiumServiceCard(
          context,
          service['name'] as String,
          service['icon'] as IconData,
          service['color'] as Color,
          subtitle: service['subtitle'] as String?,
          badge: service['badge'] as String?,
        );
      },
    );
  }

  IconData _getIconForType(String type) {
    switch (type.toLowerCase()) {
      case 'food':
        return Icons.restaurant;
      case 'massage':
        return Icons.spa;
      case 'laundry':
        return Icons.local_laundry_service;
      case 'cleaning':
        return Icons.cleaning_services;
      default:
        return Icons.room_service;
    }
  }

  Color _getColorForType(String type) {
    switch (type.toLowerCase()) {
      case 'food':
        return const Color(0xFFFF6B35);
      case 'massage':
        return const Color(0xFF9B59B6);
      case 'laundry':
        return const Color(0xFF3498DB);
      case 'cleaning':
        return const Color(0xFF06A77D);
      default:
        return const Color(0xFF1A1A2E);
    }
  }

  String _getSubtitleForType(String type) {
    switch (type.toLowerCase()) {
      case 'food':
        return 'Room dining, snacks, beverages';
      case 'massage':
        return 'Spa bookings and in-room treatments';
      case 'laundry':
        return 'Pickup and return with care';
      case 'cleaning':
        return 'Request room refresh or turndown';
      default:
        return 'Tap to explore this service';
    }
  }

  String _getBadgeForType(String type) {
    switch (type.toLowerCase()) {
      case 'food':
        return '30–40m';
      case 'massage':
        return 'Book';
      case 'laundry':
        return 'Pickup';
      case 'cleaning':
        return 'Request';
      default:
        return 'View';
    }
  }

  Widget _buildBottomDock(BuildContext context) {
    return Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 18,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Row(
            children: [
              _buildDockButton(
                icon: Icons.phone,
                label: _localizationService.translate('call'),
                color: const Color(0xFFE63946),
                onTap: () => _showCallDialog(context),
              ),
              // Single Chat dock button. Tapping it opens a follow-up sheet
              // letting the guest pick Reception or Restaurant. Restaurant is
              // only enabled while they have an active order — keeps the home
              // dock at a consistent 3 icons regardless of order state.
              _buildDockButton(
                icon: Icons.chat_bubble_outline,
                label: _localizationService.translate('chat'),
                color: const Color(0xFF06A77D),
                onTap: () => _showChatTargetSheet(context),
              ),
              _buildDockButton(
                icon: Icons.shopping_bag_outlined,
                label: _localizationService.translate('orders'),
                color: const Color(0xFF0E3A6A),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const OrdersScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Bottom-sheet picker shown when the Chat dock button is tapped. Lets the
  // guest choose Reception (always available) or Restaurant (only enabled
  // when they have an active order; the backend gates it either way).
  void _showChatTargetSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final restaurantEnabled = _hasActiveOrder;
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Text(
                  _localizationService.translate('start_a_chat',
                      fallback: 'How can we help?'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1A1A2E),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _localizationService.translate('chat_target_subtitle',
                      fallback:
                          'Pick a team and we’ll message you back in a moment.'),
                  style: TextStyle(
                    fontSize: 14,
                    color: Colors.grey[600],
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 18),
                _buildChatTargetOption(
                  context: sheetContext,
                  icon: Icons.support_agent,
                  accent: const Color(0xFF06A77D),
                  title: _localizationService.translate('reception',
                      fallback: 'Reception'),
                  subtitle: _localizationService.translate('reception_subtitle',
                      fallback: 'Front desk — rooms, requests, general help'),
                  enabled: true,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) =>
                            const ChatScreen(target: 'reception'),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                _buildChatTargetOption(
                  context: sheetContext,
                  icon: Icons.restaurant_menu,
                  accent: const Color(0xFFE07A23),
                  title: _localizationService.translate('restaurant',
                      fallback: 'Restaurant'),
                  subtitle: restaurantEnabled
                      ? _localizationService.translate(
                          'restaurant_subtitle_active',
                          fallback: 'Kitchen team — questions about your order')
                      : _localizationService.translate(
                          'restaurant_subtitle_locked',
                          fallback:
                              'Available after you place an order'),
                  enabled: restaurantEnabled,
                  onTap: restaurantEnabled
                      ? () {
                          Navigator.pop(sheetContext);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) =>
                                  const ChatScreen(target: 'restaurant'),
                            ),
                          );
                        }
                      : null,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildChatTargetOption({
    required BuildContext context,
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    required bool enabled,
    required VoidCallback? onTap,
  }) {
    final disabled = !enabled;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          decoration: BoxDecoration(
            color: disabled ? const Color(0xFFF3F4F6) : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: disabled
                  ? const Color(0xFFE5E7EB)
                  : accent.withOpacity(0.30),
              width: 1.2,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: disabled
                      ? const Color(0xFFE5E7EB)
                      : accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon,
                    color: disabled ? Colors.grey[500] : accent, size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: disabled
                                ? Colors.grey[600]
                                : const Color(0xFF1A1A2E),
                          ),
                        ),
                        if (disabled) ...[
                          const SizedBox(width: 8),
                          Icon(Icons.lock_outline,
                              size: 14, color: Colors.grey[500]),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (!disabled)
                Icon(Icons.chevron_right_rounded,
                    color: accent.withOpacity(0.7), size: 22),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDockButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 24),
              const SizedBox(height: 6),
              Text(
                label,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1A1A2E),
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFacilityListCard(Facility facility) {
    final List<String> images = <String>[];
    if (facility.imageUrls.isNotEmpty) {
      images.addAll(facility.imageUrls.where((url) => url.isNotEmpty));
    }
    if (images.isEmpty && facility.imageUrl.isNotEmpty) {
      images.add(facility.imageUrl);
    }

    final hoursText =
        '${facility.openingTime ?? '--'} - ${facility.closingTime ?? '--'}';
    final hasHours = facility.openingTime != null &&
        facility.openingTime!.isNotEmpty &&
        facility.closingTime != null &&
        facility.closingTime!.isNotEmpty;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
      child: InkWell(
        borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
        onTap: () => _showFacilityDetails(facility),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
          child: Container(
            height: _displaySize.scaleSpacing(140),
            decoration: BoxDecoration(
              borderRadius:
                  BorderRadius.circular(_displaySize.scaleSpacing(18)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.08),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Background Image - Full size
                images.isEmpty
                    ? Container(
                        color: const Color(0xFFF5F5F5),
                        child: _buildFacilityIcon(facility.name),
                      )
                    : CachedNetworkImage(
                        imageUrl: images[0],
                        width: double.infinity,
                        height: double.infinity,
                        fit: BoxFit.cover,
                        errorWidget: (context, url, error) => Container(
                          width: double.infinity,
                          height: double.infinity,
                          color: const Color(0xFFF5F5F5),
                          child: _buildFacilityIcon(facility.name),
                        ),
                      ),
                // Dark overlay for text readability - only at top
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 100,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.7),
                        ],
                      ),
                    ),
                  ),
                ),
                // Label - positioned at top
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Padding(
                    padding: EdgeInsets.all(_displaySize.scaleSpacing(16)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                facility.name,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: _displaySize.scaleFontSize(18),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Icon(Icons.arrow_forward_ios,
                                size: _displaySize.scaleIconSize(18),
                                color: Colors.white70),
                          ],
                        ),
                        if (hasHours) ...[
                          SizedBox(height: _displaySize.scaleSpacing(6)),
                          Row(
                            children: [
                              Icon(
                                Icons.access_time,
                                size: _displaySize.scaleIconSize(14),
                                color: Colors.white70,
                              ),
                              SizedBox(width: _displaySize.scaleSpacing(6)),
                              Expanded(
                                child: Text(
                                  hoursText,
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: _displaySize.scaleFontSize(13),
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFacilityCard(Facility facility, {double? width}) {
    // Collect all images from imageUrls and fallback to imageUrl
    final List<String> images = <String>[];
    if (facility.imageUrls.isNotEmpty) {
      images.addAll(facility.imageUrls.where((url) => url.isNotEmpty));
    }
    // Fallback to single imageUrl if no imageUrls
    if (images.isEmpty && facility.imageUrl.isNotEmpty) {
      images.add(facility.imageUrl);
    }

    final effectiveWidth = width ?? 280;
    final hoursText =
        '${facility.openingTime ?? '--'} - ${facility.closingTime ?? '--'}';
    final hasHours = facility.openingTime != null &&
        facility.openingTime!.isNotEmpty &&
        facility.closingTime != null &&
        facility.closingTime!.isNotEmpty;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(20)),
      child: InkWell(
        borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(20)),
        onTap: () => _showFacilityDetails(facility),
        child: Ink(
          width: effectiveWidth,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(20)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(20)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Background Image - Full size
                images.isEmpty
                    ? Container(
                        color: const Color(0xFFF5F5F5),
                        child: _buildFacilityIcon(facility.name),
                      )
                    : images.length == 1
                        ? CachedNetworkImage(
                            imageUrl: images[0],
                            width: double.infinity,
                            height: double.infinity,
                            fit: BoxFit.cover,
                            errorWidget: (context, url, error) =>
                                Container(
                              width: double.infinity,
                              height: double.infinity,
                              color: const Color(0xFFF5F5F5),
                              child: _buildFacilityIcon(facility.name),
                            ),
                          )
                        : SizedBox.expand(
                            child: _buildImageSlider(images, facility.name,
                                height: 1000),
                          ),
                // Dark overlay for text readability - only at top
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 120,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.7),
                        ],
                      ),
                    ),
                  ),
                ),
                // Label - positioned at top
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Padding(
                    padding: EdgeInsets.all(_displaySize.scaleSpacing(16)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          facility.name,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: _displaySize.scaleFontSize(18),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (hasHours) ...[
                          SizedBox(height: _displaySize.scaleSpacing(6)),
                          Row(
                            children: [
                              Icon(
                                Icons.access_time,
                                size: _displaySize.scaleIconSize(14),
                                color: Colors.white70,
                              ),
                              SizedBox(width: _displaySize.scaleSpacing(6)),
                              Expanded(
                                child: Text(
                                  hoursText,
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: _displaySize.scaleFontSize(13),
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showFacilityDetails(Facility facility) {
    // Collect all images from imageUrls and fallback to imageUrl
    final List<String> images = <String>[];
    if (facility.imageUrls.isNotEmpty) {
      images.addAll(facility.imageUrls.where((url) => url.isNotEmpty));
    }
    // Fallback to single imageUrl if no imageUrls
    if (images.isEmpty && facility.imageUrl.isNotEmpty) {
      images.add(facility.imageUrl);
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.78,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(28),
            topRight: Radius.circular(28),
          ),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12),
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.arrow_back,
                        color: const Color(0xFF1A1A2E),
                        size: _displaySize.scaleIconSize(24)),
                  ),
                  Expanded(
                    child: Text(
                      facility.name,
                      style: TextStyle(
                        fontSize: _displaySize.scaleFontSize(20),
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF1A1A2E),
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  SizedBox(
                      width: _displaySize
                          .scaleSpacing(48)), // Balance the back button
                ],
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                height: 220,
                width: double.infinity,
                child: images.isEmpty
                    ? _buildFacilityIcon(facility.name)
                    : images.length == 1
                        ? CachedNetworkImage(
                            imageUrl: images[0],
                            fit: BoxFit.cover,
                            errorWidget: (context, url, error) =>
                                _buildFacilityIcon(facility.name),
                          )
                        : _buildImageSlider(images, facility.name, height: 300),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (facility.openingTime != null &&
                        facility.openingTime!.isNotEmpty &&
                        facility.closingTime != null &&
                        facility.closingTime!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF5F7FB),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.access_time,
                                color: const Color(0xFF0E3A6A),
                                size: _displaySize.scaleIconSize(20)),
                            SizedBox(width: _displaySize.scaleSpacing(10)),
                            Expanded(
                              child: Text(
                                '${facility.openingTime} - ${facility.closingTime}',
                                style: TextStyle(
                                  color: const Color(0xFF1A1A2E),
                                  fontWeight: FontWeight.w700,
                                  fontSize: _displaySize.scaleFontSize(16),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (facility.description != null &&
                        facility.description!.trim().isNotEmpty) ...[
                      SizedBox(height: _displaySize.scaleSpacing(14)),
                      Text(
                        facility.description!,
                        style: TextStyle(
                          color: const Color(0xFF374151),
                          fontSize: _displaySize.scaleFontSize(14),
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageSlider(List<String> images, String facilityName,
      {double? height}) {
    return _FacilityImageSlider(
      images: images,
      facilityName: facilityName,
      buildIcon: _buildFacilityIcon,
      height: height ?? 120,
    );
  }

  Widget _buildPOISection() {
    // Show POI menu if POI image is set in hotel settings
    // The image can be set even if no POIs exist yet
    if (_poiImage != null && _poiImage!.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.only(bottom: _displaySize.scaleSpacing(16)),
        child: _buildPOIMenuCard(),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildPOIMenuCard() {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
      child: InkWell(
        borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const POIListScreen(),
            ),
          );
        },
        child: Container(
          height: _displaySize.scaleSpacing(140),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.13),
                blurRadius: 12,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Background Image
                if (_poiImage != null && _poiImage!.isNotEmpty)
                  CachedNetworkImage(
                    imageUrl: _poiImage!,
                    fit: BoxFit.cover,
                    errorWidget: (context, url, error) =>
                        _buildPOIDefaultBackground(),
                  )
                else
                  _buildPOIDefaultBackground(),
                // Dark overlay for text readability
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: _displaySize.scaleSpacing(100),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.7),
                        ],
                      ),
                    ),
                  ),
                ),
                // Content
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Padding(
                    padding: EdgeInsets.all(_displaySize.scaleSpacing(16)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                _localizationService
                                    .translate('points_of_interest'),
                                style: TextStyle(
                                  fontSize: _displaySize.scaleFontSize(20),
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black.withOpacity(0.5),
                                      offset: const Offset(0, 1),
                                      blurRadius: 3,
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              color: Colors.white,
                              size: _displaySize.scaleIconSize(24),
                            ),
                          ],
                        ),
                        SizedBox(height: _displaySize.scaleSpacing(4)),
                        Text(
                          _localizationService.translate('poi_description'),
                          style: TextStyle(
                            fontSize: _displaySize.scaleFontSize(13),
                            color: Colors.white.withOpacity(0.9),
                            shadows: [
                              Shadow(
                                color: Colors.black.withOpacity(0.5),
                                offset: const Offset(0, 1),
                                blurRadius: 3,
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPOIDefaultBackground() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF008491),
            const Color(0xFF006a76),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.map,
          size: _displaySize.scaleIconSize(48),
          color: Colors.white.withOpacity(0.8),
        ),
      ),
    );
  }

  Widget _buildFacilityIcon(String name) {
    IconData icon;
    Color color;

    switch (name.toLowerCase()) {
      case 'gym':
        icon = Icons.fitness_center;
        color = const Color(0xFFFF6B35);
        break;
      case 'pool':
        icon = Icons.pool;
        color = const Color(0xFF15C2D5);
        break;
      case 'spa':
        icon = Icons.spa;
        color = const Color(0xFF9B59B6);
        break;
      case 'restaurant':
        icon = Icons.restaurant;
        color = const Color(0xFFFFB347);
        break;
      case 'bar':
        icon = Icons.local_bar;
        color = const Color(0xFFE63946);
        break;
      default:
        icon = Icons.room_service;
        color = Colors.white70;
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color,
            color.withOpacity(0.7),
          ],
        ),
      ),
      child: Center(
        child: Icon(icon,
            color: Colors.white, size: _displaySize.scaleIconSize(32)),
      ),
    );
  }

  Future<void> _launchMiitelCall(String extension) async {
    // Format:
    // - Room Call: miitel:// (no extension)
    // - With extension: miitel://000, miitel://002, etc.
    // Test URL: miitel://02150913400
    final uri = extension.isEmpty
        ? Uri.parse('miitel://')
        : Uri.parse('miitel://$extension');
    debugPrint('Attempting to launch Miitel deeplink: ${uri.toString()}');

    try {
      // Try to launch directly without checking canLaunchUrl first
      // canLaunchUrl often returns false for custom schemes even when app is installed
      // Use externalApplication mode to ensure it opens in the Miitel app
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );

      debugPrint('Miitel launch result: $launched');

      if (launched) {
        debugPrint(
            'Miitel app opened successfully. User can return via recent apps or back button.');
      }

      // Note: launchUrl may return false even when app opens successfully on some Android versions
      // So we don't show error if it returns false - only if it throws an exception
    } on PlatformException catch (e) {
      // Handle platform-specific exceptions (e.g., app not found)
      debugPrint('Miitel launch PlatformException: ${e.message}');
      debugPrint('Error code: ${e.code}');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '${_localizationService.translate('miitel_app_not_found')}\n${_localizationService.translate('error')}: ${e.message ?? e.code}'),
            backgroundColor: const Color(0xFFE63946),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      // Handle any other exceptions during launch
      debugPrint('Miitel launch error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '${_localizationService.translate('unable_to_open_miitel')}\n${_localizationService.translate('error')}: $e'),
            backgroundColor: const Color(0xFFE63946),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    }
  }

  // Same layout language as _showChatTargetSheet — a rounded bottom sheet
  // with title, subtitle, and one option-card per call destination. Replaces
  // the older AlertDialog so both dock buttons (Call / Chat) feel cohesive.
  void _showCallDialog(BuildContext context) {
    final extensions = _callExtensions ?? const [];
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Text(
                  _localizationService.translate('make_a_call',
                      fallback: 'How can we help?'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1A1A2E),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _localizationService.translate('choose_department_to_call',
                      fallback:
                          'Tap who you’d like to speak with and we’ll connect you right away.'),
                  style: TextStyle(
                    fontSize: 14,
                    color: Colors.grey[600],
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 18),
                // Each configured extension is one option card. If the hotel
                // hasn't configured any, fall back to a single Room Call entry
                // so the action remains accessible.
                // Align the in-sheet accent with the red phone icon on the
                // home dock so tapping Call → sheet feels like one continuous
                // surface instead of switching colour worlds.
                if (extensions.isEmpty)
                  _buildCallTargetOption(
                    context: sheetContext,
                    icon: Icons.support_agent,
                    accent: const Color(0xFFE63946),
                    title: _localizationService.translate('room_call',
                        fallback: 'Front desk'),
                    subtitle: _localizationService.translate('call_from_room',
                        fallback:
                            'Our team is on the line whenever you need us.'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _launchMiitelCall('');
                    },
                  )
                else
                  ...List.generate(extensions.length, (index) {
                    final ext = extensions[index];
                    final hasCustomSubtitle = ext.subtitle.trim().isNotEmpty;
                    return Padding(
                      padding: EdgeInsets.only(top: index == 0 ? 0 : 12),
                      child: _buildCallTargetOption(
                        context: sheetContext,
                        icon: _defaultCallIcon,
                        accent: const Color(0xFFE63946),
                        title: ext.title,
                        // Prefer the hotel's own subtitle; if blank, fall back
                        // to friendly copy rather than a raw extension number
                        // which read like a directory listing.
                        subtitle: hasCustomSubtitle
                            ? ext.subtitle
                            : _localizationService.translate(
                                'call_direct_line_fallback',
                                fallback: 'We’ll connect you in a moment.'),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _launchMiitelCall(ext.extension);
                        },
                      ),
                    );
                  }),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCallTargetOption({
    required BuildContext context,
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: accent.withOpacity(0.30),
              width: 1.2,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1A1A2E),
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey[600],
                          height: 1.3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  color: accent.withOpacity(0.7), size: 22),
            ],
          ),
        ),
      ),
    );
  }

}

class _FacilityImageSlider extends StatefulWidget {
  final List<String> images;
  final String facilityName;
  final Widget Function(String) buildIcon;
  final double height;

  const _FacilityImageSlider({
    required this.images,
    required this.facilityName,
    required this.buildIcon,
    this.height = 120,
  });

  @override
  State<_FacilityImageSlider> createState() => _FacilityImageSliderState();
}

class _FacilityImageSliderState extends State<_FacilityImageSlider> {
  late PageController _pageController;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        PageView.builder(
          controller: _pageController,
          itemCount: widget.images.length,
          onPageChanged: (index) {
            setState(() {
              _currentIndex = index;
            });
          },
          itemBuilder: (context, index) {
            return CachedNetworkImage(
              imageUrl: widget.images[index],
              width: double.infinity,
              height: widget.height,
              fit: BoxFit.cover,
              errorWidget: (context, url, error) => Container(
                width: double.infinity,
                height: widget.height,
                color: const Color(0xFFF5F5F5),
                child: widget.buildIcon(widget.facilityName),
              ),
            );
          },
        ),
        // Page indicators
        if (widget.images.length > 1)
          Positioned(
            bottom: 8,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                widget.images.length,
                (index) => Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  width: _currentIndex == index ? 20 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: _currentIndex == index
                        ? Colors.white
                        : Colors.white.withOpacity(0.5),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
