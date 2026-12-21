import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:cybeat_music_player/common/utils/capitalize.dart';
import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/toast.dart';
import 'package:cybeat_music_player/common/utils/url_formatter.dart';
import 'package:cybeat_music_player/core/audio/cybeat_audio_handler.dart';
import 'package:cybeat_music_player/core/controllers/music_download_controller.dart';
import 'package:cybeat_music_player/core/controllers/music_player_controller.dart';
import 'package:cybeat_music_player/core/models/music.dart';
import 'package:cybeat_music_player/core/models/album.dart';
import 'package:cybeat_music_player/core/models/music_extras.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:cybeat_music_player/core/repositories/audio_repository.dart';
import 'package:dio/dio.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:get/get.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AudioStateController extends GetxController {
  /// Kalau mau pakai AudioPlayer (misalnya dari just_audio) bareng GetX, biasanya kita bikin dia reactive supaya gampang di-observe.
  /// Sekarang soal late → perlu hati-hati:
  /// late dipakai kalau mau deklarasi variabel tanpa langsung inisialisasi, tapi janji bakal diisi sebelum dipakai.
  /// obs atau Rx di GetX butuh nilai awal (meskipun null). Jadi kalau mau reaktif, biasanya nggak perlu late, cukup kasih default.
  final AudioRepository audioRepository = AudioRepository();
  final activePlayer = Rx<AudioPlayer?>(null);
  final playlist = RxList<Music>([]);
  static int _nextMediaId = 1;
  int _currentFetchSession = 0;
  // qeueu untuk testing screen
  List<MediaItem> queue = [];

  /// Handler AudioService untuk notifikasi. Di-init di [onInit].
  CybeatAudioHandler? audioHandler;

  /// Completer sebagai sinyal bahwa [audioHandler] sudah siap dipakai.
  /// Gunakan [waitForHandler()] di mana saja yang memerlukan audioHandler.
  final Completer<void> _handlerReady = Completer<void>();

  /// Tunggu hingga [audioHandler] selesai diinisialisasi oleh AudioService.init().
  /// Aman dipanggil berkali-kali — langsung resolve jika sudah selesai.
  Future<void> waitForHandler() => _handlerReady.future;

  var sampleRate = '--'.obs;
  var bitsPerRawSample = '--'.obs;
  var bitRate = '--'.obs;
  var codecName = ''.obs;
  var musicQuality = ''.obs;

  var bgColor = '#000000'.obs;
  var textColor = '#ffffff'.obs;

  var initAlbumLoading = false.obs;
  var isAlbumEmpty = false.obs;
  var hasMoreSongs = false.obs;
  var isLoadingMoreSongs = false.obs;
  var totalSongsCount = 0.obs;

  static const int v2PageSize = 50;
  String? _nextCursor;
  Album? _currentLoadedAlbum;
  List<String> _uidDownloadedSongs = [];
  CancelToken? _v2FetchCancelToken;

  List<String> get uidDownloadedSongs => _uidDownloadedSongs;
  Album? get currentLoadedAlbum => _currentLoadedAlbum;

  bool supportsV2Type(String type) {
    final normalized = type.toLowerCase();
    return normalized == 'category' ||
        normalized == 'playlist' ||
        normalized == 'album';
  }

  Music mapSongItemToMusic(
    dynamic item, {
    required String type,
    required List<String> downloadedIds,
    required int indexNumber,
  }) {
    final String uploader = item['uploader'] == null
        ? "Cybeat"
        : item['uploader'].toString().trim() == ''
            ? "Cybeat"
            : item['uploader'].toString();
    final coverUrl = (item['cover'] ?? '').toString();
    final String musicUrl = regexGdriveHostUrl(
      url: type == 'offline' ? (item['filePath'] ?? '').toString() : "",
      musicId: item['id_music'].toString(),
      isAudioCached: item['cache_music_id'] != null,
      isOffline: type == 'offline',
      isAudio: true,
    );
    return Music(
      musicId: int.tryParse(item['id_music'].toString()) ?? 0,
      album: capitalizeEachWord(item['album'] ?? "Unknown Album"),
      artist: capitalizeEachWord(item['artist'] ?? "Unknown Artist"),
      cover: coverUrl,
      linkDrive: musicUrl,
      title: capitalizeEachWord(item['title'] ?? "Unknown Title"),
      extras: MusicExtras(
        index: '$indexNumber',
        musicId: item['id_music'].toString(),
        discNumber: int.tryParse(item['disc_number']?.toString() ?? '') ?? 1,
        musicUrl: musicUrl,
        isFavorite: item['favorite'] == 'true',
        musicPlaylistId: (item['id_playlist_music'] ?? '').toString(),
        originalSource: type != 'offline' ? coverUrl : item['filePath'],
        isCached: item['cache_music_id'] != null ||
            coverUrl.toString().contains('cdncloudflare/'),
        isLossless: item['music_quality'] == 'lossless',
        metadata: MusicMetadata(
          musicMetadataId: item['metadata_id_music'].toString(),
          codecName: item['codec_name'] ?? '--',
          sampleRate: item['sample_rate'] ?? '--',
          bitRate: item['bit_rate'] ?? '--',
          bitsPerSampleRaw: item['bits_per_raw_sample'] ?? '--',
        ),
        dominantColor: MusicDominantColor(
          backgroundColor: item['bg_color'] ?? '',
          textColor: item['text_color'] ?? '',
        ),
        uploader: uploader,
        isDownloaded: type != 'offline' &&
            downloadedIds.contains(item['id_music'].toString()),
        isSuspicious: item['is_suspicious'] == 'true',
        isOffline: type == 'offline',
      ),
    );
  }

  MediaItem musicToMediaItem(Music music) {
    return MediaItem(
      id: music.musicId.toString(),
      title: music.title,
      album: music.album,
      artUri: Uri.parse(music.cover),
      artist: music.artist,
      extras: music.extras?.toMap() ?? {},
    );
  }

  Future<bool> loadMoreSongs() async {
    final album = _currentLoadedAlbum;
    if (album == null) return false;
    final String type = album.type.toLowerCase();
    if (!supportsV2Type(type) ||
        initAlbumLoading.value ||
        isLoadingMoreSongs.value ||
        !hasMoreSongs.value ||
        _nextCursor == null ||
        _nextCursor!.isEmpty) {
      return false;
    }

    final int session = _currentFetchSession;
    isLoadingMoreSongs.value = true;
    try {
      final responseBody = await audioRepository.getSongsV2(
        albumType: type,
        albumId: album.uid,
        limit: v2PageSize,
        cursor: _nextCursor,
        includeTotal: false,
        cancelToken: _v2FetchCancelToken,
      );
      if (session != _currentFetchSession) return false;

      final List<dynamic> data =
          (responseBody['data'] as List<dynamic>?) ?? <dynamic>[];
      final Map<String, dynamic> meta =
          (responseBody['meta'] as Map<String, dynamic>?) ?? {};

      if (data.isNotEmpty) {
        final newSongs = data
            .map((item) => mapSongItemToMusic(
                  item,
                  type: type,
                  downloadedIds: _uidDownloadedSongs,
                  indexNumber: _nextMediaId++,
                ))
            .toList();
        playlist.addAll(newSongs);
        queue.addAll(newSongs.map(musicToMediaItem));
        musicPlayerController.cacheSongs(newSongs);
      }

      _nextCursor = meta['next_cursor']?.toString();
      hasMoreSongs.value = meta['has_more'] == true &&
          _nextCursor != null &&
          _nextCursor!.isNotEmpty;
      return data.isNotEmpty;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return false;
      logWarning('loadMoreSongs failed: ${e.message}');
      return false;
    } catch (e) {
      logWarning('loadMoreSongs error: $e');
      return false;
    } finally {
      if (session == _currentFetchSession) {
        isLoadingMoreSongs.value = false;
      }
    }
  }

  RxList<Music> get getPlaylist => playlist;

  // Jadikan 'uid' sebagai variabel di luar listener agar nilainya tidak di-reset.
  // Sebaiknya ini menjadi variabel instance di dalam class Anda.
  String? lastProcessedMusicId;

  final musicPlayerController = Get.find<MusicPlayerController>();

  @override
  void onInit() {
    _initAudioService();
    super.onInit();
  }

  /// Menginisialisasi AudioPlayer dan mendaftarkan [CybeatAudioHandler] ke AudioService.
  /// Harus async karena [AudioService.init] adalah operasi async.
  /// Dipanggil dari [onInit] secara fire & forget agar tidak memblokir controller init.
  /// Setelah selesai, [_handlerReady] di-complete agar [waitForHandler()] bisa resolve.
  Future<void> _initAudioService() async {
    final player = AudioPlayer();
    activePlayer.value = player;

    _listenToPlaybackEvents(player);

    try {
      // Daftarkan handler kustom ke AudioService.
      // Handler ini yang mengontrol tombol di notifikasi dan lock screen.
      // Lihat: lib/core/audio/cybeat_audio_handler.dart
      audioHandler = await AudioService.init(
        builder: () => CybeatAudioHandler(player),
        config: cybeatAudioServiceConfig,
      );

      // Sinyal bahwa handler sudah siap — semua caller yang await waitForHandler() bisa lanjut.
      _handlerReady.complete();
      logInfo('[AudioService] CybeatAudioHandler berhasil diinisialisasi.');

      // Edge case: jika player sudah playing sebelum handler selesai init
      // (user play sangat cepat saat cold-start), trigger play() lewat handler
      // agar AudioService memulai foreground service yang sebelumnya terlewat.
      if (player.playing) {
        audioHandler!.play();
      }
    } catch (e, st) {
      logError('[AudioService] Gagal inisialisasi: $e', error: e, stack: st);
      // Complete dengan error agar waitForHandler() tidak hang selamanya.
      if (!_handlerReady.isCompleted) {
        _handlerReady.completeError(e, st);
      }
    }
  }

  void _listenToPlaybackEvents(AudioPlayer player) {
    // PlaybackEventStream, dia berfungsi untuk listen-
    // player sedang dalam kondisi apa? Makanya listen ini bekerja berulang-ulang.
    player.sequenceStateStream.listen(
      (event) async {
        // Kita hanya peduli saat ada item yang sedang diproses dan player siap memainkannya.
        final currentMediaItem = musicPlayerController.getCurrentMediaItem;
        if (currentMediaItem != null) {
          final String currentMusicId = currentMediaItem.id;

          // [CYBEAT-FLOW-001-A] Guard: cek apakah musik ini sudah pernah diproses.
          // sequenceStateStream bisa emit berkali-kali (buffering, seeking, dll) untuk lagu
          // yang sama. Tanpa guard ini, API akan dipanggil berulang-ulang.
          // lastProcessedMusicId di-set SEBELUM proses dimulai untuk mencegah race condition.
          // Lihat: docs/CYBEAT-FLOW-001_recent_codec_dominant_color.md
          if (currentMusicId != lastProcessedMusicId &&
              !(currentMediaItem.extras?['is_offline'] ?? false)) {
            // Set ID terakhir DULUAN untuk mencegah pemanggilan berulang.
            lastProcessedMusicId = currentMusicId;

            // [CYBEAT-FLOW-001-B] Cek metadata codec dari data lokal (extras MediaItem).
            // Tidak hit API. Hasilnya dikirim ke backend sebagai flag 'codec_exist'.
            final isCodecExist = checkCodecAudio(
              mediaItem: currentMediaItem,
            );

            // [CYBEAT-FLOW-001-C] Cek dominant color dari data lokal (extras MediaItem).
            // Tidak hit API. Hasilnya dikirim ke backend sebagai flag 'dominant_color_exist'.
            final isDominantColorExist = checkDominantColor(
              mediaItem: currentMediaItem,
            );

            final bool isFromGdrive =
                (currentMediaItem.extras?['original_source'] ?? '')
                    .toString()
                    .contains("drive.google.com");

            // [CYBEAT-FLOW-001-D] Fire & forget — sengaja tanpa await.
            // Agar stream listener tidak terblokir menunggu HTTP request selesai.
            // Error ditangani di dalam setRecentsCodecDominantColor itu sendiri.
            setRecentsCodecDominantColor(
              musicId: int.tryParse(currentMusicId),
              isCodecExist: isCodecExist,
              isDominantColorExist: isDominantColorExist,
              musicUrl: currentMediaItem.extras?['url'] ?? '',
              imageUrl: currentMediaItem.artUri.toString(),
              isFromGdrive: isFromGdrive,
              albumId: int.tryParse(
                      musicPlayerController.currentActivePlaylist.value?.uid ??
                          "0") ??
                  0,
              albumType:
                  musicPlayerController.currentActivePlaylist.value?.type ?? "",
            );
          }
        }
      },
      onError: (Object e, StackTrace stackTrace) {
        logError('A stream error occurred: $e');
      },
    );
  }

  @override
  void onClose() {
    activePlayer.value?.dispose();
    super.onClose();
  }

  Future<void> clear() async {
    // PENTING: Jangan buat AudioPlayer baru di sini!
    // CybeatAudioHandler sudah terikat ke instance player yang dibuat di _initAudioService().
    // Membuat player baru akan memutus koneksi handler → notifikasi tidak ter-update.
    // Cukup stop player dan clear source-nya saja.
    await activePlayer.value?.stop();
    // Reset source ke kosong agar player benar-benar bersih.
    await activePlayer.value?.setAudioSources([]);
    // Reset ID saat player di-clear.
    lastProcessedMusicId = null;
  }

  Future<void> init(Album list) async {
    initAlbumLoading.value = true;
    isAlbumEmpty.value = false;
    hasMoreSongs.value = false;
    isLoadingMoreSongs.value = false;
    totalSongsCount.value = 0;
    _nextCursor = null;
    _currentLoadedAlbum = list;
    _v2FetchCancelToken?.cancel();
    _v2FetchCancelToken = CancelToken();

    String type = list.type.toLowerCase();
    _nextMediaId = 1;
    _currentFetchSession++;
    final int currentSession = _currentFetchSession;

    FirebaseCrashlytics.instance
        .log("Fetch music started for uid=${list.uid}&type=$type");
    try {
      late List<dynamic> listData;
      List<String> uidDownloadedSongs = [];
      if (type == 'offline') {
        final musicDownloadController = Get.find<MusicDownloadController>();
        await musicDownloadController.getDownloadedSongs();
        if (currentSession != _currentFetchSession) return;
        if (musicDownloadController.musicOfflineList.isEmpty) {
          isAlbumEmpty.value = true;
          playlist.value = <Music>[];
          return;
        }
        listData = musicDownloadController.musicOfflineList;
        totalSongsCount.value = listData.length;
      } else if (supportsV2Type(type)) {
        final responseBody = await audioRepository.getSongsV2(
          albumType: type,
          albumId: list.uid,
          limit: v2PageSize,
          includeTotal: true,
          cancelToken: _v2FetchCancelToken,
        );
        if (currentSession != _currentFetchSession) return;
        final prefs = await SharedPreferences.getInstance();
        if (currentSession != _currentFetchSession) return;
        uidDownloadedSongs = prefs.getStringList('uidDownloadedSongs') ?? [];
        _uidDownloadedSongs = uidDownloadedSongs;

        final List<dynamic> data =
            (responseBody['data'] as List<dynamic>?) ?? <dynamic>[];
        final Map<String, dynamic> meta =
            (responseBody['meta'] as Map<String, dynamic>?) ?? {};

        _nextCursor = meta['next_cursor']?.toString();
        hasMoreSongs.value = meta['has_more'] == true &&
            _nextCursor != null &&
            _nextCursor!.isNotEmpty;
        totalSongsCount.value =
            int.tryParse(meta['total']?.toString() ?? '') ?? data.length;

        if (data.isEmpty) {
          isAlbumEmpty.value = true;
          playlist.value = <Music>[];
          return;
        }
        listData = data;
      } else {
        final responseBody = await audioRepository.getSongs(
          albumType: type,
          albumId: list.uid,
        );
        if (currentSession != _currentFetchSession) return;
        if (responseBody.isNotEmpty) {
          final prefs = await SharedPreferences.getInstance();
          if (currentSession != _currentFetchSession) return;
          uidDownloadedSongs = prefs.getStringList('uidDownloadedSongs') ?? [];
          _uidDownloadedSongs = uidDownloadedSongs;
          List<dynamic> data = (responseBody['data'] as List<dynamic>?) ?? [];
          if (data.isEmpty) {
            isAlbumEmpty.value = true;
            playlist.value = <Music>[];
            return;
          }
          listData = data;
          totalSongsCount.value = data.length;
        } else {
          listData = [];
        }
      }
      if (listData.isEmpty) {
        isAlbumEmpty.value = true;
        playlist.value = <Music>[];
        return;
      }
      final mapped = listData
          .map((item) => mapSongItemToMusic(
                item,
                type: type,
                downloadedIds: uidDownloadedSongs,
                indexNumber: _nextMediaId++,
              ))
          .toList();
      playlist.value = mapped;
      musicPlayerController.cacheSongs(mapped);
      queue = mapped.map(musicToMediaItem).toList();
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (currentSession != _currentFetchSession) return;
      logError('Error loading audio source (Dio): ${e.message}');
      isAlbumEmpty.value = true;
      playlist.value = <Music>[];
    } catch (e, st) {
      if (currentSession != _currentFetchSession) return;
      logError('Error loading audio source: $e, st:$st');
      FirebaseCrashlytics.instance.recordError(e, st, reason: e, fatal: false);
      isAlbumEmpty.value = true;
      playlist.value = <Music>[];
    } finally {
      if (currentSession == _currentFetchSession) {
        initAlbumLoading.value = false;
      }
    }
  }

  Future<void> deleteMusicFromPlaylist({
    required String idPlaylistMusic,
    String? musicId,
    String? playlistId,
  }) async {
    final musicPlayerController = Get.find<MusicPlayerController>();
    final targetAlbum = musicPlayerController.currentViewedAlbum.value ??
        musicPlayerController.currentActivePlaylist.value;
    final resolvedPlaylistId = int.tryParse(playlistId ?? targetAlbum?.uid ?? '');
    final resolvedSongId = int.tryParse(musicId ?? '');

    if (resolvedPlaylistId == null ||
        resolvedPlaylistId <= 0 ||
        resolvedSongId == null ||
        resolvedSongId <= 0) {
      logError(
          'Error deleteMusicFromPlaylist: Invalid playlistId=$playlistId or musicId=$musicId');
      showRemoveAlbumToast('Failed to remove music from playlist');
      return;
    }

    final url = resolvePlaylistEndpoint('tracks.php');
    try {
      final response = await DioClient().dio.delete(
        url,
        data: {
          'playlist_id': resolvedPlaylistId,
          'song_id': resolvedSongId,
        },
      );

      final responseBody = response.data;
      if (responseBody is Map && responseBody['status'] == 'success') {
        final reason =
            'Music has been deleted from the playlist: $responseBody';
        logSuccess(reason);
        FirebaseCrashlytics.instance.log(reason);

        if (targetAlbum != null) {
          clear();
          musicPlayerController.killMusic();
          init(targetAlbum);
          musicPlayerController.setActivePlaylist(targetAlbum);
        }
        showRemoveAlbumToast('Music has been deleted from the playlist');
        Get.back();
      } else {
        final e = 'Error in deleteMusicFromPlaylist: $responseBody';
        logError(e);
        showRemoveAlbumToast('Failed to remove music from playlist');
      }
    } on DioException catch (err, st) {
      final msg = err.response?.data is Map
          ? err.response?.data['message']?.toString()
          : null;
      final e =
          'Error delete music from playlist: ${err.response?.data ?? err.message}';
      logError(e);
      FirebaseCrashlytics.instance
          .recordError(err, st, reason: e, fatal: false);
      showRemoveAlbumToast(msg ?? 'Failed to remove music from playlist');
    } catch (err, st) {
      final e = 'Error delete music from playlist: $err';
      logError(e);
      FirebaseCrashlytics.instance
          .recordError(err, st, reason: e, fatal: false);
      showRemoveAlbumToast('Failed to remove music from playlist');
    } finally {
      final musicDownloadController = Get.find<MusicDownloadController>();
      musicDownloadController.rebuildDelete.value =
          !musicDownloadController.rebuildDelete.value;
    }
  }

  // [CYBEAT-FLOW-001-D] Fungsi ini dipanggil fire & forget (tanpa await) dari stream listener.
  // Memanggil repository untuk kirim data ke backend, lalu update state UI dari response.
  // Lihat: docs/CYBEAT-FLOW-001_recent_codec_dominant_color.md
  void setRecentsCodecDominantColor({
    required int? musicId,
    required String musicUrl,
    required String imageUrl,
    required bool isCodecExist,
    required bool isDominantColorExist,
    required bool isFromGdrive,
    required int albumId,
    required String albumType,
  }) async {
    try {
      final body = await audioRepository.setRecentCodecDominantColor(
          musicId: musicId,
          albumId: albumId,
          albumType: albumType,
          musicUrl: musicUrl,
          imageUrl: imageUrl,
          isCodecExist: isCodecExist,
          isDominantColorExist: isDominantColorExist,
          isFromGdrive: isFromGdrive);

      // [CYBEAT-FLOW-001-F] Update reactive state dari response backend.
      // body['codec'] null berarti server tidak perlu proses (isCodecExist sudah true).
      // body['dominant_color'] null berarti server tidak perlu proses dominant color.
      // PENTING: cek masing-masing secara terpisah karena salah satu bisa null
      // sementara yang lain tidak — OR condition sebelumnya akan tetap masuk blok
      // dan cast yang null akan crash: 'Null is not a subtype of Map<String, dynamic>'.
      if (body['status'] == "success") {
        logSuccess('Success: $body');

        // Cek codec secara individual sebelum cast.
        final Map<String, dynamic>? codec =
            body['codec'] as Map<String, dynamic>?;
        if (codec != null && codec.isNotEmpty) {
          bitsPerRawSample.value = codec["bits_per_raw_sample"];
          sampleRate.value = codec["sample_rate"];
          bitRate.value = codec["bit_rate"];
        }

        // Cek dominant_color secara individual sebelum cast.
        final Map<String, dynamic>? dominantColor =
            body['dominant_color'] as Map<String, dynamic>?;
        if (dominantColor != null && dominantColor.isNotEmpty) {
          bgColor.value = dominantColor["bg_color"];
          textColor.value = dominantColor["text_color"];
        }

        if (codec == null && dominantColor == null) {
          logInfo(
              'Codec & dominant_color sudah diset sebelumnya. Response: $body');
        }
      }
    } catch (e, st) {
      logError('Error setRecentsCodecDominantColor: $e, st: $st');
    }
  }

  bool checkCodecAudio({
    required MediaItem mediaItem,
  }) {
    try {
      final Map<String, dynamic>? metadata =
          mediaItem.extras?['metadata'] as Map<String, dynamic>?;
      if (metadata != null) {
        final bool isMetadataExist = (metadata['codec_name'] != null ||
                metadata['bits_per_raw_sample'] != null &&
                    metadata['bits_per_raw_sample'] != '--') &&
            (metadata['sample_rate'] != null &&
                metadata['sample_rate'] != '--') &&
            (metadata['codec_name'] != null &&
                metadata['codec_name'] != '--') &&
            (metadata['bit_rate'] != null && metadata['bit_rate'] != '--');

        if (isMetadataExist) {
          bitsPerRawSample.value = metadata['bits_per_raw_sample'].toString();
          sampleRate.value = metadata['sample_rate'].toString();
          bitRate.value = metadata['bit_rate'].toString();
          codecName.value = metadata['codec_name'].toString();
          musicQuality.value =
              mediaItem.extras?['is_lossless'] == true ? 'lossless' : 'lossy';
          return true;
        }
      }
      bitsPerRawSample.value = '--';
      sampleRate.value = '--';
      bitRate.value = '--';
      codecName.value = '--';
      musicQuality.value = '';
      return false;
    } catch (e) {
      logError('Error onReadCodec: $e');
      bitsPerRawSample.value = '--';
      sampleRate.value = '--';
      bitRate.value = '--';
      codecName.value = '--';
      musicQuality.value = '';
      return false;
    }
  }

  bool checkDominantColor({
    required MediaItem mediaItem,
  }) {
    try {
      final Map<String, dynamic>? dominantColor =
          mediaItem.extras?['dominant_color'] as Map<String, dynamic>?;
      if (dominantColor != null) {
        final String bg = dominantColor['bg_color']?.toString() ?? '';
        final String text = dominantColor['text_color']?.toString() ?? '';
        if (bg.isNotEmpty && text.isNotEmpty) {
          bgColor.value = bg;
          textColor.value = text;
          return true;
        }
      }
      bgColor.value = '#000000';
      textColor.value = '#ffffff';
      return false;
    } catch (e, st) {
      logError('Error checkDominantColor: $e, st: $st');
      bgColor.value = '#000000';
      textColor.value = '#ffffff';
      return false;
    }
  }
}
