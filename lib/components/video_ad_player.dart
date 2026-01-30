import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';

class VideoAdPlayer extends StatefulWidget {
  final String? videoUrl;
  final String? localPath;

  const VideoAdPlayer({super.key, this.videoUrl, this.localPath})
      : assert(videoUrl != null || localPath != null,
            'Either videoUrl or localPath must be provided');

  @override
  State<VideoAdPlayer> createState() => _VideoAdPlayerState();
}

class _VideoAdPlayerState extends State<VideoAdPlayer> {
  late VideoPlayerController _videoPlayerController;
  ChewieController? _chewieController;
  bool _hasError = false;
  String _errorMessage = '';

  @override
  void initState() {
    super.initState();
    _initializePlayer();
  }

  Future<void> _initializePlayer() async {
    try {
      // Prefer local path (cached) over network URL
      if (widget.localPath != null) {
        final file = File(widget.localPath!);
        if (await file.exists()) {
          debugPrint('VideoAdPlayer: Playing from local cache: ${widget.localPath}');
          _videoPlayerController = VideoPlayerController.file(file);
        } else {
          // Fallback to network if local file doesn't exist
          debugPrint('VideoAdPlayer: Local file not found, falling back to network');
          _videoPlayerController =
              VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl!));
        }
      } else {
        debugPrint('VideoAdPlayer: Playing from network: ${widget.videoUrl}');
        _videoPlayerController =
            VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl!));
      }

      // Add error listener before initialization
      _videoPlayerController.addListener(_onVideoError);

      await _videoPlayerController.initialize();

      if (_videoPlayerController.value.hasError) {
        _handleVideoError('Video format not supported by device');
        return;
      }

      _chewieController = ChewieController(
        videoPlayerController: _videoPlayerController,
        autoPlay: true,
        looping: true,
        showControls: false, // Clean look for ads
        aspectRatio: _videoPlayerController.value.aspectRatio,
        placeholder: const Center(child: CircularProgressIndicator()),
        errorBuilder: (context, errorMessage) {
          return _buildErrorWidget(errorMessage);
        },
      );
      setState(() {});
    } catch (e) {
      _handleVideoError('Failed to load video: ${e.toString()}');
    }
  }

  void _onVideoError() {
    if (_videoPlayerController.value.hasError) {
      _handleVideoError(
          'Video playback error: ${_videoPlayerController.value.errorDescription}');
    }
  }

  void _handleVideoError(String message) {
    debugPrint('VideoAdPlayer Error: $message');
    setState(() {
      _hasError = true;
      _errorMessage = message;
    });
  }

  Widget _buildErrorWidget(String errorMessage) {
    return Container(
      color: Colors.black,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.error_outline,
              color: Colors.white70,
              size: 48,
            ),
            const SizedBox(height: 16),
            const Text(
              'Video cannot be played',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            const Text(
              'This video format is not supported on your device',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 14,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _videoPlayerController.removeListener(_onVideoError);
    _videoPlayerController.dispose();
    _chewieController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) {
      return _buildErrorWidget(_errorMessage);
    }

    if (_chewieController != null &&
        _videoPlayerController.value.isInitialized) {
      return Chewie(controller: _chewieController!);
    } else {
      return const Center(child: CircularProgressIndicator());
    }
  }
}
