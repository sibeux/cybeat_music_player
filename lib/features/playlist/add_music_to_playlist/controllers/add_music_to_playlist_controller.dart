import 'package:audio_service/audio_service.dart';
import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/toast.dart';
import 'package:cybeat_music_player/common/utils/url_formatter.dart';
import 'package:cybeat_music_player/core/controllers/music_download_controller.dart';
import 'package:cybeat_music_player/core/controllers/music_player_controller.dart';
import 'package:cybeat_music_player/core/models/music_playlist.dart';
import 'package:cybeat_music_player/core/controllers/audio_state_controller.dart';
import 'package:cybeat_music_player/core/mappers/album_mapper.dart';
import 'package:cybeat_music_player/core/models/album.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:cybeat_music_player/core/repositories/album_repository.dart';
import 'package:cybeat_music_player/core/services/album_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class AddMusicToPlaylistController extends GetxController {
  final AlbumService albumService = Get.find<AlbumService>();
  final AudioStateController audioStateController = Get.find();
  final AlbumRepository _albumRepository = AlbumRepository();
  var textController = TextEditingController();
  var textValue = ''.obs;

  var playlistCreatedList = RxList<Album>([]);
  var listMusicOnPlaylist = RxList<MusicPlaylist>([]);
  var savedInMusicList = RxList<String>([]);
  var newAddedMusic = RxList<String>([]);
  var addAllMusicId = RxList<String>([]);

  var isTyping = false.obs;
  var isKeybordFocus = false.obs;
  var searchBarTapped = false.obs;
  var isLoadingGetMusicOnPlaylist = false.obs;
  var isLoadingUpdateMusicOnPlaylist = false.obs;
  var isLoadingAddPlaylist = false.obs;
  var isSelectAll = false.obs;

  bool get isHomeLoading => albumService.isHomeLoading.value;
  List<MediaItem> get currentQueue => audioStateController.playlist
      .map(audioStateController.musicToMediaItem)
      .toList();
  bool get isTypingValue => isTyping.value;

  void onChanged(String value) {
    isTyping.value = value.isNotEmpty;
    textValue.value = value;
    isKeybordFocus.value = true;
    update();
  }

  void tapSearchBar(bool value) {
    searchBarTapped.value = value;
  }

  void tapAddMusicToPlaylist(String idPlaylist) {
    newAddedMusic.add(idPlaylist);
  }

  void toggleSelectAll({required bool isBulkSelect, String idMusic = ''}) {
    if (isBulkSelect) {
      if (isSelectAll.value) {
        // Jika sudah select all, maka batalkan select all
        isSelectAll.value = false;
        addAllMusicId.clear();
      } else {
        // Jika belum select all, maka select all
        isSelectAll.value = true;
        addAllMusicId.clear();
        addAllMusicId.addAll(currentQueue.map((e) => e.id).toList());
      }
    } else {
      if (addAllMusicId.contains(idMusic)) {
        addAllMusicId.remove(idMusic);
      } else {
        addAllMusicId.add(idMusic);
      }
      // Cek apakah semua musik sudah dipilih
      if (addAllMusicId.length == currentQueue.length) {
        isSelectAll.value = true;
      } else {
        isSelectAll.value = false;
      }
    }
  }

  void tapRemoveMusicFromPlaylist(String idPlaylist) {
    newAddedMusic.remove(idPlaylist);
  }

  void clearAll() {
    newAddedMusic.clear();
  }

  Future<void> fetchUserPlaylists() async {
    try {
      final response = await _albumRepository.fetchAlbums(
        sort: albumService.sortValue,
        filter: 'playlist',
        limit: 1,
        offset: 0,
      );
      final dataMap = response['data'] as Map<String, dynamic>?;
      final rawPlaylists =
          (dataMap?['playlist'] as List<dynamic>?) ?? const [];

      int pinCount = 0;
      final List<Album> playlists = rawPlaylists
          .whereType<Map>()
          .map((item) {
            final album = AlbumMapper.fromMap(
              Map<String, dynamic>.from(item),
              currentPinCount: pinCount,
              gdriveApiKeyList: albumService.gdriveApiKeyList,
            );
            if (album.pin == 'true') pinCount++;
            return album;
          })
          .toList();

      playlistCreatedList.value = playlists;
    } catch (e) {
      logError('Error fetchUserPlaylists: $e');
      if (playlistCreatedList.isEmpty &&
          albumService.playlistCreatedList.isNotEmpty) {
        playlistCreatedList.value =
            List<Album>.from(albumService.playlistCreatedList);
      }
    }
  }

  Future<void> getMusicOnPlaylist({required String idMusic}) async {
    isLoadingGetMusicOnPlaylist.value = true;
    savedInMusicList.clear();
    newAddedMusic.clear();

    final songId = int.tryParse(idMusic);
    if (songId == null || songId <= 0) {
      await fetchUserPlaylists();
      isLoadingGetMusicOnPlaylist.value = false;
      listMusicOnPlaylist.value = [];
      return;
    }

    final url = resolvePlaylistEndpoint('crud.php');
    try {
      final playlistFuture = fetchUserPlaylists();
      final response = await DioClient().dio.get(
        url,
        queryParameters: {'song_id': songId},
      );
      await playlistFuture;

      final body = response.data;
      final List<dynamic> listData =
          (body is Map && body['data'] is List) ? body['data'] as List : [];

      final List<MusicPlaylist> list = [];
      for (final item in listData) {
        if (item is! Map) continue;
        final playlistId = item['id']?.toString() ?? '';
        final containsSong = item['contains_song'] == true;
        if (containsSong && playlistId.isNotEmpty) {
          savedInMusicList.add(playlistId);
          newAddedMusic.add(playlistId);
          list.add(
            MusicPlaylist(
              uidMusicPlaylist: '',
              uidMusic: idMusic,
              uidPlaylist: playlistId,
              dateAdded: item['created_at']?.toString() ?? '',
            ),
          );
        }
      }
      listMusicOnPlaylist.value = list;
    } catch (e) {
      logError('Error getMusicOnPlaylist: $e');
      listMusicOnPlaylist.value = [];
    } finally {
      isLoadingGetMusicOnPlaylist.value = false;
    }
  }

  Future<void> updateMusicOnPlaylist({
    required String idMusic,
    required AudioStateController audioState,
  }) async {
    isLoadingUpdateMusicOnPlaylist.value = true;

    final songId = int.tryParse(idMusic);
    if (songId == null || songId <= 0) {
      isLoadingUpdateMusicOnPlaylist.value = false;
      showRemoveAlbumToast('Invalid song ID');
      return;
    }

    final url = resolvePlaylistEndpoint('tracks.php');
    final setSaved =
        savedInMusicList.map((e) => int.tryParse(e)).whereType<int>().toSet();
    final setAdded =
        newAddedMusic.map((e) => int.tryParse(e)).whereType<int>().toSet();

    final toRemove = setSaved.difference(setAdded).toList();
    final toAdd = setAdded.difference(setSaved).toList();

    if (toRemove.isEmpty && toAdd.isEmpty) {
      isLoadingUpdateMusicOnPlaylist.value = false;
      Get.back();
      return;
    }

    bool anyAdded = false;
    bool anyRemoved = false;
    bool anyFailed = false;
    final dio = DioClient().dio;

    try {
      for (final playlistId in toAdd) {
        try {
          final response = await dio.post(
            url,
            data: {'playlist_id': playlistId, 'song_id': songId},
          );
          if (response.data is Map && response.data['status'] == 'success') {
            anyAdded = true;
          }
        } on DioException catch (e) {
          if (e.response?.statusCode == 409) {
            anyAdded = true;
          } else {
            anyFailed = true;
            logError(
                'Error adding song $songId to playlist $playlistId: ${e.response?.data ?? e.message}');
          }
        }
      }

      for (final playlistId in toRemove) {
        try {
          final response = await dio.delete(
            url,
            data: {'playlist_id': playlistId, 'song_id': songId},
          );
          if (response.data is Map && response.data['status'] == 'success') {
            anyRemoved = true;
          }
        } on DioException catch (e) {
          if (e.response?.statusCode == 404) {
            anyRemoved = true;
          } else {
            anyFailed = true;
            logError(
                'Error removing song $songId from playlist $playlistId: ${e.response?.data ?? e.message}');
          }
        }
      }

      if (anyFailed) {
        showRemoveAlbumToast('Some playlist changes failed');
      } else if (anyAdded && anyRemoved) {
        showRemoveAlbumToast('Music has been updated on the playlist');
      } else if (anyAdded) {
        showRemoveAlbumToast('Music has been added to the playlist');
      } else if (anyRemoved) {
        showRemoveAlbumToast('Music has been removed from the playlist');
      }
    } catch (e) {
      logError('Error updateMusicOnPlaylist: $e');
      showRemoveAlbumToast('Failed to update playlist');
    } finally {
      isLoadingUpdateMusicOnPlaylist.value = false;
      final musicPlayerController = Get.find<MusicPlayerController>();
      final activePlaylistId =
          int.tryParse(musicPlayerController.currentActivePlaylist.value?.uid ?? '');
      if (activePlaylistId != null &&
          toRemove.contains(activePlaylistId) &&
          musicPlayerController.currentActivePlaylist.value?.type.toLowerCase() ==
              'playlist') {
        audioState.clear();
        musicPlayerController.killMusic();
        audioState.init(musicPlayerController.currentActivePlaylist.value!);
        musicPlayerController.setActivePlaylist(
            musicPlayerController.currentActivePlaylist.value!);

        final musicDownloadController = Get.find<MusicDownloadController>();
        musicDownloadController.rebuildDelete.value =
            !musicDownloadController.rebuildDelete.value;
      }
      Get.back();
    }
  }

  Future<void> addAllMusicToPlaylist({required String idPlaylist}) async {
    final playlistId = int.tryParse(idPlaylist);
    final songIds = addAllMusicId
        .map((id) => int.tryParse(id))
        .whereType<int>()
        .where((id) => id > 0)
        .toSet()
        .toList();

    if (playlistId == null || playlistId <= 0 || songIds.isEmpty) {
      showRemoveAlbumToast('Select at least one song');
      return;
    }

    isLoadingAddPlaylist.value = true;
    final url = resolvePlaylistEndpoint('tracks.php');

    try {
      final response = await DioClient().dio.post(
        url,
        data: {
          'playlist_id': playlistId,
          'song_ids': songIds,
        },
      );
      final data = response.data;
      if (data is Map && data['status'] == 'success') {
        final msg = data['message']?.toString() ??
            'Songs added to playlist';
        showRemoveAlbumToast(msg);
        addAllMusicId.clear();
        isSelectAll.value = false;
      } else {
        final msg = data is Map ? data['message']?.toString() : null;
        showRemoveAlbumToast(msg ?? 'Failed to add songs to playlist');
      }
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? e.response?.data['message']?.toString()
          : null;
      logError('Error addAllMusicToPlaylist: ${e.response?.data ?? e.message}');
      showRemoveAlbumToast(msg ?? 'Failed to add songs to playlist');
    } catch (e) {
      logError('Error addAllMusicToPlaylist: $e');
      showRemoveAlbumToast('Failed to add songs to playlist');
    } finally {
      isLoadingAddPlaylist.value = false;
    }
  }
}
