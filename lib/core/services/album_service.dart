import 'dart:convert';

import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/toast.dart';
import 'package:cybeat_music_player/common/utils/url_formatter.dart';
import 'package:cybeat_music_player/core/mappers/album_mapper.dart';
import 'package:cybeat_music_player/core/models/filter_item.dart';
import 'package:cybeat_music_player/core/models/album.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:cybeat_music_player/core/repositories/album_repository.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:string_validator/string_validator.dart';

class AlbumService extends GetxService {
  final AlbumRepository _albumRepository = AlbumRepository();
  // Ini adalah daftar list yang akan ditampilkan di home screen.
  var initiateAlbum = RxList<Album>([]); // diakses oleh home_screen.dart
  var allAlbumList = RxList<Album>([]);
  var alphabeticalList = RxList<Album>([]);
  var recentsList = RxList<Album>([]);
  var onlyCategoryList = RxList<Album>([]);
  var onlyAlbumList = RxList<Album>([]);
  // Ini adalah daftar playlist yang dibuat oleh user.
  var playlistCreatedList =
      RxList<Album>([]); // diakses oleh music_playlist_screen.dart
  var gdriveApiKeyList = RxList<dynamic>([]);

  var allAlbumChildren = RxList([]);
  var selectedAlbum = RxList<Album?>([]);

  var defaultAlbumColor = "ffffff".obs;

  var isHomeLoading = false.obs;
  var hasMoreAlbums = false.obs;
  var isLoadingMoreAlbums = false.obs;
  static const int homePageSize = 18;
  int _albumOffset = 0;
  int _albumSession = 0;
  // Use in setting app and album music screen
  var isSimpleMode = false.obs;

  // ============================== homeSortPreferencesController ==============================
  final homeSortPreferences = ''.obs;
  final isTapHomeSort = false.obs;
  final Future<SharedPreferences> _prefs = SharedPreferences.getInstance();

  // =============================== homeFilterAlbumController ==============================
  var initialFilter = RxList<FilterItem>(
    [
      FilterItem(filter: 'playlist', text: 'Playlist'),
      FilterItem(filter: 'album', text: 'Album'),
      FilterItem(filter: 'category', text: 'Category'),
    ],
  );

  var generateFilter = RxList<FilterItem>(
    [
      FilterItem(filter: 'playlist', text: 'Playlist'),
      FilterItem(filter: 'album', text: 'Album'),
      FilterItem(filter: 'category', text: 'Category'),
    ],
  );

  var filterChildren = RxList<int>([0, 1, 2]);
  var homeSelectedFilter = ''.obs;

  var jumlahPin = 0.obs;
  var albumCountGrid = 3.obs;

  var fourCoverCategory = RxList<dynamic>([]);
  var fourCoverPlaylist = RxList<dynamic>([]);

  Future<void> _ensureGdriveApiKeys() async {
    if (gdriveApiKeyList.isNotEmpty) return;
    final String api = getEndpoint('GDRIVE_API_URL');
    try {
      final apiResponse = await http.get(
        Uri.parse(api),
        headers: const {'Accept': 'application/json'},
      );
      final body = apiResponse.body.trimLeft();
      if (apiResponse.statusCode == 200 &&
          (body.startsWith('[') || body.startsWith('{'))) {
        gdriveApiKeyList.value = json.decode(body);
      } else {
        final preview = body.length > 200 ? body.substring(0, 200) : body;
        logWarning(
          'GDRIVE_API_URL returned non-JSON (status ${apiResponse.statusCode}): $preview',
        );
      }
    } catch (e) {
      logWarning('Failed to fetch GDRIVE_API_URL: $e');
    }
  }

