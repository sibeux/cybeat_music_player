import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/toast.dart';
import 'package:cybeat_music_player/common/utils/url_formatter.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:cybeat_music_player/features/home/controllers/home_controller.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';

class DeletePlaylistController extends GetxController {
  Future<void> deletePlaylist(String id, String type) async {
    final homeAlbumGridController = Get.find<HomeController>();
    final playlistId = int.tryParse(id);
    if (playlistId == null || playlistId <= 0) {
      showRemoveAlbumToast('Invalid playlist ID');
      return;
    }

    final url = resolvePlaylistEndpoint('crud.php');

    try {
      final response = await DioClient().dio.delete(
        url,
        queryParameters: {'id': playlistId},
      );
      final data = response.data;
      if (response.statusCode == 200 &&
          data is Map &&
          data['status'] == 'success') {
        homeAlbumGridController.removePlaylist(id, type);
        showRemoveAlbumToast('Playlist deleted');
      } else {
        final msg = data is Map ? data['message']?.toString() : null;
        logWarning('Failed to delete playlist: $data');
        showRemoveAlbumToast(msg ?? 'Failed to delete playlist');
      }
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? e.response?.data['message']?.toString()
          : null;
      logError('Error delete playlist: ${e.response?.data ?? e.message}');
      showRemoveAlbumToast(msg ?? 'Failed to delete playlist');
    } catch (e) {
      logError('Error delete playlist: $e');
      showRemoveAlbumToast('Failed to delete playlist');
    }
  }
}
