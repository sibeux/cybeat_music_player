import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/toast.dart';
import 'package:cybeat_music_player/core/controllers/audio_state_controller.dart';
import 'package:cybeat_music_player/core/models/album.dart';
import 'package:cybeat_music_player/core/models/music.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:cybeat_music_player/core/services/album_service.dart';
import 'package:cybeat_music_player/core/services/auth_service.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:just_audio/just_audio.dart';

class MusicPlayerController extends GetxController {
  var currentActivePlaylist = Rx<Album?>(null);
  var currentViewedAlbum = Rx<Album?>(null);
  var currentPlayingPlaylist = RxList<Music>([]);
  final _currentMediaItem = Rx<MediaItem?>(null);

  final dio = DioClient().dio;

  var isMusicActiveNow = false.obs;
  var isMusicPlayingNow = false.obs;
  var isNeedRebuildLastPlaylist = false.obs;
  var isAzlistviewScreenActive = false.obs;
  var isWaitingGetMusicStreamUrl = false.obs;
  var isShuffleEnabled = false.obs;

  var repeatMode = 'off'.obs; // off, all, one

  var numberOfError = 0;
  int currentIndexShuffle = 0;
  int _playRequestId = 0;

  // --- CANCEL TOKENS ---
  CancelToken? _streamCancelToken;
  CancelToken? _prefetchCancelToken;
  CancelToken? _queueIdsCancelToken;
  CancelToken? _metadataPrefetchCancelToken;

  // --- PRE-FETCH STATE ---
  String? _prefetchedTrackId;
  String? _prefetchedStreamUrl;
  int? _prefetchedCandidateIndex;
  bool _isPrefetching = false;
  bool _hasTriggeredPrefetchForCurrentTrack = false;

  // --- V2 FULL-CATALOG ID QUEUE STATE ---
  final List<int> _queueIds = [];
  final List<int> _shuffledQueueIds = [];
  final Map<int, Music> _songCache = {};
  String? _queueContextKey;
  Future<void>? _queueIdsFetchFuture;
  static const int _metadataPrefetchBatch = 25;
  static const int _metadataPrefetchThreshold = 5;

  bool get _isIdQueueActive => _queueIds.isNotEmpty;
  List<int> get _activeQueueIds =>
      isShuffleEnabled.value ? _shuffledQueueIds : _queueIds;

  void cacheSongs(List<Music> items) {
    for (final item in items) {
      if (item.musicId > 0) {
        _songCache[item.musicId] = item;
      }
    }
  }

  List<int> _shuffleIds(List<int> source) {
    final copy = List<int>.from(source);
    final random = Random();
    for (int i = copy.length - 1; i > 0; i--) {
      final j = random.nextInt(i + 1);
      final tmp = copy[i];
      copy[i] = copy[j];
      copy[j] = tmp;
    }
    return copy;
  }

  void _rebuildShuffledQueueIds(int? anchorId) {
    if (_queueIds.isEmpty) {
      _shuffledQueueIds.clear();
      return;
    }
    if (anchorId != null && _queueIds.contains(anchorId)) {
      final others = _queueIds.where((id) => id != anchorId).toList();
      _shuffledQueueIds
        ..clear()
        ..add(anchorId)
        ..addAll(_shuffleIds(others));
    } else {
      _shuffledQueueIds
        ..clear()
        ..addAll(_shuffleIds(_queueIds));
    }
  }

  void _clearIdQueue() {
    _queueIdsCancelToken?.cancel();
    _queueIdsCancelToken = null;
    _queueIdsFetchFuture = null;
    _metadataPrefetchCancelToken?.cancel();
    _metadataPrefetchCancelToken = null;
    _queueIds.clear();
    _shuffledQueueIds.clear();
    _queueContextKey = null;
  }

  List<int> _collectUpcomingIds(int currentId, int count) {
    final list = _activeQueueIds;
    if (list.isEmpty) return [];
    final startIdx = list.indexOf(currentId);
    if (startIdx == -1) return [];

    final upcoming = <int>[];
    final maxSteps = min(count, list.length - 1);
    int i = startIdx;
    for (int step = 0; step < maxSteps; step++) {
      i++;
      if (i >= list.length) {
        if (repeatMode.value == 'all' || repeatMode.value == 'one') {
          i = 0;
        } else {
          break;
        }
      }
      if (i == startIdx) break;
      upcoming.add(list[i]);
    }
    return upcoming;
  }