  Future<void> initializeAlbum() async {
    isHomeLoading.value = true;
    isLoadingMoreAlbums.value = false;
    hasMoreAlbums.value = false;
    _albumOffset = 0;
    final int session = ++_albumSession;
    jumlahPin.value = 0;

    try {
      // Run GDRIVE_API_URL fetch and album fetch in parallel to eliminate sequential wait.
      final results = await Future.wait<dynamic>([
        _ensureGdriveApiKeys(),
        _albumRepository.fetchAlbums(
          sort: sortValue,
          filter: getSelectedFilter,
          limit: homePageSize,
          offset: 0,
        ),
      ]);
      if (session != _albumSession) return;

      final response = results[1] as Map<String, Object?>;

      final dataMap = response['data'] as Map<String, dynamic>?;
      final meta = response['meta'] as Map<String, dynamic>?;

      // Kumpulkan semua list sesuai filter aktif (aman juga jika backend lama belum filter).
      final activeFilter = getSelectedFilter.toLowerCase();
      final allRawData = [
        if (activeFilter.isEmpty || activeFilter == 'album')
          ...(dataMap?['album'] ?? []),
        if (activeFilter.isEmpty || activeFilter == 'category')
          ...(dataMap?['category'] ?? []),
        if (activeFilter.isEmpty || activeFilter == 'playlist')
          ...(dataMap?['playlist'] ?? []),
      ];

      // Map semuanya sekaligus
      final List<Album> list = allRawData.map((item) {
        final album = AlbumMapper.fromMap(
          item,
          currentPinCount: jumlahPin.value,
          gdriveApiKeyList: gdriveApiKeyList,
        );

        // Update jumlah pin secara reaktif jika perlu
        if (album.pin == 'true') jumlahPin.value++;

        return album;
      }).toList();

      final rawAlbums = (dataMap?['album'] as List<dynamic>?) ?? const [];
      hasMoreAlbums.value =
          (activeFilter.isEmpty || activeFilter == 'album') &&
              meta?['has_more'] == true;
      _albumOffset =
          int.tryParse(meta?['next_offset']?.toString() ?? '') ??
              rawAlbums.length;

      // Distribusikan ke UI/State
      _updateLists(list);

      logSuccess(
          'Successfully initialized album with ${list.length} items (hasMore=${hasMoreAlbums.value})');
    } catch (e, st) {
      if (session != _albumSession) return;
      _updateLists([]);
      hasMoreAlbums.value = false;
      _albumOffset = 0;
      logError('Error initializeAlbum: $e. Stacktrace: $st');
    } finally {
      if (session == _albumSession) {
        isHomeLoading.value = false;
      }
    }
  }

