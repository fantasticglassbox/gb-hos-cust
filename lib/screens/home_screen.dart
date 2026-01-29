import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/notification_service.dart';
import 'package:gb_hos_cust/utils/idle_detector.dart';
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
  static const int _curatedServicesMax = 3;

  // Default icon and color for call extensions
  static const IconData _defaultCallIcon = Icons.phone;
  static const Color _defaultCallColor = Color(0xFF4A90E2);

  // Display size helper for accessibility
  final _displaySize = DisplaySizeHelper();
  bool _displaySizeLoaded = false;

  // Localization service
  final _localizationService = LocalizationService();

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
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _orderStatusSubscription?.cancel();
    _checkInSubscription?.cancel();
    _checkOutSubscription?.cancel();
    _notificationTimer?.cancel();
    _audioPlayer.dispose();
    super.dispose();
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

    return IdleDetector(
      timeout: const Duration(minutes: 1),
      child: Scaffold(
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
      ),
    );
  }

  Widget _buildHero(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0C1D36), Color(0xFF0E3A6A)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _buildRoomChip(),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildLanguageSelector(),
                  const SizedBox(width: 12),
                  _buildHotelLogo(),
                ],
              ),
            ],
          ),
        ),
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

  Widget _buildRoomChip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.16),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.hotel, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Text(
            _roomNumber != null
                ? _localizationService
                    .translate('room_number', params: {'number': _roomNumber!})
                : _localizationService.translate('room_unknown'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHotelLogo() {
    final hasImage = (_hotel?.imageUrl ?? '').isNotEmpty;
    final name = _hotel?.name ?? 'Hotel';
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        color: Colors.white.withOpacity(0.1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [Color(0xFF15C2D5), Color(0xFF0E3A6A)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: ClipOval(
                child: hasImage
                    ? CachedNetworkImage(
                        imageUrl: _hotel!.imageUrl!,
                        fit: BoxFit.cover,
                        errorWidget: (context, url, error) =>
                            _buildLogoFallback(name),
                      )
                    : _buildLogoFallback(name),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              name,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
          ],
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

  Widget _buildLanguageSelector() {
    final currentLang = _localizationService.currentLanguage;
    String displayText;
    switch (currentLang) {
      case 'ID':
        displayText = 'ID';
        break;
      case 'ZH':
        displayText = '中文';
        break;
      default:
        displayText = 'EN';
    }

    return GestureDetector(
      onTap: () => _showLanguageDialog(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.16),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withOpacity(0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.language, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Text(
              displayText,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
          ],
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
            final curated = services.take(_curatedServicesMax).toList();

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

  void _openServiceDetail(Service service) {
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
              _buildDockButton(
                icon: Icons.chat_bubble_outline,
                label: _localizationService.translate('chat'),
                color: const Color(0xFF06A77D),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ChatScreen(),
                    ),
                  );
                },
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

  void _showCallDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Row(
          children: [
            Icon(Icons.phone,
                color: const Color(0xFFE63946),
                size: _displaySize.scaleIconSize(28)),
            SizedBox(width: _displaySize.scaleSpacing(12)),
            Text(
              _localizationService.translate('make_a_call'),
              style: TextStyle(
                fontSize: _displaySize.scaleFontSize(22),
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _localizationService.translate('choose_department_to_call'),
              style: TextStyle(fontSize: _displaySize.scaleFontSize(16)),
            ),
            SizedBox(height: _displaySize.scaleSpacing(20)),
            if (_callExtensions != null && _callExtensions!.isNotEmpty)
              ...(_callExtensions!.asMap().entries.map((entry) {
                final index = entry.key;
                final extension = entry.value;
                return Column(
                  children: [
                    if (index > 0)
                      SizedBox(height: _displaySize.scaleSpacing(12)),
                    _buildCallOption(
                      context,
                      icon: _defaultCallIcon,
                      title: extension.title,
                      subtitle: extension.subtitle,
                      extension: extension.extension,
                      color: _defaultCallColor,
                    ),
                  ],
                );
              }).toList())
            else
              // Fallback to default options if no extensions configured
              Column(
                children: [
                  _buildCallOption(
                    context,
                    icon: _defaultCallIcon,
                    title: _localizationService.translate('room_call'),
                    subtitle: _localizationService.translate('call_from_room'),
                    extension: '',
                    color: _defaultCallColor,
                  ),
                ],
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              _localizationService.translate('cancel'),
              style: const TextStyle(color: Colors.grey),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCallOption(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String extension,
    required Color color,
  }) {
    return InkWell(
      onTap: () {
        Navigator.pop(context);
        _launchMiitelCall(extension);
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: color.withOpacity(0.3),
            width: 1.5,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey[600],
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios,
              size: 16,
              color: color,
            ),
          ],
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
