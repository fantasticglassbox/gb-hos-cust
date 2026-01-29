import 'dart:async';
import 'package:flutter/material.dart';
import 'package:gb_hos_cust/screens/ads_screen.dart';

class IdleDetector extends StatefulWidget {
  final Widget child;
  final Duration timeout;

  const IdleDetector({
    super.key,
    required this.child,
    this.timeout = const Duration(minutes: 2),
  });

  @override
  State<IdleDetector> createState() => _IdleDetectorState();
}

class _IdleDetectorState extends State<IdleDetector> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _resetTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _resetTimer() {
    _timer?.cancel();
    _timer = Timer(widget.timeout, _onTimeout);
  }

  void _onTimeout() {
    // Check if we are already on AdsScreen to avoid duplicate pushes
    // This is a bit tricky without a proper navigator key, but usually pushing 
    // a replacement or checking route name works.
    // For simplicity, we just push replacement to AdsScreen.
    
    // We need to check if the current route is NOT AdsScreen.
    // Since we don't have easy access to route stack here without context-aware nav key,
    // we rely on the fact that AdsScreen itself won't be wrapped in this detector 
    // OR we just push it.
    
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const AdsScreen()),
      (route) => false, // Remove all previous routes so back button doesn't work
    );
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _resetTimer(),
      onPointerMove: (_) => _resetTimer(),
      onPointerUp: (_) => _resetTimer(),
      behavior: HitTestBehavior.translucent,
      child: widget.child,
    );
  }
}