  Future<bool> loadMoreAlbums() async {
    final activeFilter = getSelectedFilter.toLowerCase();
    if (activeFilter.isNotEmpty && activeFilter != 'album') {
      hasMoreAlbums.value = false;
      return false;
    }
    if (isHomeLoading.value ||
        isLoadingMoreAlbums.value ||
        !hasMoreAlbums.value) {
      return false;
    }

    final int session = _albumSession;
    isLoadingMoreAlbums.value = true;
    try {
      final response = await _albumRepository.fetchAlbums(
        sort: sortValue,
        filter: getSelectedFilter,
        limit: homePageSize,
        offset: _albumOffset,
      );
      if (session != _albumSession) return false;

      final dataMap = response['data'] as Map<String, dynamic>?;
      final meta = response['meta'] as Map<String, dynamic>?;
      final rawAlbums = (dataMap?['album'] as List<dynamic>?) ?? const [];

      final existingKeys = initiateAlbum
          .map((a) => '${a.type.toLowerCase()}:${a.uid}')
          .toSet();

      final List<Album> newAlbums = [];
      for (final item in rawAlbums) {
        final album = AlbumMapper.fromMap(
          item,
          currentPinCount: jumlahPin.value,
          gdriveApiKeyList: gdriveApiKeyList,
        );
        final key = '${album.type.toLowerCase()}:${album.uid}';
        if (!existingKeys.add(key)) continue;
        if (album.pin == 'true') jumlahPin.value++;
        newAlbums.add(album);
      }

      if (newAlbums.isNotEmpty) {
        final startIdx = initiateAlbum.length;
        initiateAlbum.addAll(newAlbums);
        allAlbumList.addAll(newAlbums);
        onlyAlbumList.addAll(
          newAlbums.where((p) => p.type.toLowerCase() == 'album'),
        );
        allAlbumChildren.addAll(
          List.generate(newAlbums.length, (i) => startIdx + i),
        );
        selectedAlbum.addAll(newAlbums);

        final alpha = List<Album>.from(allAlbumList)
          ..sort((a, b) =>
              a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        alphabeticalList.value = alpha;

        final recents = List<Album>.from(allAlbumList)
          ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
        recentsList.value = recents;
      }

      hasMoreAlbums.value = meta?['has_more'] == true;
      _albumOffset =
          int.tryParse(meta?['next_offset']?.toString() ?? '') ??
              (_albumOffset + rawAlbums.length);

      logSuccess(
          'Loaded ${newAlbums.length} more albums (total=${initiateAlbum.length}, hasMore=${hasMoreAlbums.value})');
      return newAlbums.isNotEmpty;
    } catch (e, st) {
      logError('Error loadMoreAlbums: $e. Stacktrace: $st');
      return false;
    } finally {
      if (session == _albumSession) {
        isLoadingMoreAlbums.value = false;
      }
    }
  }

  void _updateLists(List<Album> list) {
    updateAllAlbumChildren(list);
    initiateAlbum.value = list;
    allAlbumList.value = list;

    // Filtering dilakukan di sini agar lebih sentralistik
    onlyAlbumList.value =
        list.where((p) => p.type.toLowerCase() == 'album').toList();
    onlyCategoryList.value =
        list.where((p) => p.type.toLowerCase() == 'category').toList();
    playlistCreatedList.value =
        list.where((p) => p.type.toLowerCase() == 'playlist').toList();
  }

  void updateAllAlbumChildren(List<Album> album) {
    // Sort Master List berdasarkan Pin & Recents dulu
    // Supaya view default (selectedAlbum) itu yang paling relevan
    /***
     * Gunakan List.from(album): Daripada pakai List.generate, lebih singkat dan bersih menggunakan List.from(). 
     * Fungsinya sama, yaitu membuat salinan list baru agar saat alphabeticalList di-sort, 
     * list aslinya tidak ikut berubah (karena di Dart, list adalah reference).
     * ***/
    album.sort((a, b) {
      final aPinned = a.pin == 'true';
      final bPinned = b.pin == 'true';

      // Grup: pinned duluan
      if (aPinned != bPinned) return aPinned ? -1 : 1;

      if (aPinned && bPinned) {
        // Keduanya pinned → urutkan pinAt terlama dulu (ascending)
        return a.pinAt.compareTo(b.pinAt);
      } else if (sortValue == 'title') {
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      } else {
        // Keduanya tidak pinned → urutkan terbaru dulu (descending)
        final String timeA =
            a.playedAt.isAfter(a.createdAt) ? a.playedAt : a.createdAt;
        final String timeB =
            b.playedAt.isAfter(b.createdAt) ? b.playedAt : b.createdAt;
        return timeB.compareTo(timeA);
      }
    });

    // Baru masukkan ke view-view spesifik
    allAlbumChildren.value = List.generate(album.length, (i) => i);

    // selectedAlbum sekarang otomatis punya urutan Pin di atas
    selectedAlbum.value = List.from(album);

    // View Alphabetical (Sort mandiri)
    alphabeticalList.value = List.from(album);
    alphabeticalList
        .sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

    // View Recents (Sort mandiri)
    recentsList.value = List.from(album);
    recentsList.sort((a, b) => b.playedAt.compareTo(a.playedAt));
  }

  void pinAlbum(String uid, String type) {
    final indexPin = jumlahPin.value;
    final index = selectedAlbum.indexWhere((playlist) => playlist?.uid == uid && playlist?.type == type);
    final currentChild =
        allAlbumChildren[index]; // Simpan elemen dari indeks index
    final currentAlbum =
        selectedAlbum[index]; // Simpan elemen dari indeks index

    allAlbumChildren.removeAt(index); // Hapus elemen dari indeks index
    selectedAlbum.removeAt(index); // Hapus elemen dari indeks index

    allAlbumChildren.insert(
        indexPin, currentChild); // Sisipkan kembali elemen ke indeks pin
    selectedAlbum.insert(
        indexPin, currentAlbum); // Sisipkan kembali elemen ke indeks pin

    setPinData(action: 'pin', albumId: uid, albumType: currentAlbum!.type);
    jumlahPin.value++;
  }

  void unpinAlbum(String uid, String type) {
    final currentIndex =
        selectedAlbum.indexWhere((playlist) => playlist?.uid == uid && playlist?.type == type);
    final alphabeticalIndex =
        alphabeticalList.indexWhere((playlist) => playlist.uid == uid && playlist.type == type);
    final recentsIndex =
        recentsList.indexWhere((playlist) => playlist.uid == uid && playlist.type == type);
    int normalIndex = 0;

    if (sortValue == 'title') {
      normalIndex = getNearestindex(alphabeticalIndex, 'title');
    } else if (sortValue == 'uid') {
      normalIndex = getNearestindex(recentsIndex, 'uid');
    }

    // check current index
    final currentChild = allAlbumChildren[currentIndex];
    final currentAlbum = selectedAlbum[currentIndex];

    // remove data from current index
    allAlbumChildren.removeAt(currentIndex);
    selectedAlbum.removeAt(currentIndex);

    // insert data to normal index
    allAlbumChildren.insert(normalIndex, currentChild);
    selectedAlbum.insert(normalIndex, currentAlbum);

    setPinData(action: 'unpin', albumId: uid, albumType: currentAlbum!.type);
    jumlahPin.value--;
  }

  Future<bool> setPinData({
    required String action,
    required String albumId,
    required String albumType,
  }) async {
    try {
      final result = await _albumRepository.setPinData(
        action: action,
        albumId: albumId,
        albumType: albumType,
      );

      if (result['status'] == 'success') {
        logInfo('Successfully ${action}ned $albumType with id $albumId');
        return true;
      } else {
        logWarning(
            'Failed to $action album with id $albumId. Message: ${result['message']}');
        return false;
      }
    } catch (e) {
      logError('Error in setPinData for album with id $albumId: $e');
      return false;
    }
  }

  Future<bool> updateLastPlayedAlbum(String uid, String type) async {
    String sort = sortValue;
    final indexPin = jumlahPin.value;
    final index = selectedAlbum.indexWhere((playlist) => playlist?.uid == uid && playlist?.type == type);
    final currentChild = allAlbumChildren[index];
    final currentAlbum = selectedAlbum[index];

    await Future.delayed(const Duration(milliseconds: 300));

    if (sort == 'uid' && currentAlbum?.pin == 'false') {
      allAlbumChildren.removeAt(index);
      selectedAlbum.removeAt(index);
      allAlbumChildren.insert(indexPin, currentChild);
      selectedAlbum.insert(indexPin, currentAlbum);
      return true;
    } else {
      return false;
    }
  }

  int getNearestindex(int filterIndex, String filter) {
    final numPin = jumlahPin.value;
    var selisih = selectedAlbum.length - 1;
    var isNegative = false;
    var index = 0;

    for (var i = numPin; i < selectedAlbum.length; i++) {
      if (filter == 'title') {
        final replacementIndex = alphabeticalList
            .indexWhere((playlist) => playlist.uid == selectedAlbum[i]?.uid && playlist.type == selectedAlbum[i]?.type);
        if ((replacementIndex - filterIndex).abs() < selisih) {
          selisih = (replacementIndex - filterIndex).abs();
          isNegative = filterIndex - replacementIndex < 0;
          index = i;
        }
      } else if (filter == 'uid') {
        final replacementIndex = recentsList
            .indexWhere((playlist) => playlist.uid == selectedAlbum[i]?.uid && playlist.type == selectedAlbum[i]?.type);
        if ((replacementIndex - filterIndex).abs() < selisih) {
          selisih = (replacementIndex - filterIndex).abs();
          isNegative = filterIndex - replacementIndex < 0;
          index = i;
        }
      }
    }
    return isNegative ? index - 1 : index;
  }

  void removePlaylist(String uid, String type) {
    // Cari index dari playlist yang akan dihapus di dalam seluruh album/playlist.
    final index = selectedAlbum.indexWhere((playlist) => playlist?.uid == uid && playlist?.type == type);
    // Cari index dari playlist yang akan dihapus di dalam list playlist.
    final indexPlaylist =
        playlistCreatedList.indexWhere((playlist) => playlist.uid == uid && playlist.type == type);

    allAlbumChildren.removeAt(index);
    selectedAlbum.removeAt(index);
    playlistCreatedList.removeAt(indexPlaylist);
  }

  void changeLayoutGrid() {
    if (albumCountGrid.value == 3) {
      albumCountGrid.value = 1;
    } else {
      albumCountGrid.value = 3;
    }
  }

  // ============================== homeFilterAlbumController ==============================

  void onTapFilter({required String filter}) {
    var index =
        generateFilter.indexWhere((element) => element.filter == filter);

    final currentChild = filterChildren[index];
    final currentFilter = generateFilter[index];
    filterChildren.removeAt(index);
    generateFilter.removeAt(index);
    filterChildren.insert(0, currentChild);
    generateFilter.insert(0, currentFilter);

    filterChildren.insert(0, 4);
    generateFilter.insert(0, FilterItem(filter: 'cancel', text: 'Cancel'));

    homeSelectedFilter.value = filter;
  }

  void onResetFilter() {
    var initialIndex = initialFilter
        .indexWhere((element) => element.filter == homeSelectedFilter.value);
    var currentIndex = generateFilter
        .indexWhere((element) => element.filter == homeSelectedFilter.value);

    final currentChild = filterChildren[currentIndex];
    final currentFilter = generateFilter[currentIndex];
    filterChildren.removeAt(currentIndex);
    generateFilter.removeAt(currentIndex);

    filterChildren.removeAt(0);
    generateFilter.removeAt(0);

    filterChildren.insert(initialIndex, currentChild);
    generateFilter.insert(initialIndex, currentFilter);

    homeSelectedFilter.value = '';
  }

  String get getSelectedFilter => homeSelectedFilter.value;

  // ========================== homeSortPreferencesController ==========================

  Future<void> saveSortBy(String value) async {
    final SharedPreferences prefs = await _prefs;
    isTapHomeSort.value = !isTapHomeSort.value;

    switch (value) {
      case 'Recents':
        homeSortPreferences.value = 'uid';
        prefs.setString('sort', 'uid');
        break;
      case 'Alphabetical':
        homeSortPreferences.value = 'title';
        prefs.setString('sort', 'title');
        break;
    }
  }

  Future<void> getSortBy() async {
    final SharedPreferences prefs = await _prefs;
    final sort = prefs.getString('sort') ?? 'uid';
    homeSortPreferences.value = sort;
  }

  String get sortValue => homeSortPreferences.value;

  Future<void> editPlaylist(String id, String name) async {
    final playlistId = int.tryParse(id);
    final trimmed = name.trim();
    if (playlistId == null || playlistId <= 0 || trimmed.isEmpty) {
      showRemoveAlbumToast('Invalid playlist name or ID');
      return;
    }

    final existing =
        playlistCreatedList.firstWhereOrNull((p) => p.uid == id);
    final cover = existing?.image['default_cover']?.toString() ?? '';
    final url = resolvePlaylistEndpoint('crud.php');

    try {
      final response = await DioClient().dio.patch(
        url,
        data: {
          'id': playlistId,
          'title': trimmed,
          'cover': cover,
        },
      );
      final data = response.data;
      if (response.statusCode == 200 &&
          data is Map &&
          data['status'] == 'success') {
        showRemoveAlbumToast('Playlist updated');
        await initializeAlbum();
      } else {
        final msg = data is Map ? data['message']?.toString() : null;
        logWarning('Failed to update playlist: $data');
        showRemoveAlbumToast(msg ?? 'Failed to update playlist');
      }
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? e.response?.data['message']?.toString()
          : null;
      logError('Error update playlist: ${e.response?.data ?? e.message}');
      showRemoveAlbumToast(msg ?? 'Failed to update playlist');
    } catch (e) {
      logError('Error update playlist: $e');
      showRemoveAlbumToast('Failed to update playlist');
    }
  }

  void setDominantColorAlbum({required String color}) {
    defaultAlbumColor.value = color;
  }

  Future<void> getDominantColorAlbum({
    required String albumCover,
    required String albumId,
  }) async {
    const func = 'getDominantColorAlbum';
    defaultAlbumColor.value = 'ffffff';
    try {
      final Map<String, dynamic> result =
          await _albumRepository.getDominantColorAlbum(
        albumCover: albumCover,
        albumId: albumId,
      );
      if (result['status'] == 'success') {
        if (albumId == result['albumId']) {
          setDominantColorAlbum(color: result["dominant_color"]["bg_color"]);
        }
        logInfo('Successfully $func with albumId $albumId');
      } else {
        logWarning(
            'Failed to $func album with id $albumId. Message: ${result['message']}');
      }
    } catch (e) {
      logError('Error in $func for album with id $albumId: $e');
    }
  }

  Future<void> getSimpleMode() async {
    final SharedPreferences prefs = await _prefs;
    final simpleMode = prefs.getBool('simple_mode') ?? false;
    isSimpleMode.value = simpleMode;
  }

  void toggleSimpleMode(bool value) async {
    final SharedPreferences prefs = await _prefs;
    isSimpleMode.value = value;

    if (value == true) {
      prefs.setBool('simple_mode', true);
    } else {
      prefs.setBool('simple_mode', false);
    }
  }
}