  Future<void> _prefetchUpcomingMetadata(int currentId) async {
    if (!_isIdQueueActive) return;
    final windowIds = _collectUpcomingIds(currentId, _metadataPrefetchBatch);
    if (windowIds.isEmpty) return;

    final nearWindow = windowIds.take(_metadataPrefetchThreshold).toList();
    final missingNear = nearWindow.any((id) => !_songCache.containsKey(id));
    final missingIds = windowIds.where((id) => !_songCache.containsKey(id)).toList();
    if (missingIds.isEmpty) return;
    if (!missingNear && missingIds.length < _metadataPrefetchBatch) return;

    _metadataPrefetchCancelToken?.cancel();
    final cancelToken = CancelToken();
    _metadataPrefetchCancelToken = cancelToken;

    try {
      final audioState = Get.find<AudioStateController>();
      final albumType = currentActivePlaylist.value?.type.toLowerCase() ?? '';
      final rows = await audioState.audioRepository.getSongsByIdsV2(
        ids: missingIds.take(_metadataPrefetchBatch).toList(),
        cancelToken: cancelToken,
      );
      if (_metadataPrefetchCancelToken != cancelToken) return;
      final hydrated = rows
          .map((row) => audioState.mapSongItemToMusic(
                row,
                type: albumType,
                downloadedIds: audioState.uidDownloadedSongs,
                indexNumber: 1,
              ))
          .toList();
      cacheSongs(hydrated);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      logWarning('Metadata prefetch failed: ${e.message}');
    } catch (e) {
      logWarning('Metadata prefetch error: $e');
    }
  }

  Future<void> _fetchQueueIdsForAlbum(Album album) async {
    final audioState = Get.find<AudioStateController>();
    final type = album.type.toLowerCase();
    if (!audioState.supportsV2Type(type)) return;

    final contextKey = '$type:${album.uid}';
    _queueIdsCancelToken?.cancel();
    final cancelToken = CancelToken();
    _queueIdsCancelToken = cancelToken;
    _queueContextKey = contextKey;

    try {
      final ids = await audioState.audioRepository.getSongIdsV2(
        albumType: type,
        albumId: album.uid,
        cancelToken: cancelToken,
      );
      if (_queueIdsCancelToken != cancelToken || _queueContextKey != contextKey) {
        return;
      }
      if (ids.isEmpty) return;

      _queueIds
        ..clear()
        ..addAll(ids);
      final currentId = int.tryParse(getCurrentMediaItem?.id ?? '');
      if (isShuffleEnabled.value) {
        _rebuildShuffledQueueIds(currentId);
      }
      if (currentId != null) {
        unawaited(_prefetchUpcomingMetadata(currentId));
      }
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      logWarning('getSongIdsV2 failed for $contextKey: ${e.message}');
    } finally {
      if (_queueIdsCancelToken == cancelToken) {
        _queueIdsFetchFuture = null;
      }
    }
  }

  Future<void> ensureQueueIdsLoaded(Album album) async {
    final audioState = Get.find<AudioStateController>();
    final type = album.type.toLowerCase();
    if (!audioState.supportsV2Type(type)) return;

    final key = '$type:${album.uid}';
    if (_queueContextKey != key) {
      _clearIdQueue();
      _queueIdsFetchFuture = _fetchQueueIdsForAlbum(album);
    } else if (!_isIdQueueActive && _queueIdsFetchFuture == null) {
      _queueIdsFetchFuture = _fetchQueueIdsForAlbum(album);
    }

    final pending = _queueIdsFetchFuture;
    if (pending != null) {
      await pending;
    }
  }

  Future<void> _resolveAndPlayById(
    int targetId, {
    required bool isFromButton,
    int skipAttempt = 0,
  }) async {
    final audioState = Get.find<AudioStateController>();
    final cached = _songCache[targetId];
    if (cached != null) {
      final mediaItem = audioState.musicToMediaItem(cached);
      await playMusicNow(
        audioStateController: audioState,
        mediaItem: mediaItem,
        isFromButton: isFromButton,
      );
      unawaited(_prefetchUpcomingMetadata(targetId));
      return;
    }

    final upcoming = _collectUpcomingIds(targetId, _metadataPrefetchBatch - 1)
        .where((id) => !_songCache.containsKey(id))
        .toList();
    final idsToFetch = [targetId, ...upcoming].take(_metadataPrefetchBatch).toList();
    isWaitingGetMusicStreamUrl.value = true;
    try {
      final albumType = currentActivePlaylist.value?.type.toLowerCase() ?? '';
      final rows = await audioState.audioRepository.getSongsByIdsV2(ids: idsToFetch);
      final hydrated = rows
          .map((row) => audioState.mapSongItemToMusic(
                row,
                type: albumType,
                downloadedIds: audioState.uidDownloadedSongs,
                indexNumber: 1,
              ))
          .toList();
      cacheSongs(hydrated);
      final resolved = _songCache[targetId];
      if (resolved != null) {
        final mediaItem = audioState.musicToMediaItem(resolved);
        await playMusicNow(
          audioStateController: audioState,
          mediaItem: mediaItem,
          isFromButton: isFromButton,
        );
      } else {
        isWaitingGetMusicStreamUrl.value = false;
        logWarning(
            'Song metadata missing for ID $targetId (attempt ${skipAttempt + 1}). Skipping to next song.');
        final list = _activeQueueIds;
        const maxSkipAttempts = 5;
        if (list.isNotEmpty && skipAttempt < maxSkipAttempts - 1) {
          final currentIdx = list.indexOf(targetId);
          if (currentIdx != -1) {
            int nextIdx = currentIdx + 1;
            if (nextIdx >= list.length) {
              if (repeatMode.value == 'all' || repeatMode.value == 'one') {
                nextIdx = 0;
              } else {
                showToast('Lagu tidak tersedia, sudah di akhir antrean.');
                return;
              }
            }
            if (nextIdx != currentIdx) {
              await _resolveAndPlayById(
                list[nextIdx],
                isFromButton: isFromButton,
                skipAttempt: skipAttempt + 1,
              );
              return;
            }
          }
        }
        showToast('Gagal memuat metadata lagu. Silakan coba lagu lain.');
      }
    } catch (e, st) {
      isWaitingGetMusicStreamUrl.value = false;
      logError('Failed to resolve song metadata for ID $targetId: $e',
          error: e, stack: st);
      showToast('Gagal memuat lagu. Periksa koneksi internet Anda.');
    }
  }

