import 'package:flutter/material.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/utils/display_size_helper.dart';
import 'package:gb_hos_cust/screens/poi_detail_screen.dart';
import 'package:cached_network_image/cached_network_image.dart';

class POIListScreen extends StatefulWidget {
  const POIListScreen({super.key});

  @override
  State<POIListScreen> createState() => _POIListScreenState();
}

class _POIListScreenState extends State<POIListScreen> {
  late Future<List<POI>> _poisFuture;
  final _localizationService = LocalizationService();
  final _displaySize = DisplaySizeHelper();

  @override
  void initState() {
    super.initState();
    _poisFuture = ApiService.getPOIs();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back,
            color: const Color(0xFF1A1A2E),
            size: _displaySize.scaleIconSize(24),
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          _localizationService.translate('points_of_interest'),
          style: TextStyle(
            fontSize: _displaySize.scaleFontSize(20),
            fontWeight: FontWeight.bold,
            color: const Color(0xFF1A1A2E),
          ),
        ),
        centerTitle: true,
      ),
      body: FutureBuilder<List<POI>>(
        future: _poisFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: _displaySize.scaleIconSize(48),
                    color: Colors.red,
                  ),
                  SizedBox(height: _displaySize.scaleSpacing(16)),
                  Text(
                    'Failed to load POIs',
                    style: TextStyle(
                      fontSize: _displaySize.scaleFontSize(16),
                      color: const Color(0xFF6B7280),
                    ),
                  ),
                ],
              ),
            );
          }

          final pois = snapshot.data ?? [];
          if (pois.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.map_outlined,
                    size: _displaySize.scaleIconSize(64),
                    color: const Color(0xFF9CA3AF),
                  ),
                  SizedBox(height: _displaySize.scaleSpacing(16)),
                  Text(
                    'No Points of Interest',
                    style: TextStyle(
                      fontSize: _displaySize.scaleFontSize(18),
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF1A1A2E),
                    ),
                  ),
                  SizedBox(height: _displaySize.scaleSpacing(8)),
                  Text(
                    'Check back later for updates',
                    style: TextStyle(
                      fontSize: _displaySize.scaleFontSize(14),
                      color: const Color(0xFF6B7280),
                    ),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: EdgeInsets.all(_displaySize.scaleSpacing(24)),
            itemCount: pois.length,
            itemBuilder: (context, index) {
              final poi = pois[index];
              return Padding(
                padding: EdgeInsets.only(
                  bottom: _displaySize.scaleSpacing(16),
                ),
                child: _buildPOICard(poi),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildPOICard(POI poi) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
      child: InkWell(
        borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => POIDetailScreen(poi: poi),
            ),
          );
        },
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(18)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Image for normal type
              if (poi.type == 'normal' &&
                  poi.primaryImageUrl != null &&
                  poi.primaryImageUrl!.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(_displaySize.scaleSpacing(18)),
                    topRight: Radius.circular(_displaySize.scaleSpacing(18)),
                  ),
                  child: Stack(
                    children: [
                      CachedNetworkImage(
                        imageUrl: poi.primaryImageUrl!,
                        width: double.infinity,
                        height: _displaySize.scaleSpacing(180),
                        fit: BoxFit.cover,
                        errorWidget: (context, url, error) => Container(
                          height: _displaySize.scaleSpacing(180),
                          color: const Color(0xFFF5F5F5),
                          child: Icon(
                            Icons.image_not_supported,
                            size: _displaySize.scaleIconSize(48),
                            color: const Color(0xFF9CA3AF),
                          ),
                        ),
                      ),
                      // Show image count badge if multiple images
                      if (poi.imageUrls.length > 1)
                        Positioned(
                          top: _displaySize.scaleSpacing(8),
                          right: _displaySize.scaleSpacing(8),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: _displaySize.scaleSpacing(8),
                              vertical: _displaySize.scaleSpacing(4),
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(
                                _displaySize.scaleSpacing(12),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.photo_library,
                                  size: _displaySize.scaleIconSize(14),
                                  color: Colors.white,
                                ),
                                SizedBox(width: _displaySize.scaleSpacing(4)),
                                Text(
                                  '${poi.imageUrls.length}',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: _displaySize.scaleFontSize(12),
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.all(_displaySize.scaleSpacing(20)),
                child: Row(
                  children: [
                    if (poi.type == 'normal' &&
                        (poi.primaryImageUrl == null ||
                            poi.primaryImageUrl!.isEmpty))
                      Container(
                        width: _displaySize.scaleSpacing(56),
                        height: _displaySize.scaleSpacing(56),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8F5E9),
                          borderRadius: BorderRadius.circular(
                              _displaySize.scaleSpacing(12)),
                        ),
                        child: Icon(
                          Icons.info_outline,
                          color: const Color(0xFF388E3C),
                          size: _displaySize.scaleIconSize(28),
                        ),
                      ),
                    if (poi.type == 'webview')
                      Container(
                        width: _displaySize.scaleSpacing(56),
                        height: _displaySize.scaleSpacing(56),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE3F2FD),
                          borderRadius: BorderRadius.circular(
                              _displaySize.scaleSpacing(12)),
                        ),
                        child: Icon(
                          Icons.language,
                          color: const Color(0xFF1976D2),
                          size: _displaySize.scaleIconSize(28),
                        ),
                      ),
                    if ((poi.type == 'normal' &&
                            (poi.primaryImageUrl == null ||
                                poi.primaryImageUrl!.isEmpty)) ||
                        poi.type == 'webview')
                      SizedBox(width: _displaySize.scaleSpacing(16)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            poi.title,
                            style: TextStyle(
                              fontSize: _displaySize.scaleFontSize(18),
                              fontWeight: FontWeight.bold,
                              color: const Color(0xFF1A1A2E),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      color: const Color(0xFF9CA3AF),
                      size: _displaySize.scaleIconSize(24),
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
}
