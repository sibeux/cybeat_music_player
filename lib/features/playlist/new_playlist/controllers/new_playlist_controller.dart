import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/toast.dart';
import 'package:cybeat_music_player/common/utils/url_formatter.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:cybeat_music_player/features/home/controllers/home_controller.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';

class NewPlaylistController extends GetxController {
  var namePlaylist = ''.obs;

  void onChange(String value) {
    namePlaylist.value = value;
  }

  Future<void> addNewPlaylist(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      showRemoveAlbumToast('Playlist name cannot be empty');
      return;
    }

    final homeController = Get.find<HomeController>();
    final url = resolvePlaylistEndpoint('crud.php');

    try {
      final response = await DioClient().dio.post(
        url,
        data: {'title': trimmed},
      );
      final data = response.data;
      if ((response.statusCode == 200 || response.statusCode == 201) &&
          data is Map &&
          data['status'] == 'success') {
        showRemoveAlbumToast('Playlist added to your library');
        await homeController.initializeAlbum();
      } else {
        final msg = data is Map ? data['message']?.toString() : null;
        logWarning('Failed to create playlist: $data');
        showRemoveAlbumToast(msg ?? 'Failed to create playlist');
      }
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? e.response?.data['message']?.toString()
          : null;
      logError('Error add new playlist: ${e.response?.data ?? e.message}');
      showRemoveAlbumToast(msg ?? 'Failed to create playlist');
    } catch (e) {
      logError('Error add new playlist: $e');
      showRemoveAlbumToast('Failed to create playlist');
    }
  }
}