  var currentMusicDuration = Duration.zero.obs;
  var currentMusicPosition = Duration.zero.obs;
  var currentMusicBuffer = Duration.zero.obs;
  var currentMusicPlayerState = ProcessingState.idle.obs;

  StreamSubscription<Duration?>? durationStreamSubscription;
  StreamSubscription<Duration?>? positionStreamSubscription;
  StreamSubscription<Duration?>? bufferedStreamSubscription;
  StreamSubscription<SequenceState?>? sequenceStateStreamSubscription;
  StreamSubscription<PlayerState?>? playerStateStreamSubscription;
  StreamSubscription<PlayerException?>? playerErrorStreamSubscription;
  Worker? _authUserWorker;
  int? _lastAuthUserId;

  MediaItem? get getCurrentMediaItem => _currentMediaItem.value;
  Rx<MediaItem?> get rxCurrentMediaItem => _currentMediaItem;
  bool get isLastIndexMusic {
    final list = currentPlayingPlaylist.isNotEmpty
        ? currentPlayingPlaylist
        : Get.find<AudioStateController>().playlist;
    if (getCurrentMediaItem == null ||
        getCurrentMediaItem!.extras?['index'] == null) {
      return false;
    }
    return list.length ==
        int.parse(getCurrentMediaItem!.extras!['index']) - 1 + 1;
  }

  // Dipakai di floating widget.
  double get sliderValue {
    return (currentMusicPosition.value.inMilliseconds > 0 &&
            currentMusicPosition.value.inMilliseconds <
                currentMusicDuration.value.inMilliseconds)
        ? currentMusicPosition.value.inMilliseconds /
            currentMusicDuration.value.inMilliseconds
        : 0.0;
  }

  @override
  void onReady() {
    super.onReady();
    final audioStateController = Get.find<AudioStateController>();
    // 'ever' akan mendengarkan perubahan pada audioStateController.player
    // dan menjalankan _listenToPlayerStreams setiap kali nilainya berubah.
    ever(audioStateController.activePlayer, _listenToPlayerStreams);

    // FIX: Race condition guard.
    // _initAudioService() di AudioStateController bersifat async fire & forget.
    // Jika ia selesai SEBELUM onReady() dipanggil, activePlayer sudah punya value
    // tapi ever() belum terdaftar → ever tidak pernah menangkap perubahan awal itu.
    // Solusi: panggil _listenToPlayerStreams secara manual jika player sudah ada.
    if (audioStateController.activePlayer.value != null) {
      _listenToPlayerStreams(audioStateController.activePlayer.value);
    }

    if (Get.isRegistered<AuthService>()) {
      final authService = Get.find<AuthService>();
      _lastAuthUserId = authService.userId.value;
      _authUserWorker = ever<int>(authService.userId, (newUserId) {
        if (newUserId != _lastAuthUserId) {
          _lastAuthUserId = newUserId;
          clearPlayer();
        }
      });
    }
  }

