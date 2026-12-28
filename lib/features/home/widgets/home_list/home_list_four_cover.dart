import 'package:cached_network_image/cached_network_image.dart';
import 'package:cybeat_music_player/core/models/album.dart';
import 'package:flutter/material.dart';

class HomeListFourCover extends StatelessWidget {
  const HomeListFourCover({
    super.key,
    required this.size,
    required this.type,
    required this.album,
  });

  final double size;
  final String type;
  final Album album;

  @override
  Widget build(BuildContext context) {
    if (album.image['default_cover'] != null) {
      return CoverFullGrid(
        size: size,
        image: album.image['default_cover'].toString(),
      );
    } else {
      if (album.image['total_non_null_cover'].toString() != '4') {
        if (album.image['cover_1'] == null) {
          return CoverFullGrid(size: size, image: '');
        } else {
          final index = album.image['total_non_null_cover'].toString();
          return CoverFullGrid(
            size: size,
            image: album.image['cover_$index'].toString(),
          );
        }
      } else {
        final cacheSize = (size * 1.5).round().clamp(80, 220);
        return SizedBox(
          height: size,
          width: size,
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: _CoverTile(
                        imageUrl: album.image['cover_1'].toString(),
                        cacheSize: cacheSize,
                      ),
                    ),
                    Expanded(
                      child: _CoverTile(
                        imageUrl: album.image['cover_2'].toString(),
                        cacheSize: cacheSize,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: _CoverTile(
                        imageUrl: album.image['cover_3'].toString(),
                        cacheSize: cacheSize,
                      ),
                    ),
                    Expanded(
                      child: _CoverTile(
                        imageUrl: album.image['cover_4'].toString(),
                        cacheSize: cacheSize,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }
    }
  }
}

class _CoverTile extends StatelessWidget {
  const _CoverTile({
    required this.imageUrl,
    required this.cacheSize,
  });

  final String imageUrl;
  final int cacheSize;

  @override
  Widget build(BuildContext context) {
    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: BoxFit.cover,
      height: double.infinity,
      width: double.infinity,
      memCacheHeight: cacheSize,
      memCacheWidth: cacheSize,
      maxHeightDiskCache: 150,
      maxWidthDiskCache: 150,
      filterQuality: FilterQuality.low,
      placeholder: (context, url) => Image.asset(
        'assets/images/placeholder_cover_music.png',
        fit: BoxFit.cover,
        cacheHeight: cacheSize,
        cacheWidth: cacheSize,
        filterQuality: FilterQuality.low,
      ),
      errorWidget: (context, url, error) => Image.asset(
        'assets/images/cybeat_splash.png',
        fit: BoxFit.cover,
        cacheHeight: cacheSize,
        cacheWidth: cacheSize,
        filterQuality: FilterQuality.low,
      ),
    );
  }
}

class CoverFullGrid extends StatelessWidget {
  const CoverFullGrid({
    super.key,
    required this.image,
    required this.size,
  });

  final String image;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cacheSize = (size * 2).round().clamp(120, 300);
    return CachedNetworkImage(
      imageUrl: image,
      fit: BoxFit.cover,
      height: size,
      width: size,
      memCacheHeight: cacheSize,
      memCacheWidth: cacheSize,
      maxHeightDiskCache: 200,
      maxWidthDiskCache: 200,
      filterQuality: FilterQuality.low,
      placeholder: (context, url) => Image.asset(
        'assets/images/placeholder_cover_music.png',
        fit: BoxFit.cover,
        cacheHeight: cacheSize,
        cacheWidth: cacheSize,
        filterQuality: FilterQuality.low,
      ),
      errorWidget: (context, url, error) {
        return Image.asset(
          'assets/images/cybeat_splash.png',
          fit: BoxFit.cover,
          cacheHeight: cacheSize,
          cacheWidth: cacheSize,
          filterQuality: FilterQuality.low,
        );
      },
    );
  }
}
