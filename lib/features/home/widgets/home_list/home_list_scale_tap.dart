import 'package:cybeat_music_player/core/models/album.dart';
import 'package:cybeat_music_player/core/controllers/audio_state_controller.dart';
import 'package:cybeat_music_player/features/home/widgets/home_list/home_list_grid.dart';
import 'package:cybeat_music_player/features/home/widgets/home_list/home_list_modal_bottom.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class HomeListScaleTap extends StatefulWidget {
  const HomeListScaleTap({
    super.key,
    required this.playlist,
    required this.audioState,
  });

  final Album playlist;
  final AudioStateController audioState;

  @override
  HomeListScaleTapState createState() => HomeListScaleTapState();
}

class HomeListScaleTapState extends State<HomeListScaleTap> {
  static const _animDuration = Duration(milliseconds: 100);
  bool _isPressed = false;

  void _setPressed(bool pressed) {
    if (!mounted || _isPressed == pressed) return;
    setState(() => _isPressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPress: () {
        HapticFeedback.vibrate();
        homeListModalBottom(context, widget.playlist);
      },
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      child: AnimatedScale(
        scale: _isPressed ? 0.92 : 1.0,
        duration: _animDuration,
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: _isPressed ? 0.6 : 1.0,
          duration: _animDuration,
          child: HomeListGrid(
            album: widget.playlist,
            audioStateController: widget.audioState,
          ),
        ),
      ),
    );
  }
}
