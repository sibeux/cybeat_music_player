import 'dart:math';
import 'package:cybeat_music_player/core/controllers/music_player_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class SpectrumAnimation extends StatefulWidget {
  final int barCount;

  const SpectrumAnimation({super.key, this.barCount = 10});

  @override
  State<SpectrumAnimation> createState() => _SpectrumAnimationState();
}

class _SpectrumAnimationState extends State<SpectrumAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<double> _phases;
  Worker? _playingWorker;

  @override
  void initState() {
    super.initState();
    final rng = Random();
    _phases = List.generate(
      widget.barCount,
      (i) => (i * 0.7) + rng.nextDouble() * pi,
    );

    _controller = AnimationController(
      duration: const Duration(milliseconds: 1200),
      vsync: this,
    );

    if (Get.isRegistered<MusicPlayerController>()) {
      final musicPlayerController = Get.find<MusicPlayerController>();
      _syncAnimation(musicPlayerController.isMusicPlayingNow.value);
      _playingWorker = ever<bool>(
        musicPlayerController.isMusicPlayingNow,
        _syncAnimation,
      );
    } else {
      _controller.repeat();
    }
  }

  void _syncAnimation(bool isPlaying) {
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
      child: SizedBox(
        width: 30,
        height: 30,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (_, __) {
            return CustomPaint(
              painter: _SpectrumPainter(
                progress: _controller.value,
                phases: _phases,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  static const Color _barColor = Color(0xFF8238BE);
  static final Paint _paint = Paint()
    ..color = _barColor
    ..strokeCap = StrokeCap.round;

  final double progress;
  final List<double> phases;

  _SpectrumPainter({
    required this.progress,
    required this.phases,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final count = phases.length;
    if (count == 0) return;

    _paint.strokeWidth = size.width / (count * 2);
    final barWidth = size.width / (count * 1.5);
    final spacing = barWidth / 2;
    final maxHeight = size.height;
    final angle = progress * 2 * pi;

    for (int i = 0; i < count; i++) {
      final normalized = 0.2 + 0.8 * ((sin(angle * (1 + (i % 3) * 0.5) + phases[i]) + 1) * 0.5);
      final x = spacing + i * (barWidth + spacing);
      final barHeight = normalized * maxHeight;
      canvas.drawLine(
        Offset(x, maxHeight),
        Offset(x, maxHeight - barHeight),
        _paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.phases != phases;
  }
}
