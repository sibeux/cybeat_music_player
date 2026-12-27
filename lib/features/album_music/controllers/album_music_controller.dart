import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:cybeat_music_player/common/utils/toast.dart';
import 'package:cybeat_music_player/core/controllers/audio_state_controller.dart';
import 'package:cybeat_music_player/core/controllers/music_player_controller.dart';
import 'package:cybeat_music_player/core/models/music.dart';
import 'package:cybeat_music_player/core/services/album_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:pull_to_refresh/pull_to_refresh.dart';

class AlbumMusicController extends GetxController {
  final AudioStateController audioStateController = Get.find();
  final musicPlayerController = Get.find<MusicPlayerController>();
  final AlbumService albumService = Get.find();
  final textController = TextEditingController();

  var flexibleSpaceMachineHeight = 0.0.obs;
  var jumlahMusicDitampilkan = 0.obs;
  var countMusicAlbum = 0;
  var sisaJumlahMusicTersedia = 0;

  var textValue = ''.obs;
  var filteredMusic = RxList<Music>([]);

  var isTapSearch = false.obs;
  var isTyping = false.obs;
  var isSearch = false.obs;
  var isKeybordFocus = false.obs;
  var isSearchingApi = false.obs;
  var hasMoreSearch = false.obs;
  var isLoadingMoreSearch = false.obs;
  var underLoadingFetchMusic = false;
  bool _isStartingShuffle = false;

  Timer? _searchDebounce;
  CancelToken? _searchCancelToken;
  Worker? _playlistWorker;
  String? _searchNextCursor;
  int _searchSession = 0;

  @override
  void onInit() {
    super.onInit();
    _playlistWorker = ever(audioStateController.getPlaylist, (value) {
      jumlahMusicDitampilkan.value = value.length >= 100 ? 100 : value.length;
      sisaJumlahMusicTersedia = value.length - jumlahMusicDitampilkan.value;
    });
  }

  bool get usesApiSearch {
    final album = musicPlayerController.currentViewedAlbum.value ??
        musicPlayerController.currentActivePlaylist.value;
    final type = album?.type.toLowerCase() ?? '';
    return type == 'playlist' || type == 'category';
  }

  @override
  void onClose() {
    _playlistWorker?.dispose();
    _searchDebounce?.cancel();
    _searchCancelToken?.cancel();
    super.onClose();
  }

  RxBool get initAlbumLoading => audioStateController.initAlbumLoading;
  RxString get defaultAlbumColor => albumService.defaultAlbumColor;
  bool get isSimpleMode => albumService.isSimpleMode.value;
  RxList<Music> get getPlaylist => audioStateController.getPlaylist;

  Future<void> shuffleMusic() async {
    if (_isStartingShuffle) return;
    if (initAlbumLoading.value) {
      showRemoveAlbumToast('Wait a moment...');
    } else if (audioStateController.isAlbumEmpty.value) {
      showRemoveAlbumToast('Album is empty');
    } else {
      _isStartingShuffle = true;
      try {
        final viewedAlbum = musicPlayerController.currentViewedAlbum.value;
        if (viewedAlbum != null) {
          musicPlayerController.setActivePlaylist(viewedAlbum);
        }
        musicPlayerController.setPlayingPlaylist(audioStateController.playlist);
        if (viewedAlbum != null) {
          await musicPlayerController.ensureQueueIdsLoaded(viewedAlbum);
        }
        musicPlayerController.seekNextButton(isFromShuffleButton: true);
        Get.toNamed('/detail');
      } finally {
        _isStartingShuffle = false;
      }
    }
  }

  void toggleTapIconSearch() {
    if (initAlbumLoading.value) {
      showRemoveAlbumToast('Wait a moment...');
    } else if (audioStateController.isAlbumEmpty.value) {
      showRemoveAlbumToast('Album is empty');
    } else {
      isTapSearch.value = !isTapSearch.value;
      filterAlbum('');
    }
  }

  void onTyping(String value) {
    isTyping.value = value.isNotEmpty;
    update();
  }

  void onChanged(String value) {
    isTyping.value = value.isNotEmpty;
    textValue.value = value;
    isKeybordFocus.value = true;
    filterAlbum(value);
    update();
  }

