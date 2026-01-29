import 'dart:io';
import 'package:flutter/material.dart';
import 'package:gb_hos_cust/services/api_service.dart';
import 'package:gb_hos_cust/utils/display_size_helper.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:cached_network_image/cached_network_image.dart';

class POIDetailScreen extends StatefulWidget {
  final POI poi;

  const POIDetailScreen({
    super.key,
    required this.poi,
  });

  @override
  State<POIDetailScreen> createState() => _POIDetailScreenState();
}

class _POIDetailScreenState extends State<POIDetailScreen> {
  final _displaySize = DisplaySizeHelper();
  bool _isLoading = true;
  WebViewController? _webViewController;

  @override
  void initState() {
    super.initState();
    if (widget.poi.type == 'webview' &&
        widget.poi.url != null &&
        widget.poi.url!.isNotEmpty) {
      // Initialize WebView after the first frame
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _initializeWebView();
      });
    }
  }

  void _initializeWebView() async {
    if (!mounted) return;

    // Wait longer for platform to be fully ready
    await Future.delayed(const Duration(milliseconds: 1000));

    if (!mounted) return;

    try {
      // Create controller first
      final controller = WebViewController();

      // Enable Hybrid Composition on Android for better compatibility
      if (Platform.isAndroid &&
          controller.platform is AndroidWebViewController) {
        (controller.platform as AndroidWebViewController)
          ..setMediaPlaybackRequiresUserGesture(false);
      }

      // Set configuration
      controller.setJavaScriptMode(JavaScriptMode.unrestricted);

      controller.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (String url) {
            if (mounted) {
              setState(() {
                _isLoading = true;
              });
            }
          },
          onPageFinished: (String url) {
            if (mounted) {
              setState(() {
                _isLoading = false;
              });
            }
          },
          onWebResourceError: (WebResourceError error) {
            if (mounted) {
              setState(() {
                _isLoading = false;
              });
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Error loading page: ${error.description}'),
                  backgroundColor: Colors.red,
                ),
              );
            }
          },
        ),
      );

      // Set controller in state first
      if (mounted) {
        setState(() {
          _webViewController = controller;
        });

        // Load URL after widget is built with additional delay
        await Future.delayed(const Duration(milliseconds: 300));
        if (mounted && _webViewController != null) {
          try {
            await controller.loadRequest(Uri.parse(widget.poi.url!));
          } catch (loadError) {
            if (mounted) {
              setState(() {
                _isLoading = false;
              });
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Error loading URL: ${loadError.toString()}'),
                  backgroundColor: Colors.red,
                ),
              );
            }
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error initializing webview: ${e.toString()}'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    }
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
          widget.poi.title,
          style: TextStyle(
            fontSize: _displaySize.scaleFontSize(20),
            fontWeight: FontWeight.bold,
            color: const Color(0xFF1A1A2E),
          ),
        ),
        centerTitle: true,
      ),
      body: widget.poi.type == 'webview' && widget.poi.url != null
          ? _webViewController == null
              ? Container(
                  color: Colors.white,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircularProgressIndicator(
                          color: const Color(0xFF008491),
                        ),
                        SizedBox(height: _displaySize.scaleSpacing(16)),
                        Text(
                          'Initializing webview...',
                          style: TextStyle(
                            fontSize: _displaySize.scaleFontSize(16),
                            color: const Color(0xFF6B7280),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Stack(
                  children: [
                    // Embedded WebView - this stays in the frame
                    WebViewWidget(controller: _webViewController!),
                    // Loading indicator overlay
                    if (_isLoading)
                      Container(
                        color: Colors.white.withOpacity(0.7),
                        child: Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              CircularProgressIndicator(
                                color: const Color(0xFF008491),
                              ),
                              SizedBox(height: _displaySize.scaleSpacing(16)),
                              Text(
                                'Loading web content...',
                                style: TextStyle(
                                  fontSize: _displaySize.scaleFontSize(16),
                                  color: const Color(0xFF6B7280),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                )
          : SingleChildScrollView(
              padding: EdgeInsets.all(_displaySize.scaleSpacing(24)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Normal type - show images if available, then description
                  if (widget.poi.type == 'normal' &&
                      widget.poi.description != null) ...[
                    if (widget.poi.imageUrls.isNotEmpty) ...[
                      _buildImageGallery(widget.poi.imageUrls),
                      SizedBox(height: _displaySize.scaleSpacing(24)),
                    ] else if (widget.poi.imageUrl != null &&
                        widget.poi.imageUrl!.isNotEmpty) ...[
                      // Backward compatibility: show single image
                      ClipRRect(
                        borderRadius: BorderRadius.circular(
                            _displaySize.scaleSpacing(16)),
                        child: CachedNetworkImage(
                          imageUrl: widget.poi.imageUrl!,
                          width: double.infinity,
                          height: _displaySize.scaleSpacing(250),
                          fit: BoxFit.cover,
                          errorWidget: (context, url, error) =>
                              Container(
                            height: _displaySize.scaleSpacing(250),
                            color: const Color(0xFFF5F5F5),
                            child: Icon(
                              Icons.image_not_supported,
                              size: _displaySize.scaleIconSize(48),
                              color: const Color(0xFF9CA3AF),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: _displaySize.scaleSpacing(24)),
                    ],
                    // Description
                    Text(
                      widget.poi.description!,
                      style: TextStyle(
                        color: const Color(0xFF374151),
                        fontSize: _displaySize.scaleFontSize(16),
                        height: 1.6,
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildImageGallery(List<String> images) {
    if (images.isEmpty) {
      return const SizedBox.shrink();
    }

    if (images.length == 1) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(16)),
        child: CachedNetworkImage(
          imageUrl: images[0],
          width: double.infinity,
          height: _displaySize.scaleSpacing(250),
          fit: BoxFit.cover,
          errorWidget: (context, url, error) => Container(
            height: _displaySize.scaleSpacing(250),
            color: const Color(0xFFF5F5F5),
            child: Icon(
              Icons.image_not_supported,
              size: _displaySize.scaleIconSize(48),
              color: const Color(0xFF9CA3AF),
            ),
          ),
        ),
      );
    }

    // Multiple images - use carousel
    return _POIImageSlider(
      images: images,
      height: _displaySize.scaleSpacing(250),
    );
  }
}

class _POIImageSlider extends StatefulWidget {
  final List<String> images;
  final double height;

  const _POIImageSlider({
    required this.images,
    required this.height,
  });

  @override
  State<_POIImageSlider> createState() => _POIImageSliderState();
}

class _POIImageSliderState extends State<_POIImageSlider> {
  late PageController _pageController;
  int _currentIndex = 0;
  final _displaySize = DisplaySizeHelper();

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
        ClipRRect(
          borderRadius: BorderRadius.circular(_displaySize.scaleSpacing(16)),
          child: SizedBox(
            height: widget.height,
            child: PageView.builder(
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
                    child: Icon(
                      Icons.image_not_supported,
                      size: _displaySize.scaleIconSize(48),
                      color: const Color(0xFF9CA3AF),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        // Page indicators
        if (widget.images.length > 1)
          Positioned(
            bottom: _displaySize.scaleSpacing(12),
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                widget.images.length,
                (index) => Container(
                  margin: EdgeInsets.symmetric(
                    horizontal: _displaySize.scaleSpacing(3),
                  ),
                  width: _currentIndex == index
                      ? _displaySize.scaleSpacing(24)
                      : _displaySize.scaleSpacing(8),
                  height: _displaySize.scaleSpacing(8),
                  decoration: BoxDecoration(
                    color: _currentIndex == index
                        ? Colors.white
                        : Colors.white.withOpacity(0.5),
                    borderRadius: BorderRadius.circular(
                      _displaySize.scaleSpacing(4),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // Image counter
        if (widget.images.length > 1)
          Positioned(
            top: _displaySize.scaleSpacing(12),
            right: _displaySize.scaleSpacing(12),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: _displaySize.scaleSpacing(10),
                vertical: _displaySize.scaleSpacing(6),
              ),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.6),
                borderRadius: BorderRadius.circular(
                  _displaySize.scaleSpacing(12),
                ),
              ),
              child: Text(
                '${_currentIndex + 1}/${widget.images.length}',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: _displaySize.scaleFontSize(12),
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// Wrapper widget to handle WebView initialization errors gracefully
class _WebViewWrapper extends StatelessWidget {
  final WebViewController controller;

  const _WebViewWrapper({required this.controller});

  @override
  Widget build(BuildContext context) {
    try {
      return WebViewWidget(controller: controller);
    } catch (e) {
      // If WebView fails to initialize, show error message
      return Container(
        color: Colors.white,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: 48,
                color: Colors.red,
              ),
              SizedBox(height: 16),
              Text(
                'Failed to load webview',
                style: TextStyle(
                  fontSize: 16,
                  color: Colors.black87,
                ),
              ),
              SizedBox(height: 8),
              Text(
                e.toString(),
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.red,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
  }
}
