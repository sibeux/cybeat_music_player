import 'package:audio_service/audio_service.dart';
import 'package:cybeat_music_player/core/controllers/music_player_controller.dart';
import 'package:cybeat_music_player/core/models/filter_item.dart';
import 'package:cybeat_music_player/core/models/album.dart';
import 'package:cybeat_music_player/core/services/album_service.dart';
import 'package:cybeat_music_player/core/services/auth_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:pull_to_refresh/pull_to_refresh.dart';

class HomeController extends GetxController {
  final AlbumService albumService = Get.find<AlbumService>();
  final AuthService authService = Get.find<AuthService>();
  final MusicPlayerController musicPlayerController = Get.find();

  var filterIsTapped = false.obs;
  var isTapped = false.obs;

  RxBool get hasMoreAlbums => albumService.hasMoreAlbums;

  RxList<Album?> get selectedAlbum => albumService.selectedAlbum;
  RxList<Album> get initiateAlbum => albumService.initiateAlbum;
  RxList<int> get filterChildren => albumService.filterChildren;
  RxList<FilterItem> get generateFilter => albumService.generateFilter;
  RxString get selectedFilter => albumService.homeSelectedFilter;
  RxInt get albumCountGrid => albumService.albumCountGrid;
  RxList get allAlbumChildren => albumService.allAlbumChildren;
  dynamic get getSelectedFilter => albumService.getSelectedFilter;
  RxList get fourCoverPlaylist => albumService.fourCoverPlaylist;
  RxList get fourCoverCategory => albumService.fourCoverCategory;
  dynamic get sortValue => albumService.sortValue;
  RxList<Album> get playlistCreatedList => albumService.playlistCreatedList;
  bool get isLoading => albumService.isHomeLoading.value;
  RxString get fullName => authService.fullName;
  bool get isAuthenticated => authService.isAuthenticated;

  MediaItem? get currentMediaItem => musicPlayerController.getCurrentMediaItem;

  @override
  void onInit() async {
    // Ambil data filter sort dari Shared Preferences
    await albumService.getSortBy();
    // Dapatkan mode music listview.
    await albumService.getSimpleMode();
    // Ambil data album dari database
    initializeAlbum();
    super.onInit();
  }

  Future<void> initializeAlbum() async {
    await albumService.initializeAlbum();
  }

  Future<void> onLoading(RefreshController refreshController) async {
    if (!albumService.hasMoreAlbums.value) {
      refreshController.loadNoData();
      return;
    }

    final loaded = await albumService.loadMoreAlbums();
    isTapped.value = !isTapped.value;
    if (loaded && albumService.hasMoreAlbums.value) {
      refreshController.loadComplete();
    } else if (loaded && !albumService.hasMoreAlbums.value) {
      refreshController.loadNoData();
    } else if (!albumService.hasMoreAlbums.value) {
      refreshController.loadNoData();
    } else {
      refreshController.loadFailed();
    }
  }

  Future<void> onRefresh(RefreshController refreshController) async {
    await initializeAlbum();
    refreshController.resetNoData();
    refreshController.refreshCompleted();
  }

  void pinAlbum(String uid, String type) {
    albumService.pinAlbum(uid, type);
    isTapped.value = !isTapped.value;
  }

  void unpinAlbum(String uid, String type) {
    albumService.unpinAlbum(uid, type);
    isTapped.value = !isTapped.value;
  }

  void removePlaylist(String uid, String type) {
    albumService.removePlaylist(uid, type);
    isTapped.value = !isTapped.value;
  }

  void onTapFilter({required String filter}) {
    albumService.onTapFilter(filter: filter);
    filterIsTapped.value = !filterIsTapped.value;
    initializeAlbum();
  }

  void onResetFilter() {
    albumService.onResetFilter();
    filterIsTapped.value = !filterIsTapped.value;
    initializeAlbum();
  }

  void updateLastPlayedAlbum(String uid, String type) async {
    final needRebuild = await albumService.updateLastPlayedAlbum(uid, type);
    if (needRebuild) {
      isTapped.value = !isTapped.value;
    }
  }

  Future<void> saveSortBy(String title) async {
    await albumService.saveSortBy(title);
    initializeAlbum();
  }

  void updateChildren(List<Album> playlist) {
    albumService.updateAllAlbumChildren(playlist);
    isTapped.value = !isTapped.value;
  }

  void changeLayoutGrid() {
    albumService.changeLayoutGrid();
  }

  void setCurrentMediaItem(MediaItem mediaItem) {
    musicPlayerController.updateCurrentMediaItem(mediaItem);
  }

  void openAlbum(
      {required Album album,
      required MusicPlayerController musicPlayerController}) {
    musicPlayerController.openAlbum(album: album);
  }

  void openDrawer(BuildContext context) {
    Scaffold.of(context).openDrawer();
  }
}
