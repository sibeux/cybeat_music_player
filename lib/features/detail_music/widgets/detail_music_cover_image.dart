import 'package:cached_network_image/cached_network_image.dart';
import 'package:cybeat_music_player/features/detail_music/controllers/detail_music_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';

class DetailMusicCoverImage extends StatelessWidget {
  const DetailMusicCoverImage({
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final DetailMusicController detailMusicController = Get.find();

    return Expanded(
      child: Container(
        width: double.infinity,
        height: double.infinity,
        padding: EdgeInsets.symmetric(vertical: 30.h, horizontal: 10.w),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15.r),
          child: Obx(
            () => CachedNetworkImage(
              imageUrl:
                  detailMusicController.currentMediaItem?.artUri?.toString() ?? '',
              fit: BoxFit.cover,
              filterQuality: FilterQuality.low,
              memCacheHeight: 600,
              memCacheWidth: 600,
              maxHeightDiskCache: 500,
              maxWidthDiskCache: 500,
              progressIndicatorBuilder: (context, url, progress) {
                return Image.asset(
                  'assets/images/placeholder_cover_music.png',
                  fit: BoxFit.cover,
                  cacheHeight: 400,
                  cacheWidth: 400,
                );
              },
              errorWidget: (context, exception, stackTrace) {
                return Image.asset(
                  'assets/images/placeholder_cover_music.png',
                  fit: BoxFit.cover,
                  cacheHeight: 400,
                  cacheWidth: 400,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
