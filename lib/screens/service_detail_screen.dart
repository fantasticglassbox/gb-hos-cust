import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:gb_hos_cust/components/how_to_order_guide.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/services/storage_service.dart';
import 'package:gb_hos_cust/utils/display_size_helper.dart';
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
  // Loaded at startup; keeps the "How to order" label in step with the hotel's
  // large-text setting, like the guide it opens.
  final _displaySize = DisplaySizeHelper();
  // Per-category header widget keys, used to scroll the right section into
  // view when a category chip is tapped (jump-to behaviour while sticky
  // headers track scroll position).
  final Map<int, GlobalKey> _categoryHeaderKeys = {};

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
    // Auto-highlight whichever category section is currently in view as the
    // guest scrolls. Cheap O(N) sweep over section header keys; each section
    // header carries a GlobalKey we attached during build.
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  // Tracks the previously-selected index so we only call setState when the
  // active chip actually changes — cheap to call on every scroll tick.
  int _lastActiveCategory = 0;

  // Whether the app bar has shrunk to the toolbar. Once collapsed, the title
  // slides across to sit beside the back arrow and runs straight under the
  // "How to order" pill — so the pill gets out of the way.
  bool _appBarCollapsed = false;
  // Set while building the app bar, since the expanded height depends on
  // whether the service has an image. Read only from the scroll listener.
  double _appBarExpandedHeight = 180;

  void _onScroll() {
    _updateAppBarCollapsed();
    _updateActiveCategoryOnScroll();
  }

  void _updateAppBarCollapsed() {
    if (!_scrollController.hasClients) return;
    // A pinned SliverAppBar stops shrinking at kToolbarHeight, so that is the
    // point past which the title and the pill would share a row. Hiding a few
    // pixels early means the pill is gone before they actually touch.
    final collapsed = _scrollController.offset >=
        (_appBarExpandedHeight - kToolbarHeight - 12);
    if (collapsed != _appBarCollapsed) {
      setState(() => _appBarCollapsed = collapsed);
    }
  }

  void _updateActiveCategoryOnScroll() {
    if (_searchQuery.isNotEmpty || _categoryHeaderKeys.isEmpty) return;
    // The pinned chip rail sits at the top of the scroll view; treat any
    // section header whose top edge is within ~80 px of the viewport top as
    // "active". The last such index wins, so as the guest scrolls down the
    // chip advances naturally.
    int active = 0;
    const threshold = 80.0;
    for (final entry in _categoryHeaderKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox) continue;
      final topY = box.localToGlobal(Offset.zero).dy;
      if (topY <= threshold) {
        active = entry.key;
      }
    }
    if (active != _lastActiveCategory) {
      _lastActiveCategory = active;
      setState(() => _selectedCategoryIndex = active);
    }
  }

  Future<void> _loadCart() async {
    try {
      final cartData = await StorageService.loadCart(widget.serviceId);
      if (cartData != null && mounted) {
        // Load service data first to match items
        final service = await _serviceFuture;
        if (mounted) {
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
                  final notes = (itemData['notes'] ?? '').toString();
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
                    notes: notes,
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
          'notes': cartItem.notes,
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
    if (!mounted) return;
    setState(() {
      _isGridView = layout == 'grid';
    });
  }

  void _addToCart(MenuItem item, Map<int, int> selectedModifiers,
      {String notes = ''}) {
    setState(() {
      if (_cart.containsKey(item.id)) {
        _cart[item.id]!.quantity++;
        // Overwrite the note when the guest re-adds the item: editing the
        // sheet a second time should reflect what they typed there, not
        // accumulate stale notes from the previous add.
        if (notes.isNotEmpty || _cart[item.id]!.notes.isEmpty) {
          _cart[item.id]!.notes = notes;
        }
      } else {
        _cart[item.id] = CartItem(
          item: item,
          quantity: 1,
          selectedModifiers: selectedModifiers,
          notes: notes,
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

  // _hasMeaningfulDescription guards the card subtitle. Hotels frequently fill
  // the description with the category name or the item name itself, which
  // makes every card look like "Pizza · Pizza" — we'd rather show nothing.
  bool _hasMeaningfulDescription(MenuItem item) {
    final desc = item.description.trim();
    if (desc.isEmpty) return false;
    if (desc.toLowerCase() == item.name.trim().toLowerCase()) return false;
    return true;
  }

  Widget _buildCardDescription(MenuItem item) {
    return Text(
      item.description,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 12,
        color: Color(0xFF6B7280),
        height: 1.3,
      ),
    );
  }

  // Opens a checkout confirmation sheet: shows what the guest is about to
  // order (incl. each item's per-item note) and lets them attach a single
  // order-wide instruction ("deliver to balcony, knock twice") before
  // committing. Confirming pops the sheet and hands off to _placeOrder.
  void _showCheckoutSheet() {
    if (_cart.isEmpty) return;
    final orderNotesController = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final totalItems = _getTotalItems();
        final total = _calculateTotal();
        return Padding(
          // Lift the sheet so the keyboard doesn't cover the notes input.
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
          ),
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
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
                      _localizationService.translate('review_order',
                          fallback: 'Review your order'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1A1A2E),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _cart.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 18,
                          color: Colors.grey[200],
                        ),
                        itemBuilder: (context, index) {
                          final entry = _cart.values.elementAt(index);
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 26,
                                child: Text(
                                  '${entry.quantity}×',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF06A77D),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.item.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 15,
                                      ),
                                    ),
                                    if (entry.notes.isNotEmpty)
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(top: 4),
                                        child: Text(
                                          entry.notes,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontStyle: FontStyle.italic,
                                            color: Colors.grey[600],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                _formatPrice(
                                    entry.item.price * entry.quantity),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _localizationService.translate('order_notes',
                          fallback: 'Order notes (optional)'),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1A1A2E),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: orderNotesController,
                      maxLines: 3,
                      minLines: 2,
                      maxLength: 280,
                      decoration: InputDecoration(
                        hintText: _localizationService.translate(
                            'order_notes_placeholder',
                            fallback:
                                'e.g. deliver to balcony, knock twice'),
                        hintStyle: TextStyle(
                          color: Colors.grey[500],
                          fontSize: 14,
                        ),
                        filled: true,
                        fillColor: const Color(0xFFF8F9FA),
                        contentPadding: const EdgeInsets.all(14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '$totalItems ${_localizationService.translate(totalItems == 1 ? 'item' : 'items', fallback: totalItems == 1 ? 'item' : 'items')}',
                          style: TextStyle(color: Colors.grey[600]),
                        ),
                        Text(
                          _formatPrice(total),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF06A77D),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () {
                          final notes = orderNotesController.text.trim();
                          Navigator.pop(sheetContext);
                          _placeOrder(orderNotes: notes);
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF06A77D),
                          foregroundColor: Colors.white,
                          padding:
                              const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          elevation: 0,
                        ),
                        child: Text(
                          _localizationService.translate('confirm_order',
                              fallback: 'Confirm order'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _placeOrder({String orderNotes = ''}) async {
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
          'notes': cartItem.notes,
          'modifier_option_ids': modifierOptionIds,
        });
      }

      await ApiService.createOrderBatch(
        totalAmount: totalAmount,
        items: orderItems,
        orderNotes: orderNotes,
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
          final canOrder = service.allowOrder == 1;
          // Cross-category list of items the kitchen has flagged as featured.
          // Hidden during search so the search results stay focused.
          final featured = _searchQuery.isEmpty
              ? [
                  for (final cat in service.categories)
                    for (final item in cat.items)
                      if (item.isFeatured) item,
                ]
              : const <MenuItem>[];

          return Stack(
            children: [
              CustomScrollView(
                controller: _scrollController,
                slivers: [
                  _buildSliverAppBar(service),
                  // Search bar scrolls away with the rest of the content.
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                      child: _buildSearchAndToggle(),
                    ),
                  ),
                  // Featured carousel sits between search and the pinned
                  // chip rail so it scrolls away when the guest dives into
                  // the menu (Uber Eats pattern).
                  if (featured.isNotEmpty)
                    SliverToBoxAdapter(
                      child: _buildFeaturedCarousel(featured, canOrder),
                    ),
                  // Pinned category chip rail — sticks to the top under the
                  // app bar as the guest scrolls. The active chip
                  // auto-tracks which category section is currently in view
                  // (see _scrollController listener in initState).
                  if (_searchQuery.isEmpty && service.categories.isNotEmpty)
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _PinnedChipsDelegate(
                        height: 56,
                        child: ColoredBox(
                          color: const Color(0xFFF2F4F8),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                            child: _buildCategoryChips(service),
                          ),
                        ),
                      ),
                    ),
                  ..._buildMenuBody(service, canOrder),
                  // Reserve room at the bottom so the floating cart bar never
                  // sits on top of the last menu card. Without this the last
                  // row's Tambah button is partially covered and mistaps land
                  // on the order CTA instead.
                  SliverPadding(
                    padding: EdgeInsets.only(
                        bottom:
                            (canOrder && _cart.isNotEmpty) ? 140 : 32),
                  ),
                ],
              ),
              if (canOrder && _cart.isNotEmpty)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 16,
                  child: _buildFloatingCartBar(),
                ),
            ],
          );
        },
      ),
    );
  }

  // _buildMenuBody returns either a flat search-result list (when the user is
  // typing) or one sticky-header + items sliver group per category (otherwise).
  List<Widget> _buildMenuBody(Service service, bool canOrder) {
    if (_searchQuery.isNotEmpty) {
      final matches = [
        for (final cat in service.categories)
          for (final item in cat.items)
            if (item.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
                item.description
                    .toLowerCase()
                    .contains(_searchQuery.toLowerCase()))
              item,
      ];
      if (matches.isEmpty) {
        return [
          SliverFillRemaining(
            child: Center(
              child: Text(
                _localizationService.translate('no_items_found'),
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          ),
        ];
      }
      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: _buildItemSliver(matches, canOrder),
        ),
      ];
    }

    if (service.categories.isEmpty) {
      return [
        SliverFillRemaining(
          child: Center(
            child: Text(_localizationService.translate('no_items_found'),
                style: const TextStyle(color: Colors.grey)),
          ),
        ),
      ];
    }

    final slivers = <Widget>[];
    for (var index = 0; index < service.categories.length; index++) {
      final category = service.categories[index];
      if (category.items.isEmpty) continue;
      final key =
          _categoryHeaderKeys.putIfAbsent(index, () => GlobalKey());
      // Inline (non-sticky) section title. The pinned chip rail above does
      // the wayfinding now, so this header just provides reading context as
      // the guest scrolls. Its GlobalKey is what the chip-tap scroll uses
      // to land here, and what the scroll listener watches for activation.
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            key: key,
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
            child: Row(
              children: [
                Text(
                  category.name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1A1A2E),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF06A77D).withOpacity(0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${category.items.length}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF06A77D),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          sliver: _buildItemSliver(category.items, canOrder),
        ),
      );
    }
    return slivers;
  }

  // Renders either a grid or a list sliver of menu items, sharing the same
  // layout rules used previously by the single-category list.
  Widget _buildItemSliver(List<MenuItem> items, bool canOrder) {
    if (_isGridView) {
      // Auto-fit columns by target card width so the grid scales naturally
      // between phones and tablets — on a phone (~360 px) we get 2 cols,
      // on a tablet (~800–1000 px) we get 3–4 cols, without the hotel's
      // `no_item_section` setting forcing a broken 1-col layout.
      return SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          childAspectRatio: 0.82,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => _buildMenuItemCard(items[index],
              isGrid: true, canOrder: canOrder),
          childCount: items.length,
        ),
      );
    }
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: _buildMenuItemCard(items[index],
              isGrid: false, canOrder: canOrder),
        ),
        childCount: items.length,
      ),
    );
  }

  Widget _buildFeaturedCarousel(List<MenuItem> items, bool canOrder) {
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                const Icon(Icons.star_rounded,
                    size: 22, color: Color(0xFFE07A23)),
                const SizedBox(width: 6),
                Text(
                  _localizationService.translate('featured',
                      fallback: 'Featured'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1A1A2E),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 210,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final item = items[index];
                return SizedBox(
                  width: 170,
                  child: _buildMenuItemCard(item,
                      isGrid: true, canOrder: canOrder),
                );
              },
            ),
          ),
        ],
      ),
    );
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

  // _buildCategoryChips renders the horizontal jump-to bar above the menu.
  // Tapping a chip scrolls the matching sticky-header section into view via
  // the registered GlobalKey, and the chip styling no longer drives which
  // items are visible — sticky headers do that as the user scrolls.
  Widget _buildCategoryChips(Service service) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: service.categories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final isSelected = _selectedCategoryIndex == index;
          return GestureDetector(
            onTap: () {
              setState(() => _selectedCategoryIndex = index);
              final key = _categoryHeaderKeys[index];
              final ctx = key?.currentContext;
              if (ctx != null) {
                Scrollable.ensureVisible(
                  ctx,
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOutCubic,
                  alignment: 0.0,
                );
              }
            },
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
    // When the service has an uploaded image we let it breathe at 180px; when
    // it falls back to the generated gradient we shrink to 110px because the
    // gradient adds no information and steals real-estate from the menu.
    final hasImage = service.imageUrl.isNotEmpty;
    final expandedHeight = hasImage ? 180.0 : 110.0;
    // Hand the height to the scroll listener so it knows where "collapsed"
    // starts. Assigned during build because it depends on the loaded service;
    // it is only ever read, so it triggers no rebuild of its own.
    _appBarExpandedHeight = expandedHeight;
    return SliverAppBar(
      expandedHeight: expandedHeight,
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
      actions: [
        // Always-available way back into the walkthrough. The one-shot sheet
        // covers first-timers; this covers the guest who dismissed it, the
        // second guest sharing the room, and staff explaining it over a call.
        // Spelled out rather than a "?" icon: a question mark only reads as
        // help if you already expect help to be there, which is exactly what
        // the guests who need this did not.
        if (service.allowOrder == 1)
          AnimatedOpacity(
            opacity: _appBarCollapsed ? 0 : 1,
            duration: const Duration(milliseconds: 160),
            // Once faded out it must also stop taking taps, otherwise an
            // invisible button sits over the collapsed title.
            child: IgnorePointer(
              ignoring: _appBarCollapsed,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Material(
                  // Same green as "Add to Cart" and the order bar. A guest who
                  // has learnt that green means "this is how you order" reads
                  // this without being told, and it holds contrast over any
                  // service photo behind the app bar.
                  color: const Color(0xFF06A77D),
                  borderRadius: BorderRadius.circular(20),
                  child: InkWell(
                    onTap: () => HowToOrderGuide.show(context),
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.info_outline_rounded,
                              color: Colors.white,
                              size: _displaySize.scaleIconSize(15)),
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            // Capped and ellipsised so a long translation
                            // cannot grow the pill across the whole bar.
                            constraints: const BoxConstraints(maxWidth: 140),
                            child: Text(
                              _localizationService.translate(
                                  'how_to_order_title',
                                  fallback: 'How to order'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: _displaySize.scaleFontSize(13),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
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
            hasImage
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
    // Compact teal slab; deliberately icon-free since the AppBar title already
    // names the service and the dome icon was hogging vertical space.
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1F4F47), Color(0xFF06A77D)],
        ),
      ),
    );
  }

  // Image fallback: a soft tinted card with the item's first letter in the
  // centre. Replaces the generic fork-knife icon that made every imageless
  // menu look identical. The palette is keyed off the item id so each item
  // gets a stable colour across rebuilds.
  Widget _buildItemImageFallback(MenuItem item, {required double fontSize}) {
    const palette = [
      // Each tuple is (background, foreground) — soft warm hospitality tones.
      [Color(0xFFFDE8D8), Color(0xFFB45309)], // peach
      [Color(0xFFD9F6E1), Color(0xFF047857)], // mint
      [Color(0xFFDDEEFF), Color(0xFF1E3A8A)], // sky
      [Color(0xFFE9DCFB), Color(0xFF5B21B6)], // lilac
      [Color(0xFFFDD8E0), Color(0xFFBE185D)], // rose
      [Color(0xFFFAEFC9), Color(0xFF92400E)], // butter
    ];
    final pair = palette[item.id.abs() % palette.length];
    final letter = item.name.trim().isNotEmpty
        ? item.name.trim()[0].toUpperCase()
        : '·';
    return Container(
      color: pair[0],
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          color: pair[1],
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
          height: 1.0,
          letterSpacing: -0.5,
        ),
      ),
    );
  }

  Widget _buildMenuItemCard(MenuItem item,
      {required bool isGrid, required bool canOrder}) {
    final cartItem = _cart[item.id];
    final quantity = cartItem?.quantity ?? 0;

    return GestureDetector(
      onTap: () => _showItemDetail(item, canOrder: canOrder),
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
                  // Fixed-aspect image area so the name + price strip below
                  // it gets guaranteed space. Previously this was wrapped in
                  // Expanded which let the image steal all remaining height
                  // (especially bad at 1-col fallback widths).
                  AspectRatio(
                    aspectRatio: 1.35,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(16)),
                          child: item.imageUrl.isNotEmpty
                              ? CachedNetworkImage(
                                  imageUrl: item.imageUrl,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, __, ___) =>
                                      _buildItemImageFallback(item,
                                          fontSize: 36),
                                )
                              : _buildItemImageFallback(item, fontSize: 36),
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
                  SizedBox(
                    width: 110,
                    height: 110,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.horizontal(
                          left: Radius.circular(16)),
                      child: item.imageUrl.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: item.imageUrl,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) =>
                                  _buildItemImageFallback(item, fontSize: 32),
                            )
                          : _buildItemImageFallback(item, fontSize: 32),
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
                              // Only show the subtitle when it adds info.
                              // Empty descriptions and ones that duplicate the
                              // name (a common data-entry pattern) just
                              // produced visual noise on every card.
                              if (_hasMeaningfulDescription(item)) ...[
                                const SizedBox(height: 4),
                                _buildCardDescription(item),
                              ],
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
                              if (canOrder && quantity > 0)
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
                              else if (canOrder)
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () => _showItemDetail(item,
                                        canOrder: canOrder),
                                    borderRadius: BorderRadius.circular(12),
                                    // Solid green pill so the add action lives
                                    // in the same colour family as the cart
                                    // stepper and the "Pesan" CTA. Dark navy
                                    // here used to read as a different intent.
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF06A77D),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.add,
                                              size: 14, color: Colors.white),
                                          const SizedBox(width: 4),
                                          Text(
                                            _localizationService
                                                .translate('add'),
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                )
                              else
                                const SizedBox.shrink(),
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

  // Floating "cart" bar that hovers above the menu. Treated as a single
  // tappable pill — tapping anywhere (not just the CTA) opens the checkout
  // sheet, which is more thumb-friendly than aiming for the small button.
  Widget _buildFloatingCartBar() {
    final totalItems = _getTotalItems();
    final itemsLabel = _localizationService.translate(
      totalItems == 1 ? 'item' : 'items',
      fallback: totalItems == 1 ? 'item' : 'items',
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _showCheckoutSheet,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          decoration: BoxDecoration(
            // Subtle dark backing so the green badge + green CTA pop against it.
            color: const Color(0xFF111827),
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF06A77D).withOpacity(0.22),
                blurRadius: 22,
                offset: const Offset(0, 10),
              ),
              BoxShadow(
                color: Colors.black.withOpacity(0.18),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
            child: Row(
              children: [
                // Solid green leading badge: cart icon + item count.
                // White-on-green gives the badge real visual weight, fixing the
                // previous low-contrast white-on-translucent-dark look.
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF06A77D),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.shopping_basket_rounded,
                          color: Colors.white, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        '$totalItems',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 16,
                          height: 1.0,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                // Total — item count caption + bold total. Caption is brighter
                // than the previous white54 so it stays legible.
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$totalItems $itemsLabel',
                        style: const TextStyle(
                          color: Color(0xFFB6C2CF),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _formatPrice(_calculateTotal()),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 18,
                          height: 1.0,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ],
                  ),
                ),
                // CTA: same green family as badge + add-buttons. Arrow
                // reinforces "tap to proceed".
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF06A77D),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _localizationService.translate('place_order'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 14,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.arrow_forward_rounded,
                          color: Colors.white, size: 18),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showItemDetail(MenuItem item, {required bool canOrder}) {
    final cartItem = _cart[item.id];
    Map<int, int> selectedModifiers = cartItem?.selectedModifiers ?? {};
    final notesController =
        TextEditingController(text: cartItem?.notes ?? '');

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
                      // Per-item note input, shown for every menu item. Lets
                      // the guest leave specific kitchen instructions for this
                      // line ("no peanuts", "extra spicy") that travel along
                      // with the OrderItem.notes field.
                      if (canOrder)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (item.modifiers.isEmpty) const Divider(),
                                if (item.modifiers.isEmpty)
                                  const SizedBox(height: 16),
                                Text(
                                  _localizationService.translate(
                                      'special_instructions',
                                      fallback: 'Special instructions'),
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF1A1A2E),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: notesController,
                                  maxLines: 3,
                                  minLines: 2,
                                  maxLength: 240,
                                  decoration: InputDecoration(
                                    hintText: _localizationService.translate(
                                        'item_notes_placeholder',
                                        fallback:
                                            'e.g. no peanuts, extra spicy'),
                                    hintStyle: TextStyle(
                                      color: Colors.grey[500],
                                      fontSize: 14,
                                    ),
                                    filled: true,
                                    fillColor: const Color(0xFFF8F9FA),
                                    contentPadding: const EdgeInsets.all(14),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide.none,
                                    ),
                                    counterText: '',
                                  ),
                                ),
                              ],
                            ),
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
                if (canOrder)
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
                          _addToCart(
                            item,
                            selectedModifiers,
                            notes: notesController.text.trim(),
                          );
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

// SliverPersistentHeader delegate for the sticky chip rail at the top of
// the menu. Just hosts any child at a fixed height so the chip row pins
// under the app bar as the guest scrolls.
class _PinnedChipsDelegate extends SliverPersistentHeaderDelegate {
  _PinnedChipsDelegate({required this.child, required this.height});

  final Widget child;
  final double height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return SizedBox.expand(child: child);
  }

  @override
  double get maxExtent => height;

  @override
  double get minExtent => height;

  @override
  bool shouldRebuild(covariant _PinnedChipsDelegate oldDelegate) {
    return child != oldDelegate.child || height != oldDelegate.height;
  }
}

class CartItem {
  final MenuItem item;
  int quantity;
  final Map<int, int> selectedModifiers;
  // Free-text instruction for the kitchen — e.g. "no onions", "extra spicy".
  // Persisted alongside quantity and modifiers; sent through as OrderItem.notes.
  String notes;

  CartItem({
    required this.item,
    required this.quantity,
    required this.selectedModifiers,
    this.notes = '',
  });
}