  void _listenToPlayerStreams(AudioPlayer? player) {
    // 1. Selalu batalkan subscription lama untuk mencegah kebocoran memori
    _cancelSubscriptions();

    // 2. Jika player baru tidak null, buat subscription baru
    if (player != null) {
      if (repeatMode.value == 'one') {
        player.setLoopMode(LoopMode.one);
      } else {
        player.setLoopMode(LoopMode.off);
      }

      durationStreamSubscription = player.durationStream.listen((duration) {
        updateCurrentMusicDuration(duration);
      });

      positionStreamSubscription = player.positionStream.listen((position) {
        updateCurrentMusicPosition(position);
        _checkAndTriggerDynamicPrefetch();
      });

      bufferedStreamSubscription =
          player.bufferedPositionStream.listen((buffer) {
        updateCurrentMusicBuffer(buffer);
      });

      playerStateStreamSubscription = player.playerStateStream.listen((state) {
        updateCurrentMusicPlayerState(state, player);
      });

      sequenceStateStreamSubscription =
          player.sequenceStateStream.listen((sequenceState) {
        // PERBAIKAN: Listener ini awalnya mengupdate _currentMediaItem dari source lama
        // saat player.stop() dipanggil, yang membuat metadata UI kembali ke lagu lama
        // selama menunggu API. Karena Cybeat mengatur antrean lagu secara manual
        // (1 lagu per setAudioSources) dan memanggil updateCurrentMediaItem secara manual
        // di playMusicNow, kita tidak perlu mengupdate UI dari sequenceStateStream.
      });

      playerErrorStreamSubscription = player.errorStream.listen((error) {
        logError(
          'Player Error code: ${error.code}. Error message: ${error.message}. AudioSource index: ${error.index}',
          error: error,
        );
      });
    }
  }

  void _cancelSubscriptions() {
    durationStreamSubscription?.cancel();
    positionStreamSubscription?.cancel();
    bufferedStreamSubscription?.cancel();
    sequenceStateStreamSubscription?.cancel();
    playerStateStreamSubscription?.cancel();
    playerErrorStreamSubscription?.cancel();
  }

  @override
  void onClose() {
    _authUserWorker?.dispose();
    _streamCancelToken?.cancel();
    _prefetchCancelToken?.cancel();
    _queueIdsCancelToken?.cancel();
    _metadataPrefetchCancelToken?.cancel();
    // Panggil fungsi cancel di onClose untuk pembersihan akhir
    _cancelSubscriptions();
    super.onClose();
  }

  // ** INI UDAH GAK BERLAKU, KARENA CONTROLLER INI ABADI.
  /*
  untuk kasus stream durasi dan posisi, tidak perlu pakai onclose,
  karena akan selalu ada perubahan durasi dan posisi,
  sehingga tidak perlu di-dispose.

  Akibatnya jika ada subscription dan di-close,
  maka progress bar tidak akan berjalan, karena stream sudah di-close.
  */
  // ** ----------------------------------------------------

  void updateCurrentMusicDuration(Duration? duration) {
    currentMusicDuration.value = duration ?? Duration.zero;
  }

  void updateCurrentMusicPosition(Duration? position) {
    currentMusicPosition.value = position ?? Duration.zero;
  }

  void updateCurrentMusicBuffer(Duration? buffer) {
    currentMusicBuffer.value = buffer ?? Duration.zero;
  }

  Future<void> updateCurrentMusicPlayerState(
      PlayerState? state, AudioPlayer player) async {
    final processingState = state?.processingState;
    final wasNotCompleted =
        currentMusicPlayerState.value != ProcessingState.completed;

    currentMusicPlayerState.value = processingState ?? ProcessingState.idle;
    isMusicPlayingNow.value = state!.playing;
    
    // Saat music telah selesai diputar, langsung beralih ke lagu berikutnya
    // agar Android tidak menganggap service idle dan membunuh proses background.
    if (processingState == ProcessingState.completed && wasNotCompleted) {
      seekNextButton(isFromButton: false);
    }
  }

  // ==========================================
  // DYNAMIC PRE-FETCH LOGIC
  // ==========================================
  void _resetPrefetchState() {
    _prefetchCancelToken?.cancel();
    _prefetchCancelToken = null;
    _prefetchedTrackId = null;
    _prefetchedStreamUrl = null;
    _prefetchedCandidateIndex = null;
    _isPrefetching = false;
    _hasTriggeredPrefetchForCurrentTrack = false;
  }

  Music? _getNextTrackCandidate() {
    final playlist = currentPlayingPlaylist.isNotEmpty
        ? currentPlayingPlaylist
        : Get.find<AudioStateController>().playlist;
    if (playlist.isEmpty || getCurrentMediaItem == null) return null;

    final rawIndex = getCurrentMediaItem!.extras?['index'];
    if (rawIndex == null) return null;

    int currentIdx = int.tryParse(rawIndex.toString()) ?? 1;
    int nextIndex = currentIdx; // 1-based index di extras

    if (isShuffleEnabled.value) {
      if (playlist.length <= 1) {
        _prefetchedCandidateIndex = 0;
        return playlist[0];
      }
      final currentZeroIndex = currentIdx - 1;
      final random = Random();
      int randomCandidate =
          (currentZeroIndex + 1 + random.nextInt(playlist.length - 1)) %
              playlist.length;
      _prefetchedCandidateIndex = randomCandidate;
      return playlist[randomCandidate];
    }

    if (nextIndex >= playlist.length) {
      if (repeatMode.value == 'all') {
        nextIndex = 0;
      } else {
        return null;
      }
    }

    _prefetchedCandidateIndex = nextIndex;
    return playlist[nextIndex];
  }

