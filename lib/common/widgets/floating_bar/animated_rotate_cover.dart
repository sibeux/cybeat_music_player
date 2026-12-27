import 'package:cached_network_image/cached_network_image.dart';
import 'package:cybeat_music_player/core/controllers/music_player_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class AnimatedRotateCover extends StatefulWidget {
  const AnimatedRotateCover({
    super.key,
    required this.imageUrl,
  });

  final String imageUrl;

  @override
  State<AnimatedRotateCover> createState() => _AnimatedRotateCoverState();
}

class _AnimatedRotateCoverState extends State<AnimatedRotateCover>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Worker? _playingWorker;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      // semakin besar angka semakin lama putaran
      duration: const Duration(seconds: 5),
      vsync: this,
    );

    if (Get.isRegistered<MusicPlayerController>()) {
      final musicPlayerController = Get.find<MusicPlayerController>();
      _syncRotation(musicPlayerController.isMusicPlayingNow.value);
      _playingWorker = ever<bool>(
        musicPlayerController.isMusicPlayingNow,
        _syncRotation,
      );
    } else {
      _controller.repeat();
    }
  }

  void _syncRotation(bool isPlaying) {
    if (!mounted) return;
    if (isPlaying) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
    }
  }

  @override
  void dispose() {
    _playingWorker?.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: RotationTransition(
        turns: _controller,
        child: Container(
          alignment: Alignment.center,
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(100),
          ),
          child: Stack(
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(100),
                  child: CachedNetworkImage(
                    imageUrl: widget.imageUrl,
                    fit: BoxFit.cover,
                    maxHeightDiskCache: 50,
                    maxWidthDiskCache: 50,
                    filterQuality: FilterQuality.low,
                    placeholder: (context, url) => Image.asset(
                      'assets/images/placeholder_cover_music.png',
                      fit: BoxFit.cover,
                    ),
                    errorWidget: (context, url, error) => Image.asset(
                      'assets/images/placeholder_cover_music.png',
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