  void backButtonSearchTapped() async {
    isKeybordFocus.value
        ? await Future.delayed(const Duration(milliseconds: 100), () {
            toggleTapIconSearch();
            isKeybordFocus.value = false;
          })
        : toggleTapIconSearch();
    // untuk menghilangkan keyboard
    FocusManager.instance.primaryFocus?.unfocus();
    clearTextField();
  }

  void clearTextField() {
    textController.clear();
    textValue.value = '';
    isTyping.value = false;
    filterAlbum('');
  }

  void _resetSearchState() {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    _searchCancelToken?.cancel();
    _searchCancelToken = null;
    _searchNextCursor = null;
    _searchSession++;
    isSearchingApi.value = false;
    hasMoreSearch.value = false;
    isLoadingMoreSearch.value = false;
  }

  void filterAlbum(String value) {
    final trimmed = value.trim();
    if (!usesApiSearch) {
      _resetSearchState();
      final results = audioStateController.playlist
          .where((music) =>
              music.title.toLowerCase().contains(value.toLowerCase()) ||
              music.artist.toLowerCase().contains(value.toLowerCase()))
          .toList();
      filteredMusic.value = results;
      isSearch.value = !isSearch.value;
      return;
    }

    _resetSearchState();
    if (trimmed.isEmpty) {
      filteredMusic.clear();
      isSearch.value = !isSearch.value;
      return;
    }

    isSearchingApi.value = true;
    final session = _searchSession;
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      _executeApiSearch(query: trimmed, session: session);
    });
  }

  Future<void> _executeApiSearch({
    required String query,
    required int session,
    String? cursor,
  }) async {
    final album = musicPlayerController.currentViewedAlbum.value ??
        musicPlayerController.currentActivePlaylist.value;
    if (album == null) {
      if (session == _searchSession) {
        isSearchingApi.value = false;
        isLoadingMoreSearch.value = false;
      }
      return;
    }

    final type = album.type.toLowerCase();
    final isLoadMore = cursor != null && cursor.isNotEmpty;

    _searchCancelToken?.cancel();
    final cancelToken = CancelToken();
    _searchCancelToken = cancelToken;

    if (isLoadMore) {
      isLoadingMoreSearch.value = true;
    } else {
      isSearchingApi.value = true;
    }

    try {
      final responseBody = await audioStateController.audioRepository.getSongsV2(
        albumType: type,
        albumId: album.uid,
        limit: AudioStateController.v2PageSize,
        cursor: cursor,
        includeTotal: !isLoadMore,
        search: query,
        cancelToken: cancelToken,
      );
      if (session != _searchSession) return;

      final List<dynamic> data =
          (responseBody['data'] as List<dynamic>?) ?? <dynamic>[];
      final Map<String, dynamic> meta =
          (responseBody['meta'] as Map<String, dynamic>?) ?? {};

      final startIndex = isLoadMore ? filteredMusic.length + 1 : 1;
      final mapped = data
          .asMap()
          .entries
          .map((entry) => audioStateController.mapSongItemToMusic(
                entry.value,
                type: type,
                downloadedIds: audioStateController.uidDownloadedSongs,
                indexNumber: startIndex + entry.key,
              ))
          .toList();

      musicPlayerController.cacheSongs(mapped);
      if (isLoadMore) {
        filteredMusic.addAll(mapped);
      } else {
        filteredMusic.assignAll(mapped);
      }

      _searchNextCursor = meta['next_cursor']?.toString();
      hasMoreSearch.value = meta['has_more'] == true &&
          _searchNextCursor != null &&
          _searchNextCursor!.isNotEmpty;
      isSearch.value = !isSearch.value;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (session == _searchSession && !isLoadMore) {
        filteredMusic.clear();
        hasMoreSearch.value = false;
      }
    } catch (_) {
      if (session == _searchSession && !isLoadMore) {
        filteredMusic.clear();
        hasMoreSearch.value = false;
      }
    } finally {
      if (session == _searchSession) {
        isSearchingApi.value = false;
        isLoadingMoreSearch.value = false;
      }
    }
  }

  Future<bool> loadMoreSearchResults() async {
    final query = textValue.value.trim();
    if (!usesApiSearch ||
        query.isEmpty ||
        isSearchingApi.value ||
        isLoadingMoreSearch.value ||
        !hasMoreSearch.value ||
        _searchNextCursor == null ||
        _searchNextCursor!.isEmpty) {
      return false;
    }
    final beforeCount = filteredMusic.length;
    await _executeApiSearch(
      query: query,
      session: _searchSession,
      cursor: _searchNextCursor,
    );
    return filteredMusic.length > beforeCount;
  }

  void updateLastPlayedAlbum(String uid, String type) async {
    await albumService.updateLastPlayedAlbum(uid, type);
  }

  void rebuildPlaylist() {
    // Untuk build ulang susunan album di home screen.
    if (musicPlayerController.isNeedRebuildLastPlaylist.value) {
      musicPlayerController.isNeedRebuildLastPlaylist.value = false;
      // Method untuk update playlsit terakhir yang diputar.
      final album = musicPlayerController.currentActivePlaylist.value ??
          musicPlayerController.currentViewedAlbum.value;
      if (album != null) {
        updateLastPlayedAlbum(album.uid, album.type);
      }
    }
  }

  void getToAddAllMusicToPlaylistScreen() {
    if (initAlbumLoading.value) {
      showRemoveAlbumToast('Wait a moment...');
    } else if (audioStateController.isAlbumEmpty.value) {
      showRemoveAlbumToast('Album is empty');
    } else {
      Get.toNamed("/add_all_music_to_playlist");
    }
  }

  void navigateToDetailMusicScreen({
    required int index,
    required Music music,
  }) {
    FocusManager.instance.primaryFocus?.unfocus();
    final mediaItem = MediaItem(
      id: music.musicId.toString(),
      title: music.title,
      album: music.album,
      artUri: Uri.parse(music.cover),
      artist: music.artist,
      extras: music.extras?.toMap() ?? {},
    );
    final musicList = audioStateController.playlist;
    Get.toNamed('/detail');
    if (musicPlayerController.getCurrentMediaItem?.id == "" ||
        musicPlayerController.getCurrentMediaItem?.id !=
            music.musicId.toString()) {
      if (musicPlayerController.currentViewedAlbum.value != null) {
        musicPlayerController.setActivePlaylist(
            musicPlayerController.currentViewedAlbum.value!);
      }
      musicPlayerController.setPlayingPlaylist(musicList);
      musicPlayerController.playMusicNow(
        mediaItem: mediaItem,
        audioStateController: audioStateController,
      );
    }
  }

  Future<void> onLoading(RefreshController refreshController) async {
    if (isTapSearch.value && usesApiSearch && textValue.value.trim().isNotEmpty) {
      if (hasMoreSearch.value) {
        final loaded = await loadMoreSearchResults();
        if (loaded && hasMoreSearch.value) {
          refreshController.loadComplete();
        } else {
          refreshController.loadNoData();
        }
      } else {
        refreshController.loadNoData();
      }
      return;
    }

    if (audioStateController.hasMoreSongs.value) {
      final loaded = await audioStateController.loadMoreSongs();
      if (loaded) {
        if (textValue.value.isNotEmpty) {
          filterAlbum(textValue.value);
        }
        jumlahMusicDitampilkan.value = audioStateController.playlist.length;
        if (audioStateController.hasMoreSongs.value) {
          refreshController.loadComplete();
        } else {
          refreshController.loadNoData();
        }
      } else {
        refreshController.loadNoData();
      }
      return;
    }

    if (!underLoadingFetchMusic && sisaJumlahMusicTersedia == 0) {
      refreshController.loadNoData();
    } else {
      if (sisaJumlahMusicTersedia >= 100) {
        jumlahMusicDitampilkan.value += 100;
        sisaJumlahMusicTersedia -= 100;
      } else {
        jumlahMusicDitampilkan.value += sisaJumlahMusicTersedia;
        sisaJumlahMusicTersedia = 0;
      }
      refreshController.loadComplete();
    }
  }
}