  void _checkAndTriggerDynamicPrefetch() {
    if (_hasTriggeredPrefetchForCurrentTrack || _isPrefetching) return;
    if (repeatMode.value == 'one') return;

    final duration = currentMusicDuration.value;
    final position = currentMusicPosition.value;

    if (duration == Duration.zero) return;

    bool shouldTrigger = false;

    if (duration.inSeconds <= 10) {
      // Lagu sangat pendek (<= 10 detik): trigger segera setelah 500ms pemutaran
      if (position.inMilliseconds >= 500) {
        shouldTrigger = true;
      }
    } else if (duration.inSeconds <= 30) {
      // Lagu pendek (10-30 detik): trigger di detik ke-1
      if (position.inSeconds >= 1) {
        shouldTrigger = true;
      }
    } else {
      // Lagu normal / panjang (> 30 detik): trigger saat sisa durasi <= 30 detik
      final remaining = duration - position;
      if (remaining.inSeconds <= 30 && remaining.inSeconds > 0) {
        shouldTrigger = true;
      }
    }

    if (shouldTrigger) {
      _hasTriggeredPrefetchForCurrentTrack = true;
      _executePrefetchNextTrack();
    }
  }

  Future<void> _executePrefetchNextTrack() async {
    final nextTrack = _getNextTrackCandidate();
    if (nextTrack == null) return;
    if (nextTrack.extras?.isOffline == true) return;

    final trackId = nextTrack.musicId.toString();
    final url = nextTrack.extras?.musicUrl;
    if (url == null || url.isEmpty) return;

    _isPrefetching = true;
    _prefetchCancelToken?.cancel();
    _prefetchCancelToken = CancelToken();

    try {
      logInfo('⚡ [Pre-fetch] Memulai pre-fetch presigned URL untuk: ${nextTrack.title} ($trackId)');
      final response = await dio.get(
        url,
        queryParameters: {'music_id': trackId},
        cancelToken: _prefetchCancelToken,
      );

      final String? streamUrl = response.data?['stream_url'];
      if (streamUrl != null && streamUrl.isNotEmpty) {
        _prefetchedTrackId = trackId;
        _prefetchedStreamUrl = streamUrl;
        logSuccess('⚡ [Pre-fetch] Berhasil pre-fetch presigned URL untuk: $trackId');
      }
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        return;
      }
      logWarning('⚠️ [Pre-fetch] Gagal pre-fetch $trackId: $e');
    } finally {
      _isPrefetching = false;
    }
  }

  void updateCurrentMediaItem(MediaItem mediaItem) {
    _currentMediaItem.value = mediaItem;
  }

  void clearCurrentMediaItem() {
    _currentMediaItem.value = null;
  }

  void activateMusic() {
    isMusicActiveNow.value = true;
  }

  void killMusic() {
    isMusicActiveNow.value = false;
  }

  void clearPlayer() {
    _playRequestId++;
    _streamCancelToken?.cancel();
    _streamCancelToken = null;
    _resetPrefetchState();
    _clearIdQueue();
    _songCache.clear();

    currentPlayingPlaylist.clear();
    currentActivePlaylist.value = null;
    currentViewedAlbum.value = null;
    clearCurrentMediaItem();

    isMusicActiveNow.value = false;
    isMusicPlayingNow.value = false;
    isWaitingGetMusicStreamUrl.value = false;
    isShuffleEnabled.value = false;
    repeatMode.value = 'off';
    currentMusicDuration.value = Duration.zero;
    currentMusicPosition.value = Duration.zero;
    currentMusicBuffer.value = Duration.zero;
    currentMusicPlayerState.value = ProcessingState.idle;
    numberOfError = 0;

    if (Get.isRegistered<AudioStateController>()) {
      final audioState = Get.find<AudioStateController>();
      unawaited(audioState.clear());
      audioState.playlist.clear();
      audioState.queue.clear();
      audioState.hasMoreSongs.value = false;
      audioState.isLoadingMoreSongs.value = false;
      audioState.totalSongsCount.value = 0;
      audioState.isAlbumEmpty.value = false;
    }
  }

  void setActivePlaylist(Album playlist) {
    // Setiap album/playlist yang di-play akan disimpan di currentPlaylistPlay.
    // Isinya hanya 1, yaitu album/playlist yang sedang di-play.
    final type = playlist.type.toLowerCase();
    final newKey = '$type:${playlist.uid}';
    if (_queueContextKey != newKey) {
      _clearIdQueue();
      final audioState = Get.find<AudioStateController>();
      if (audioState.supportsV2Type(type)) {
        _queueIdsFetchFuture = _fetchQueueIdsForAlbum(playlist);
      }
    }
    currentActivePlaylist.value = playlist;
  }

  Future<void> playMusicNow({
    required AudioStateController audioStateController,
    required MediaItem mediaItem,
    bool isFromButton = true,
  }) async {
    if (isFromButton) {
      logInfo('User pressed PLAY: ${mediaItem.title}');
    }

    // Update UI state terlebih dahulu agar title/artist/cover langsung tampil.
    updateCurrentMediaItem(mediaItem);
    currentMusicPosition.value = Duration.zero;
    currentMusicBuffer.value = Duration.zero;
    currentMusicDuration.value = mediaItem.duration ?? Duration.zero;
    audioStateController.checkCodecAudio(mediaItem: mediaItem);
    audioStateController.checkDominantColor(mediaItem: mediaItem);
    audioStateController.audioHandler?.mediaItem.add(mediaItem);

    final player = audioStateController.activePlayer.value;
    if (player == null) return;

    // Batalkan request lagu sebelumnya dan ambil requestId sebelum await apapun,
    // agar guard requestId aktif selama seluruh async flow.
    _streamCancelToken?.cancel();
    _streamCancelToken = CancelToken();
    final int requestId = ++_playRequestId;

    // Hentikan pemutaran audio lama seketika agar suara tidak terus berlanjut
    // saat menunggu fetch stream_url / buffering audio baru.
    await player.stop();
    if (requestId != _playRequestId) return;

    activateMusic();

    if (currentActivePlaylist.value?.type != 'offline') {
      isNeedRebuildLastPlaylist.value = true;
    }

    if (isFromButton) {
      numberOfError = 0; // Hanya reset jika user berinteraksi manual (klik lagu / next manual)
    }

    final bool isOffline = mediaItem.extras?['is_offline'] == true;

    // Cek ketersediaan URL dari Pre-fetch Cache (khusus online)
    String? streamUrl;
    if (!isOffline &&
        _prefetchedTrackId == mediaItem.id &&
        _prefetchedStreamUrl != null) {
      streamUrl = _prefetchedStreamUrl;
      logSuccess('⚡ [Cache Hit] Memutar langsung dari presigned pre-fetch URL: ${mediaItem.id}');
    }

    // Reset pre-fetch state untuk lagu yang baru aktif
    _resetPrefetchState();

    try {
      AudioSource audioSource;

      if (isOffline) {
        final String localFilePath = (mediaItem.extras?['url'] ?? '').toString();
        if (localFilePath.isEmpty || !await File(localFilePath).exists()) {
          throw Exception('File audio offline tidak ditemukan: $localFilePath');
        }
        if (requestId != _playRequestId) return;

        logSuccess('Playing offline file ${mediaItem.id} -> $localFilePath');
        audioSource = AudioSource.file(
          localFilePath,
          tag: mediaItem,
        );
      } else {
        if (streamUrl == null) {
          isWaitingGetMusicStreamUrl.value = true;
          logInfo('⏳ [On-demand Fetch] Mengambil presigned URL untuk: ${mediaItem.id}');

          final response = await dio.get(
            mediaItem.extras!['url'],
            queryParameters: {
              'music_id': mediaItem.id,
            },
            cancelToken: _streamCancelToken,
          );

          // Kalau ada request yang lebih baru, abaikan hasil ini
          if (requestId != _playRequestId) return;

          streamUrl = response.data['stream_url'];
        }

        // Kalau ada request yang lebih baru, abaikan hasil ini
        if (requestId != _playRequestId) return;

        logSuccess(
            'Streaming ${mediaItem.id} -> ${Uri.parse(streamUrl!).path} (exp=${Uri.parse(streamUrl).queryParameters['expires']})');
        audioSource = AudioSource.uri(
          Uri.parse(streamUrl),
          tag: mediaItem,
        );
      }

      const int maxPlayerRetries = 3;
      int playerRetryCount = 0;
      bool isAudioLoaded = false;

      while (!isAudioLoaded && playerRetryCount < maxPlayerRetries) {
        if (requestId != _playRequestId) return;

        try {
          playerRetryCount++;
          await player.setAudioSources(
            [audioSource],
            initialIndex: 0,
          );
          isAudioLoaded = true;
        } catch (playerErr, playerSt) {
          final sourceLabel =
              isOffline ? (mediaItem.extras?['url']) : streamUrl;
          logWarning(
            'Gagal memuat audio source ($playerRetryCount/$maxPlayerRetries): $playerErr -> $sourceLabel',
          );

          if (playerRetryCount >= maxPlayerRetries) {
            logError(
              'Gagal setAudioSources setelah $maxPlayerRetries percobaan: $playerErr',
              error: playerErr,
              stack: playerSt,
            );
            rethrow;
          }

          // Backoff: 1s, 2s sebelum mencoba lagi
          await Future.delayed(Duration(milliseconds: 1000 * playerRetryCount));
        }
      }

      // Double check lagi setelah proses async
      if (requestId != _playRequestId) return;

      numberOfError = 0; // Reset counter saat pemutaran berhasil
      isWaitingGetMusicStreamUrl.value = false;

      // Gunakan audioHandler.play() agar AudioService memulai foreground service notification.
      // Jika handler belum siap (null pada cold-start sangat cepat), fallback ke player.play().
      final handler = audioStateController.audioHandler;
      if (handler != null) {
        await handler.play();
      } else {
        await player.play();
      }
    } catch (e, st) {
      if (requestId == _playRequestId) {
        isWaitingGetMusicStreamUrl.value = false;
      }

      // Kalau request sudah obsolete, tidak perlu dianggap error
      if (requestId != _playRequestId) return;

      if (e is DioException && e.type == DioExceptionType.cancel) {
        // Request dibatalkan (misal user ganti lagu lain sebelum selesai)
        return;
      }

      numberOfError++;
      logError("Gagal memutar lagu (${mediaItem.title}): $e", error: e, stack: st);

      const int maxConsecutiveErrors = 3;
      if (numberOfError < maxConsecutiveErrors) {
        logWarning(
            "Lagu gagal setelah 3x retry. Beralih ke lagu berikutnya (Lagu gagal berurutan: $numberOfError/$maxConsecutiveErrors)...");
        showToast("Lagu bermasalah, memutar lagu berikutnya...");
        await Future.delayed(const Duration(milliseconds: 1000));
        if (requestId == _playRequestId) {
          seekNextButton(isFromButton: false);
        }
      } else {
        logError(
            "Sudah $maxConsecutiveErrors lagu berturut-turut gagal. Koneksi internet/server terputus. Menghentikan player.");
        showToast("Gagal memutar $maxConsecutiveErrors lagu berturut-turut. Periksa koneksi internet Anda.");
        numberOfError = 0; // Reset agar pemutaran manual berikutnya bisa dicoba lagi
      }
    }
  }

  void setPlayingPlaylist(List<Music> list) {
    currentPlayingPlaylist.assignAll(list);
    cacheSongs(list);
  }

  void getDominantColorAlbum({required Album album}) {
    String albumCover = '';
    if (album.image['default_cover'] != null) {
      albumCover = album.image['default_cover'].toString();
    } else if (album.image['cover_1'] != null) {
      albumCover = album.image['cover_1'].toString();
    }
    final AlbumService albumService = Get.find<AlbumService>();
    if (albumCover.isNotEmpty && album.bgColor == 'ffffff') {
      albumService.getDominantColorAlbum(
          albumCover: albumCover, albumId: album.uid);
    } else {
      albumService.setDominantColorAlbum(color: album.bgColor);
    }
  }

  void openAlbum({required Album album}) {
    final audioStateController = Get.find<AudioStateController>();
    final bool isOfflineAlbum = album.type.toLowerCase() == 'offline';
    final bool isPlayingAlbum = !isOfflineAlbum &&
        currentActivePlaylist.value?.uid == album.uid &&
        currentActivePlaylist.value?.type == album.type &&
        currentPlayingPlaylist.isNotEmpty;
    final bool isAlreadyLoadedViewedAlbum = !isOfflineAlbum &&
        currentViewedAlbum.value?.uid == album.uid &&
        currentViewedAlbum.value?.type == album.type &&
        audioStateController.playlist.isNotEmpty;

    currentViewedAlbum.value = album;
    getDominantColorAlbum(album: album);

    if (isPlayingAlbum) {
      // Jika album yang dibuka sedang aktif diputar, gunakan list yang sudah ada di memory
      audioStateController.playlist.assignAll(currentPlayingPlaylist);
      audioStateController.queue = currentPlayingPlaylist
          .map(audioStateController.musicToMediaItem)
          .toList();
      audioStateController.isAlbumEmpty.value = currentPlayingPlaylist.isEmpty;
      audioStateController.initAlbumLoading.value = false;
    } else if (isAlreadyLoadedViewedAlbum) {
      // Jika album sama persis dengan yang terakhir dilihat dan datanya sudah ada di memory
      audioStateController.isAlbumEmpty.value =
          audioStateController.playlist.isEmpty;
      audioStateController.initAlbumLoading.value = false;
    } else {
      // Hanya fetch dari API jika membuka album baru yang belum ada di memory
      audioStateController.init(album);
    }

    Get.toNamed(
      '/album_music',
      id: 1,
    );
  }

  void seekNextButton(
      {bool isFromButton = true, bool isFromShuffleButton = false}) {
    // Jika full-catalog ID queue (v2) sudah siap, gunakan seluruh daftar ID (termasuk shuffle penuh)
    if (_isIdQueueActive) {
      final list = _activeQueueIds;
      if (isFromShuffleButton) {
        isShuffleEnabled.value = true;
        _rebuildShuffledQueueIds(null);
        unawaited(_resolveAndPlayById(_activeQueueIds.first,
            isFromButton: isFromButton));
        return;
      }
      final currentId = int.tryParse(getCurrentMediaItem?.id ?? '');
      if (currentId != null) {
        final idx = list.indexOf(currentId);
        if (idx != -1) {
          int nextIdx = idx + 1;
          if (nextIdx >= list.length) {
            if (repeatMode.value == 'all' || repeatMode.value == 'one') {
              nextIdx = 0;
            } else {
              return;
            }
          }
          unawaited(_resolveAndPlayById(list[nextIdx],
              isFromButton: isFromButton));
          return;
        }
      }
    }

    // Guard: jika bukan dari shuffle button, getCurrentMediaItem harus ada
    // karena dipakai untuk menentukan posisi lagu berikutnya.
    // isFromShuffleButton tidak butuh currentMediaItem (langsung mulai dari index acak).
    if (!isFromShuffleButton && getCurrentMediaItem == null) return;
    int originalCurrentSongSequence = isFromShuffleButton
        ? 0
        : int.parse(getCurrentMediaItem!.extras!['index']) - 1;
    final playlist = currentPlayingPlaylist.isNotEmpty
        ? currentPlayingPlaylist
        : Get.find<AudioStateController>().playlist;
    final playlistLength = playlist.length;
    if (playlistLength == 0) return;
    final random = Random();

    int index;
    if (isShuffleEnabled.value || isFromShuffleButton) {
      if (isFromShuffleButton) {
        isShuffleEnabled.value = true;
      }
      // Jika kita punya hasil pre-fetch yang valid untuk mode shuffle, gunakan index pre-fetch tersebut!
      if (!isFromShuffleButton &&
          _prefetchedCandidateIndex != null &&
          _prefetchedTrackId != null &&
          _prefetchedCandidateIndex! < playlistLength &&
          playlist[_prefetchedCandidateIndex!].musicId.toString() ==
              _prefetchedTrackId) {
        index = _prefetchedCandidateIndex!;
      } else {
        index = playlistLength > 1
            ? (originalCurrentSongSequence +
                    1 +
                    random.nextInt(playlistLength - 1)) %
                playlistLength
            : 0;
      }
    } else {
      originalCurrentSongSequence += 1;
      index = originalCurrentSongSequence;
      if (playlistLength < originalCurrentSongSequence + 1) {
        if (repeatMode.value == 'all') {
          originalCurrentSongSequence = 0;
          index = 0;
        }
      }
    }

    if (!(!isShuffleEnabled.value &&
        playlistLength < originalCurrentSongSequence + 1)) {
      final music = playlist[index];
      final mediaItem = MediaItem(
        id: music.musicId.toString(),
        title: music.title,
        album: music.album,
        artUri: Uri.parse(music.cover),
        artist: music.artist,
        extras: music.extras?.toMap() ?? {},
      );
      playMusicNow(
        audioStateController: Get.find<AudioStateController>(),
        mediaItem: mediaItem,
        isFromButton: isFromButton,
      );
    }
  }

  void seekPreviousButton() {
    if (getCurrentMediaItem == null) return;
    if (_isIdQueueActive) {
      final currentId = int.tryParse(getCurrentMediaItem!.id);
      if (currentId != null) {
        final list = _activeQueueIds;
        final idx = list.indexOf(currentId);
        if (idx > 0) {
          unawaited(_resolveAndPlayById(list[idx - 1], isFromButton: true));
          return;
        }
      }
    }
    int currentIndex = int.parse(getCurrentMediaItem!.extras!['index']) - 1;
    final playlist = currentPlayingPlaylist.isNotEmpty
        ? currentPlayingPlaylist
        : Get.find<AudioStateController>().playlist;
    if (1 != currentIndex + 1 && playlist.isNotEmpty && currentIndex > 0) {
      currentIndex -= 1;
      final music = playlist[currentIndex];
      final mediaItem = MediaItem(
        id: music.musicId.toString(),
        title: music.title,
        album: music.album,
        artUri: Uri.parse(music.cover),
        artist: music.artist,
        extras: music.extras?.toMap() ?? {},
      );
      playMusicNow(
        audioStateController: Get.find<AudioStateController>(),
        mediaItem: mediaItem,
        isFromButton: true,
      );
    }
  }

  void toggleShuffleButton() {
    isShuffleEnabled.value = !isShuffleEnabled.value;
    _resetPrefetchState();
    if (isShuffleEnabled.value) {
      if (_isIdQueueActive) {
        final currentId = int.tryParse(getCurrentMediaItem?.id ?? '');
        _rebuildShuffledQueueIds(currentId);
        if (currentId != null) {
          unawaited(_prefetchUpcomingMetadata(currentId));
        }
      }
      showToast('Shuffle enabled');
    } else {
      showToast('Shuffle disabled');
    }
  }

  void toggleRepeatButton(String repeat) {
    repeatMode.value = repeat;
    _resetPrefetchState();
    final player = Get.find<AudioStateController>().activePlayer.value;
    if (player != null) {
      if (repeat == 'one') {
        player.setLoopMode(LoopMode.one);
      } else {
        player.setLoopMode(LoopMode.off);
      }
    }
  }
}
