import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:intl/intl.dart';
import 'package:cached_network_image/cached_network_image.dart';

class ServiceDetailScreen extends StatefulWidget {
  final int serviceId;
  final String serviceName;

  const ServiceDetailScreen({
    super.key,
    required this.serviceId,
    required this.serviceName,
  });

  @override
  State<ServiceDetailScreen> createState() => _ServiceDetailScreenState();
}

class _ServiceDetailScreenState extends State<ServiceDetailScreen> {
  late Future<Service> _serviceFuture;
  final Map<int, CartItem> _cart = {}; // itemId -> CartItem
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  int _selectedCategoryIndex = 0;
  bool _isGridView = false;
  String _searchQuery = '';
  final _localizationService = LocalizationService();

  @override
  void initState() {
    super.initState();
    _serviceFuture = ApiService.getService(widget.serviceId);
    _loadDefaultLayout();
    _loadLocalization();
    _loadCart();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text;
      });
    });
  }

  Future<void> _loadCart() async {
    try {
      final cartData = await StorageService.loadCart(widget.serviceId);
      if (cartData != null && mounted) {
        // Load service data first to match items
        final service = await _serviceFuture;
        if (service != null && mounted) {
          setState(() {
            _cart.clear();
            // Reconstruct cart items from stored data
            cartData.forEach((itemIdStr, itemData) {
              final itemId = int.tryParse(itemIdStr);
              if (itemId != null) {
                // Find the menu item in the current service
                MenuItem? menuItem;
                for (var category in service.categories) {
                  for (var item in category.items) {
                    if (item.id == itemId) {
                      menuItem = item;
                      break;
                    }
                  }
                  if (menuItem != null) break;
                }

                if (menuItem != null && itemData is Map) {
                  final quantity = itemData['quantity'] as int? ?? 1;
                  final modifiersData =
                      itemData['selectedModifiers'] as Map? ?? {};
                  final selectedModifiers = <int, int>{};

                  modifiersData.forEach((modIdStr, optId) {
                    final modId = int.tryParse(modIdStr.toString());
                    final optIdInt =
                        optId is int ? optId : int.tryParse(optId.toString());
                    if (modId != null && optIdInt != null) {
                      selectedModifiers[modId] = optIdInt;
                    }
                  });

                  _cart[itemId] = CartItem(
                    item: menuItem,
                    quantity: quantity,
                    selectedModifiers: selectedModifiers,
                  );
                }
              }
            });
          });
        }
      }
    } catch (e) {
      debugPrint('Error loading cart: $e');
    }
  }

  Future<void> _saveCart() async {
    try {
      // Convert cart to serializable format
      final cartData = <String, dynamic>{};
      _cart.forEach((itemId, cartItem) {
        final modifiersMap = <String, int>{};
        cartItem.selectedModifiers.forEach((modId, optId) {
          modifiersMap[modId.toString()] = optId;
        });

        cartData[itemId.toString()] = {
          'quantity': cartItem.quantity,
          'selectedModifiers': modifiersMap,
        };
      });

      await StorageService.saveCart(widget.serviceId, cartData);
    } catch (e) {
      debugPrint('Error saving cart: $e');
    }
  }

  Future<void> _loadLocalization() async {
    await _localizationService.loadLocalization();
    await _localizationService.loadLanguagePreference();
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadDefaultLayout() async {
    final layout = await StorageService.getDefaultLayout();
    setState(() {
      _isGridView = layout == 'grid';
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _addToCart(MenuItem item, Map<int, int> selectedModifiers) {
    setState(() {
      if (_cart.containsKey(item.id)) {
        _cart[item.id]!.quantity++;
      } else {
        _cart[item.id] = CartItem(
          item: item,
          quantity: 1,
          selectedModifiers: selectedModifiers,
        );
      }
    });
    _saveCart(); // Save cart to local storage

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.white),
            const SizedBox(width: 12),
            Expanded(
                child: Text(_localizationService.translate('item_added_to_cart',
                    params: {'name': item.name}))),
          ],
        ),
        backgroundColor: const Color(0xFF06A77D),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 100),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  void _removeFromCart(int itemId) {
    setState(() {
      if (_cart.containsKey(itemId)) {
        if (_cart[itemId]!.quantity > 1) {
          _cart[itemId]!.quantity--;
        } else {
          _cart.remove(itemId);
        }
      }
    });
    _saveCart(); // Save cart to local storage
  }

  double _calculateTotal() {
    double total = 0;
    _cart.forEach((itemId, cartItem) {
      double itemTotal = cartItem.item.price * cartItem.quantity;
      cartItem.selectedModifiers.forEach((modifierId, optionId) {
        for (var modifier in cartItem.item.modifiers) {
          if (modifier.id == modifierId) {
            for (var option in modifier.options) {
              if (option.id == optionId) {
                itemTotal += option.priceDelta * cartItem.quantity;
                break;
              }
            }
            break;
          }
        }
      });
      total += itemTotal;
    });
    return total;
  }

  int _getTotalItems() {
    return _cart.values.fold(0, (sum, item) => sum + item.quantity);
  }

  String _formatPrice(double price) {
    return NumberFormat.currency(
      locale: 'id_ID',
      symbol: 'Rp ',
      decimalDigits: 0,
    ).format(price);
  }

  Future<void> _placeOrder() async {
    if (_cart.isEmpty) return;

    try {
      double totalAmount = _calculateTotal();
      List<Map<String, dynamic>> orderItems = [];
      for (var cartItem in _cart.values) {
        List<int> modifierOptionIds = [];
        cartItem.selectedModifiers.forEach((modifierId, optionId) {
          modifierOptionIds.add(optionId);
        });

        orderItems.add({
          'service_id': widget.serviceId,
          'menu_item_id': cartItem.item.id,
          'quantity': cartItem.quantity,
          'price': cartItem.item.price,
          'notes': 'Mobile App Order',
          'modifier_option_ids': modifierOptionIds,
        });
      }

      await ApiService.createOrderBatch(
        totalAmount: totalAmount,
        items: orderItems,
      );

      if (mounted) {
        setState(() {
          _cart.clear();
        });
        await StorageService.clearCart(
            widget.serviceId); // Clear cart from storage

        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Column(
              children: [
                const Icon(Icons.check_circle_outline,
                    color: Color(0xFF06A77D), size: 60),
                const SizedBox(height: 16),
                Text(_localizationService.translate('order_placed'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
            content: Text(
              _localizationService.translate('order_sent_message'),
              textAlign: TextAlign.center,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_localizationService.translate('ok'),
                    style: const TextStyle(color: Color(0xFF06A77D))),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        // Show full error details in a dialog for debugging
        final errorMessage = e.toString().replaceFirst('Exception: ', '');

        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Row(
              children: [
                const Icon(Icons.error_outline,
                    color: Color(0xFFE63946), size: 28),
                const SizedBox(width: 12),
                Text(_localizationService.translate('order_failed'),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 18)),
              ],
            ),
            content: SizedBox(
              width: double.maxFinite,
              height: 300,
              child: SingleChildScrollView(
                child: SelectableText(
                  errorMessage,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_localizationService.translate('close'),
                    style: const TextStyle(color: Color(0xFF06A77D))),
              ),
            ],
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF2F4F8),
      body: FutureBuilder<Service>(
        future: _serviceFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(color: Color(0xFF06A77D)),
            );
          } else if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.error_outline, size: 64, color: Colors.red[300]),
                  const SizedBox(height: 16),
                  Text(
                    _localizationService.translate('unable_to_load_service'),
                    style: const TextStyle(
                        color: Color(0xFF1A1A2E),
                        fontSize: 18,
                        fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _localizationService.translate('check_connection_retry'),
                    style: TextStyle(color: Colors.grey[600], fontSize: 14),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () {
                      setState(() {
                        _serviceFuture =
                            ApiService.getService(widget.serviceId);
                      });
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF06A77D),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(_localizationService.translate('retry')),
                  )
                ],
              ),
            );
          } else if (!snapshot.hasData) {
            return Center(
                child:
                    Text(_localizationService.translate('service_not_found')));
          }

          final service = snapshot.data!;
          final displayedItems = _getDisplayedItems(service);

          return Stack(
            children: [
              CustomScrollView(
                controller: _scrollController,
                slivers: [
                  _buildSliverAppBar(service),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                      child: Column(
                        children: [
                          _buildSearchAndToggle(),
                          const SizedBox(height: 16),
                          if (_searchQuery.isEmpty &&
                              service.categories.isNotEmpty)
                            _buildCategories(service),
                        ],
                      ),
                    ),
                  ),
                  if (displayedItems.isEmpty)
                    SliverFillRemaining(
                      child: Center(
                        child: Text(
                            _localizationService.translate('no_items_found'),
                            style: const TextStyle(color: Colors.grey)),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                      sliver: _isGridView
                          ? FutureBuilder<int>(
                              future: StorageService.getNoItemSection(),
                              builder: (context, snapshot) {
                                final crossAxisCount = snapshot.data ?? 2;
                                return SliverGrid(
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: crossAxisCount,
                                    mainAxisSpacing: 16,
                                    crossAxisSpacing: 16,
                                    childAspectRatio: 0.75,
                                  ),
                                  delegate: SliverChildBuilderDelegate(
                                    (context, index) => _buildMenuItemCard(
                                        displayedItems[index],
                                        isGrid: true),
                                    childCount: displayedItems.length,
                                  ),
                                );
                              },
                            )
                          : SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, index) => Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: _buildMenuItemCard(
                                      displayedItems[index],
                                      isGrid: false),
                                ),
                                childCount: displayedItems.length,
                              ),
                            ),
                    ),
                ],
              ),
              if (_cart.isNotEmpty)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 24,
                  child: _buildFloatingCartBar(),
                ),
            ],
          );
        },
      ),
    );
  }

  List<MenuItem> _getDisplayedItems(Service service) {
    List<MenuItem> items = [];
    if (_searchQuery.isNotEmpty) {
      // Global search
      for (var cat in service.categories) {
        items.addAll(cat.items);
      }
      return items.where((item) {
        return item.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
            item.description.toLowerCase().contains(_searchQuery.toLowerCase());
      }).toList();
    } else {
      // Category filter
      if (service.categories.isNotEmpty &&
          _selectedCategoryIndex < service.categories.length) {
        return service.categories[_selectedCategoryIndex].items;
      }
      return [];
    }
  }

  Widget _buildSearchAndToggle() {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 48,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.03),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: _localizationService.translate('search_menu'),
                prefixIcon: const Icon(Icons.search, color: Colors.grey),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Container(
          height: 48,
          width: 48,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.03),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: IconButton(
            icon: Icon(
              _isGridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
              color: const Color(0xFF1A1A2E),
            ),
            onPressed: () {
              setState(() {
                _isGridView = !_isGridView;
              });
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCategories(Service service) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: service.categories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final isSelected = _selectedCategoryIndex == index;
          return GestureDetector(
            onTap: () => setState(() => _selectedCategoryIndex = index),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                color: isSelected ? const Color(0xFF06A77D) : Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: isSelected
                    ? [
                        BoxShadow(
                          color: const Color(0xFF06A77D).withOpacity(0.3),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        )
                      ]
                    : [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.03),
                          blurRadius: 4,
                          offset: const Offset(0, 2),
                        )
                      ],
              ),
              child: Center(
                child: Text(
                  service.categories[index].name,
                  style: TextStyle(
                    color: isSelected ? Colors.white : const Color(0xFF1A1A2E),
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSliverAppBar(Service service) {
    return SliverAppBar(
      expandedHeight: 200.0,
      floating: false,
      pinned: true,
      backgroundColor: const Color(0xFF1A1A2E),
      elevation: 0,
      stretch: true,
      leading: Container(
        margin: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.3),
          shape: BoxShape.circle,
        ),
        child: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      flexibleSpace: FlexibleSpaceBar(
        stretchModes: const [
          StretchMode.zoomBackground,
          StretchMode.blurBackground
        ],
        title: Text(
          service.name,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 18,
            shadows: [Shadow(color: Colors.black45, blurRadius: 10)],
          ),
        ),
        background: Stack(
          fit: StackFit.expand,
          children: [
            service.imageUrl.isNotEmpty
                ? CachedNetworkImage(
                    imageUrl: service.imageUrl,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => _buildPlaceholderBackground(),
                  )
                : _buildPlaceholderBackground(),
            Container(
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
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholderBackground() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2C3E50), Color(0xFF06A77D)],
        ),
      ),
      child: const Center(
        child: Icon(Icons.room_service, size: 80, color: Colors.white24),
      ),
    );
  }

  Widget _buildMenuItemCard(MenuItem item, {required bool isGrid}) {
    final cartItem = _cart[item.id];
    final quantity = cartItem?.quantity ?? 0;

    return GestureDetector(
      onTap: () => _showItemDetail(item),
      child: Container(
        height: isGrid ? null : 110,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: isGrid
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        Container(
                          width: double.infinity,
                          decoration: const BoxDecoration(
                            borderRadius:
                                BorderRadius.vertical(top: Radius.circular(16)),
                            color: Color(0xFFF8F9FA),
                          ),
                          child: ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(16)),
                            child: item.imageUrl.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: item.imageUrl,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, __, ___) => const Icon(
                                        Icons.restaurant,
                                        color: Colors.grey),
                                  )
                                : const Icon(Icons.restaurant,
                                    color: Colors.grey, size: 40),
                          ),
                        ),
                        if (quantity > 0)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFF06A77D),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${quantity}x',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Color(0xFF1A1A2E),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _formatPrice(item.price),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF06A77D),
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  Container(
                    width: 110,
                    height: 110,
                    decoration: const BoxDecoration(
                      borderRadius:
                          BorderRadius.horizontal(left: Radius.circular(16)),
                      color: Color(0xFFF8F9FA),
                    ),
                    child: ClipRRect(
                      borderRadius: const BorderRadius.horizontal(
                          left: Radius.circular(16)),
                      child: item.imageUrl.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: item.imageUrl,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => const Icon(
                                  Icons.restaurant,
                                  color: Colors.grey),
                            )
                          : const Icon(Icons.restaurant,
                              color: Colors.grey, size: 30),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  color: Color(0xFF1A1A2E),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item.description,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey[600],
                                  height: 1.2,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _formatPrice(item.price),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF06A77D),
                                  fontSize: 14,
                                ),
                              ),
                              if (quantity > 0)
                                Container(
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF06A77D),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    children: [
                                      Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          onTap: () => _removeFromCart(item.id),
                                          borderRadius:
                                              const BorderRadius.horizontal(
                                                  left: Radius.circular(16)),
                                          child: const Padding(
                                            padding: EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 4),
                                            child: Icon(Icons.remove,
                                                color: Colors.white, size: 16),
                                          ),
                                        ),
                                      ),
                                      Text(
                                        '$quantity',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                      Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          onTap: () => _addToCart(item, {}),
                                          borderRadius:
                                              const BorderRadius.horizontal(
                                                  right: Radius.circular(16)),
                                          child: const Padding(
                                            padding: EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 4),
                                            child: Icon(Icons.add,
                                                color: Colors.white, size: 16),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () => _showItemDetail(item),
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1A1A2E),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        _localizationService.translate('add'),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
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
    );
  }

  Widget _buildFloatingCartBar() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A2E).withOpacity(0.9),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.2),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '${_getTotalItems()}',
                  style: const TextStyle(
                    color: Color(0xFF06A77D),
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _localizationService.translate('total'),
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                    Text(
                      _formatPrice(_calculateTotal()),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                  ],
                ),
              ),
              ElevatedButton(
                onPressed: _placeOrder,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF06A77D),
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                child: Text(
                  _localizationService.translate('place_order'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showItemDetail(MenuItem item) {
    final cartItem = _cart[item.id];
    Map<int, int> selectedModifiers = cartItem?.selectedModifiers ?? {};

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) {
          double totalPrice = item.price;
          selectedModifiers.forEach((modifierId, optionId) {
            for (var modifier in item.modifiers) {
              if (modifier.id == modifierId) {
                for (var option in modifier.options) {
                  if (option.id == optionId) {
                    totalPrice += option.priceDelta;
                    break;
                  }
                }
                break;
              }
            }
          });

          return Container(
            height: MediaQuery.of(context).size.height * 0.9,
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
            ),
            child: Column(
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 12, bottom: 8),
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Container(
                          height: 250,
                          margin: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.1),
                                blurRadius: 20,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: item.imageUrl.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: item.imageUrl,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, __, ___) =>
                                        _buildPlaceholderBackground(),
                                  )
                                : _buildPlaceholderBackground(),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate([
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    item.name,
                                    style: const TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF1A1A2E),
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF06A77D)
                                        .withOpacity(0.1),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    _formatPrice(totalPrice),
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF06A77D),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              item.description,
                              style: TextStyle(
                                fontSize: 16,
                                color: Colors.grey[600],
                                height: 1.5,
                              ),
                            ),
                            if (item.modifiers.isNotEmpty) ...[
                              const SizedBox(height: 32),
                              const Divider(),
                              const SizedBox(height: 16),
                              Text(
                                _localizationService
                                    .translate('customize_order'),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF1A1A2E),
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                          ]),
                        ),
                      ),
                      if (item.modifiers.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (context, index) {
                                final modifier = item.modifiers[index];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 24),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        modifier.name,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Wrap(
                                        spacing: 10,
                                        runSpacing: 10,
                                        children:
                                            modifier.options.map((option) {
                                          final isSelected = selectedModifiers
                                                  .containsKey(modifier.id) &&
                                              selectedModifiers[modifier.id] ==
                                                  option.id;
                                          return InkWell(
                                            onTap: () {
                                              setModalState(() {
                                                if (modifier.multiSelect) {
                                                  if (isSelected) {
                                                    selectedModifiers
                                                        .remove(modifier.id);
                                                  } else {
                                                    selectedModifiers[modifier
                                                        .id] = option.id;
                                                  }
                                                } else {
                                                  selectedModifiers[
                                                      modifier.id] = option.id;
                                                }
                                              });
                                            },
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 16,
                                                      vertical: 10),
                                              decoration: BoxDecoration(
                                                color: isSelected
                                                    ? const Color(0xFF06A77D)
                                                    : Colors.transparent,
                                                border: Border.all(
                                                  color: isSelected
                                                      ? const Color(0xFF06A77D)
                                                      : Colors.grey[300]!,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    option.name,
                                                    style: TextStyle(
                                                      color: isSelected
                                                          ? Colors.white
                                                          : Colors.grey[800],
                                                      fontWeight: isSelected
                                                          ? FontWeight.bold
                                                          : FontWeight.normal,
                                                    ),
                                                  ),
                                                  if (option.priceDelta !=
                                                      0) ...[
                                                    const SizedBox(width: 8),
                                                    Text(
                                                      '+${_formatPrice(option.priceDelta).replaceAll('Rp ', '')}',
                                                      style: TextStyle(
                                                        color: isSelected
                                                            ? Colors.white70
                                                            : Colors.grey[500],
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                    ],
                                  ),
                                );
                              },
                              childCount: item.modifiers.length,
                            ),
                          ),
                        ),
                      const SliverPadding(
                          padding: EdgeInsets.only(bottom: 100)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.05),
                        blurRadius: 10,
                        offset: const Offset(0, -5),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(context);
                        _addToCart(item, selectedModifiers);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF06A77D),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        elevation: 0,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.add_shopping_cart),
                          const SizedBox(width: 8),
                          Text(
                            _localizationService.translate('add_to_cart'),
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class CartItem {
  final MenuItem item;
  int quantity;
  final Map<int, int> selectedModifiers;

  CartItem({
    required this.item,
    required this.quantity,
    required this.selectedModifiers,
  });
}
