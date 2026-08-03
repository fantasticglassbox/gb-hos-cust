import 'package:flutter/material.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/utils/exception_handler.dart';
import 'package:intl/intl.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  late Future<List<Order>> _ordersFuture;
  String _selectedFilter = 'all';

  final Map<int, MenuItem> _menuItemsById = {};
  final Map<int, String> _modifierOptionNames = {};
  final _localizationService = LocalizationService();

  // Hospitality palette (calm, premium)
  static const Color _ink = Color(0xFF1A1A2E);
  static const Color _navy = Color(0xFF0E3A6A);
  static const Color _teal = Color(0xFF15C2D5);
  static const Color _surface = Color(0xFFF5F7FB);

  @override
  void initState() {
    super.initState();
    _ordersFuture = ApiService.getOrders();
    _loadMenuMetadata();
    _loadLocalization();
  }

  Future<void> _loadLocalization() async {
    await _localizationService.loadLocalization();
    await _localizationService.loadLanguagePreference();
    if (mounted) {
      setState(() {});
    }
  }

  void _refreshOrders() {
    setState(() {
      _ordersFuture = ApiService.getOrders();
    });
    _loadMenuMetadata();
  }

  Future<void> _loadMenuMetadata() async {
    try {
      final services = await ApiService.getServices();
      final menuMap = <int, MenuItem>{};
      final modifierMap = <int, String>{};
      for (final service in services) {
        for (final category in service.categories) {
          for (final item in category.items) {
            menuMap[item.id] = item;
            for (final modifier in item.modifiers) {
              for (final option in modifier.options) {
                modifierMap[option.id] = option.name;
              }
            }
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _menuItemsById
          ..clear()
          ..addAll(menuMap);
        _modifierOptionNames
          ..clear()
          ..addAll(modifierMap);
      });
    } catch (_) {
      // Intentionally ignore failure; fallback will show IDs
    }
  }

  String _normalizeStatus(String status) {
    final s = status.toLowerCase();
    // Backend may still send "delivered". For the hotel UI we treat that as completed.
    if (s == 'delivered') return 'completed';
    return s;
  }

  String _formatCurrency(num amount) {
    final fmt = NumberFormat.currency(
      locale: 'id_ID',
      symbol: 'Rp ',
      decimalDigits: 0,
    );
    return fmt.format(amount);
  }

  Color _getStatusColor(String status) {
    switch (_normalizeStatus(status)) {
      case 'pending':
        return const Color(0xFFFFA726);
      case 'confirmed':
        return const Color(0xFF42A5F5);
      case 'in_progress':
        return _teal;
      case 'completed':
        return const Color(0xFF06A77D);
      case 'cancelled':
        return const Color(0xFFE63946);
      default:
        return Colors.grey;
    }
  }

  IconData _getStatusIcon(String status) {
    switch (_normalizeStatus(status)) {
      case 'pending':
        return Icons.pending;
      case 'confirmed':
        return Icons.check_circle_outline;
      case 'in_progress':
        return Icons.room_service_outlined;
      case 'completed':
        return Icons.check_circle;
      case 'cancelled':
        return Icons.cancel;
      default:
        return Icons.help_outline;
    }
  }

  String _formatStatus(String status) {
    final normalized = _normalizeStatus(status);
    switch (normalized) {
      case 'pending':
        return _localizationService.translate('status_new');
      case 'confirmed':
        return _localizationService.translate('status_in_progress');
      case 'in_progress':
        return _localizationService.translate('status_in_progress');
      case 'completed':
        return _localizationService.translate('status_completed');
      case 'cancelled':
        return _localizationService.translate('status_cancelled');
      default:
        return normalized.split('_').map((word) {
          return word.isEmpty ? '' : word[0].toUpperCase() + word.substring(1);
        }).join(' ');
    }
  }

  List<Order> _filterOrders(List<Order> orders) {
    if (_selectedFilter == 'all') return orders;
    return orders.where((order) {
      final normalized = _normalizeStatus(order.status);
      if (_selectedFilter == 'new') return normalized == 'pending';
      if (_selectedFilter == 'in_progress')
        return normalized == 'in_progress' || normalized == 'confirmed';
      return normalized == _selectedFilter;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _surface,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: _navy,
        // Material 3 defaults an AppBar's foreground to ColorScheme.onSurface
        // (dark), which the app never overrides in its theme. With a navy
        // background and only iconTheme set to white, the title rendered dark
        // navy on navy. foregroundColor covers title and icons together.
        foregroundColor: Colors.white,
        title: Text(
          _localizationService.translate('my_orders'),
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            letterSpacing: 0.3,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _refreshOrders,
            tooltip: _localizationService.translate('refresh'),
          ),
        ],
      ),
      body: Column(
        children: [
          _buildFilters(),
          Expanded(
            child: FutureBuilder<List<Order>>(
              future: _ordersFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: CircularProgressIndicator(color: _navy),
                  );
                }

                if (snapshot.hasError) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 64, color: Colors.grey),
                        const SizedBox(height: 16),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Text(
                            ExceptionHandler.getErrorMessage(snapshot.error),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 16,
                              color: _ink,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _refreshOrders,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _navy,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Text(_localizationService.translate('retry')),
                        ),
                      ],
                    ),
                  );
                }

                if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return _buildOrderEmptyState();
                }

                final allOrders = snapshot.data!;
                final orders = _filterOrders(allOrders);

                return RefreshIndicator(
                  onRefresh: () async {
                    _refreshOrders();
                    await Future.delayed(const Duration(milliseconds: 600));
                  },
                  child: orders.isEmpty
                      ? ListView(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            _buildOrderSummaryRow(allOrders),
                            _buildFilteredStatusMessage(),
                          ],
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          itemCount: orders.length + 1,
                          itemBuilder: (context, index) {
                            if (index == 0)
                              return _buildOrderSummaryRow(allOrders);
                            final order = orders[index - 1];
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _buildOrderCard(order),
                            );
                          },
                        ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _buildFilterChip(
                'all', _localizationService.translate('filter_all')),
            const SizedBox(width: 8),
            _buildFilterChip(
                'new', _localizationService.translate('status_new')),
            const SizedBox(width: 8),
            _buildFilterChip('in_progress',
                _localizationService.translate('status_in_progress')),
            const SizedBox(width: 8),
            _buildFilterChip('completed',
                _localizationService.translate('status_completed')),
            const SizedBox(width: 8),
            _buildFilterChip('cancelled',
                _localizationService.translate('status_cancelled')),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(String value, String label) {
    final isSelected = _selectedFilter == value;
    return FilterChip(
      selected: isSelected,
      label: Text(label),
      onSelected: (_) {
        setState(() {
          _selectedFilter = value;
        });
      },
      selectedColor: _navy.withOpacity(0.12),
      checkmarkColor: _navy,
      labelStyle: TextStyle(
        color: isSelected ? _navy : Colors.grey[700],
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
      ),
      side: BorderSide(
        color: isSelected ? _navy : Colors.grey[300]!,
        width: isSelected ? 2 : 1,
      ),
    );
  }

  Widget _buildOrderCard(Order order) {
    final statusColor = _getStatusColor(order.status);
    final statusIcon = _getStatusIcon(order.status);
    final dateFormat = DateFormat('MMM dd, yyyy • hh:mm a');
    final formattedDate = dateFormat.format(order.createdAt);
    final previewItems = order.items.take(2).toList();
    final extraItems = order.items.length - previewItems.length;
    final progress = _calculateStatusProgress(order.status);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 14,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => _showOrderDetails(order),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: statusColor.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(statusIcon, color: statusColor, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _localizationService.translate('order_number',
                                params: {'id': order.id.toString()}),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: _ink,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            formattedDate,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey[600],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(18),
                        border:
                            Border.all(color: statusColor.withOpacity(0.25)),
                      ),
                      child: Text(
                        _formatStatus(order.status),
                        style: TextStyle(
                          color: statusColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress,
                    color: statusColor,
                    backgroundColor: Colors.grey[200],
                    minHeight: 6,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Column(
                  children: [
                    for (final item in previewItems) ...[
                      _buildOrderItemSummary(item),
                      const SizedBox(height: 10),
                    ],
                    if (extraItems > 0)
                      Text(
                        _localizationService.translate('more_items',
                            params: {'count': extraItems.toString()}),
                        style: TextStyle(
                          color: Colors.grey[600],
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
              if (order.notes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E1),
                      border: Border.all(color: const Color(0xFFFFE0A6)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.sticky_note_2_outlined,
                            size: 16, color: Color(0xFFB45309)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            order.notes,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF8A5500),
                              fontStyle: FontStyle.italic,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _localizationService.translate('items_count',
                          params: {'count': order.items.length.toString()}),
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                    Text(
                      _formatCurrency(order.totalAmount),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                        color: _navy,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOrderItemSummary(OrderItem item) {
    final modifierLabel = _formatModifierLabel(item.modifierOptionIds);

    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _navy.withOpacity(0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(
            Icons.restaurant,
            color: _navy,
            size: 22,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _getMenuItemName(item.menuItemId),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${_localizationService.translate('qty')}: ${item.quantity}',
                style: TextStyle(
                  color: Colors.grey[600],
                  fontSize: 12,
                ),
              ),
              if (modifierLabel.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '${_localizationService.translate('modifiers')}: $modifierLabel',
                    style: TextStyle(
                      color: Colors.grey[600],
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              if (item.notes.isNotEmpty)
                Text(
                  item.notes,
                  style: TextStyle(
                    color: Colors.grey[500],
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ),
        Text(
          _formatCurrency(item.price * item.quantity),
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            color: _navy,
          ),
        ),
      ],
    );
  }

  Widget _buildOrderSummaryRow(List<Order> orders) {
    final newOrders =
        orders.where((o) => _normalizeStatus(o.status) == 'pending').length;
    final inProgress = orders.where((o) {
      final s = _normalizeStatus(o.status);
      return s == 'in_progress' || s == 'confirmed';
    }).length;
    final completed =
        orders.where((o) => _normalizeStatus(o.status) == 'completed').length;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 16,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _localizationService.translate('order_snapshot'),
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: _ink,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _buildSummaryTile(_localizationService.translate('status_new'),
                  newOrders, const Color(0xFFFFA726)),
              const SizedBox(width: 8),
              _buildSummaryTile(
                  _localizationService.translate('status_in_progress'),
                  inProgress,
                  _teal),
              const SizedBox(width: 8),
              _buildSummaryTile(
                  _localizationService.translate('status_completed'),
                  completed,
                  const Color(0xFF06A77D)),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _localizationService.translate('total_orders',
                params: {'count': orders.length.toString()}),
            style: TextStyle(color: Colors.grey[600]),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryTile(String label, int value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            Text(
              '$value',
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: color.withOpacity(0.9),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.shopping_bag_outlined, size: 64, color: Colors.grey[400]),
          const SizedBox(height: 16),
          Text(
            _localizationService.translate('no_orders_yet'),
            style: TextStyle(
              color: Colors.grey[700],
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _localizationService.translate('orders_will_appear_here'),
            style: TextStyle(color: Colors.grey[600]),
          ),
        ],
      ),
    );
  }

  Widget _buildFilteredStatusMessage() {
    final label = _selectedFilter == 'all'
        ? 'orders'
        : _formatStatus(_selectedFilter); // selectedFilter uses normalized keys

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 36),
        Icon(Icons.filter_alt_off, size: 64, color: Colors.grey[400]),
        const SizedBox(height: 16),
        Text(
          _localizationService
              .translate('no_orders_filtered', params: {'status': label}),
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: _ink,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _localizationService.translate('try_another_filter'),
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey[600]),
        ),
        const SizedBox(height: 14),
        TextButton(
          onPressed: () {
            setState(() {
              _selectedFilter = 'all';
            });
          },
          child: Text(_localizationService.translate('show_all_orders')),
        ),
      ],
    );
  }

  double _calculateStatusProgress(String status) {
    const stages = ['pending', 'in_progress', 'completed'];
    final normalized = _normalizeStatus(status);
    final index = stages.indexOf(normalized);
    if (index < 0) {
      // Handle 'confirmed' as same stage as 'in_progress'
      if (normalized == 'confirmed') return 0.66;
      return 0.33;
    }
    return (index + 1) / stages.length;
  }

  String _getMenuItemName(int menuItemId) {
    return _menuItemsById[menuItemId]?.name ?? 'Item #$menuItemId';
  }

  String _formatModifierLabel(String rawIds) {
    if (rawIds.trim().isEmpty) return '';
    final names = rawIds
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .map(int.tryParse)
        .whereType<int>()
        .map((id) => _modifierOptionNames[id])
        .whereType<String>()
        .toList();
    if (names.isEmpty) return '';
    return names.join(', ');
  }

  void _showOrderDetails(Order order) {
    final statusColor = _getStatusColor(order.status);
    final statusIcon = _getStatusIcon(order.status);
    final dateFormat = DateFormat('MMM dd, yyyy • hh:mm a');
    final formattedDate = dateFormat.format(order.createdAt);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.85,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(30),
            topRight: Radius.circular(30),
          ),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _localizationService.translate('order_number',
                            params: {'id': order.id.toString()}),
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        formattedDate,
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.grey[600],
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: statusColor.withOpacity(0.25),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(statusIcon, color: statusColor, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          _formatStatus(order.status),
                          style: TextStyle(
                            color: statusColor,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (order.notes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF8E1),
                    border: Border.all(color: const Color(0xFFFFE0A6)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.sticky_note_2_outlined,
                          size: 18, color: Color(0xFFB45309)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _localizationService.translate('order_notes',
                                  fallback: 'Order notes'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF8A5500),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              order.notes,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF8A5500),
                                fontStyle: FontStyle.italic,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(24),
                itemCount: order.items.length,
                itemBuilder: (context, index) {
                  final item = order.items[index];
                  final modifierLabel =
                      _formatModifierLabel(item.modifierOptionIds);

                  return Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: _surface,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 50,
                          height: 50,
                          decoration: BoxDecoration(
                            color: _navy.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.restaurant,
                            color: _navy,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _getMenuItemName(item.menuItemId),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${_localizationService.translate('quantity')}: ${item.quantity}',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Colors.grey[600],
                                ),
                              ),
                              if (modifierLabel.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  '${_localizationService.translate('modifiers')}: $modifierLabel',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey[600],
                                  ),
                                ),
                              ],
                              if (item.notes.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  '${_localizationService.translate('notes')}: ${item.notes}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey[500],
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Text(
                          _formatCurrency(item.price * item.quantity),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: _navy,
                          ),
                        ),
                      ],
                    ),
                  );
                },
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
                    offset: const Offset(0, -2),
                  ),
                ],
              ),
              child: SafeArea(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _localizationService.translate('total'),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                    Text(
                      _formatCurrency(order.totalAmount),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: _navy,
                      ),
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
}
