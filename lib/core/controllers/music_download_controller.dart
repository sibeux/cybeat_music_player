import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/toast.dart';
import 'package:cybeat_music_player/core/controllers/music_player_controller.dart';
import 'package:cybeat_music_player/core/models/album.dart';
import 'package:cybeat_music_player/core/controllers/audio_state_controller.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MusicDownloadController extends GetxController {
  var musicOfflineList = RxList<dynamic>([]);
  var rebuildDelete = false.obs;
  var dataProgressDownload = <String, Map<String, dynamic>>{}.obs;
  var downloadedSongIds = <String>{}.obs;

  final musicPlayerController = Get.find<MusicPlayerController>();
  final audioStateController = Get.find<AudioStateController>();
  final _apiDio = DioClient().dio;

  @override
  void onInit() {
    super.onInit();
    _loadDownloadedSongIds();
  }

  Future<void> _loadDownloadedSongIds() async {
    final prefs = await SharedPreferences.getInstance();
    final uids = prefs.getStringList('uidDownloadedSongs') ?? [];
    downloadedSongIds.assignAll(uids);
  }

  bool isSongDownloaded(String songId) {
    return downloadedSongIds.contains(songId);
  }

  Map<String, dynamic>? _parseSongEntry(String songData) {
    final trimmed = songData.trim();
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed) as Map<String, dynamic>;
        return {
          'id_music': decoded['id_music']?.toString() ?? '',
          'title': decoded['title']?.toString() ?? 'Unknown Title',
          'artist': decoded['artist']?.toString() ?? 'Unknown Artist',
          'album': decoded['album']?.toString() ?? 'Unknown Album',
          'cover': decoded['cover']?.toString() ?? '',
          'favorite': decoded['favorite']?.toString() ?? 'false',
          'is_downloaded': decoded['is_downloaded']?.toString() ?? 'true',
          'filePath': decoded['filePath']?.toString() ?? '',
          'disc_number': int.tryParse(decoded['disc_number']?.toString() ?? '') ?? 1,
          'uploader': decoded['uploader']?.toString() ?? 'Cybeat',
          'music_quality': decoded['music_quality']?.toString() ?? '',
          'codec_name': decoded['codec_name']?.toString() ?? '--',
          'sample_rate': decoded['sample_rate']?.toString() ?? '--',
          'bit_rate': decoded['bit_rate']?.toString() ?? '--',
          'bits_per_raw_sample': decoded['bits_per_raw_sample']?.toString() ?? '--',
          'bg_color': decoded['bg_color']?.toString() ?? '',
          'text_color': decoded['text_color']?.toString() ?? '',
        };
      } catch (e) {
        logError('Error parsing JSON offline song entry: $e');
        return null;
      }
    }

    // Backward compatibility untuk format lama yang dipisahkan '|'
    final parts = songData.split('|');
    if (parts.length < 8) return null;
    return {
      'id_music': parts[0],
      'title': parts[1],
      'artist': parts[2],
      'album': parts[3],
      'cover': parts[4],
      'favorite': parts[5],
      'is_downloaded': parts[6],
      'filePath': parts.sublist(7).join('|'),
      'disc_number': 1,
    };
  }

  String _extractSongIdFromEntry(String songData) {
    final trimmed = songData.trim();
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed) as Map<String, dynamic>;
        return decoded['id_music']?.toString() ?? '';
      } catch (_) {
        return '';
      }
    }
    return songData.split('|').first;
  }

  void goOfflineScreen() {
    Album playlist = Album(
      uid: 'offline',
      title: 'Offline Music',
      author: 'Nasrul Wahabi',
      playedAt: 'no date',
      createdAt: 'no date',
      pinAt: 'no date',
      isEditable: 'true',
      image: {},
      bgColor: 'ffffff',
      pin: 'false',
      type: 'offline',
    );

    musicPlayerController.openAlbum(album: playlist);
  }

  Future<void> checkListTempDir() async {
    // getTemporaryDirectory(); ini buat cache file.
    // final directory = await getTemporaryDirectory();
    // Kita pakai getApplicationDocumentsDirectory(); biar disimpan di direktori aplikasi.
    final directory = await getApplicationDocumentsDirectory();
    final appDirPath = directory.path;

    // Mendapatkan daftar file yang ada di direktori.
    final appDir = Directory(appDirPath);
    final files = appDir.listSync();

    // Mencetak nama file yang ada di dalamnya
    for (var file in files) {
      logInfo('File found: ${file.path}');
    }
  }

  Future<void> downloadOfflineMusic(MediaItem mediaItem) async {
    final String songId =
        (mediaItem.extras?['music_id'] ?? mediaItem.id).toString();
    String? filePath;

    try {
      // Kita pakai getApplicationDocumentsDirectory(); biar disimpan di direktori aplikasi.
      final directory = await getApplicationDocumentsDirectory();

      dataProgressDownload[songId] = {
        'progress': 0.0,
      };
      dataProgressDownload.refresh();

      // 1. Ambil presigned stream_url menggunakan DioClient (dengan auth interceptor)
      final String apiUrl = (mediaItem.extras?['url'] ?? '').toString();
      if (apiUrl.isEmpty) {
        throw Exception('Music URL is empty');
      }

      logInfo('Mengambil presigned URL untuk download: ${mediaItem.title} ($songId)');
      final response = await _apiDio.get(
        apiUrl,
        queryParameters: {
          'music_id': songId,
        },
      );

      final String? streamUrl =
          response.data is Map ? response.data['stream_url']?.toString() : null;
      if (streamUrl == null || streamUrl.isEmpty) {
        throw Exception('Presigned stream_url tidak ditemukan pada response');
      }

      // 2. Buat nama file yang aman & pertahankan ekstensi audio dari URL
      final sanitizedTitle = mediaItem.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .replaceAll(RegExp(r'\s+'), '_');
      final uriPath = Uri.parse(streamUrl).path;
      final extMatch = RegExp(r'\.[a-zA-Z0-9]{2,5}$').firstMatch(uriPath);
      final extension = extMatch?.group(0) ?? '';
      filePath = '${directory.path}/${songId}_$sanitizedTitle$extension';

      // 3. Unduh file audio langsung dari presigned URL (tanpa header Auth API)
      final downloadDio = Dio();
      int lastNotifyMs = 0;
      await downloadDio.download(
        streamUrl,
        filePath,
        onReceiveProgress: (count, total) {
          if (total > 0) {
            final progress = (count / total).clamp(0.0, 1.0);
            dataProgressDownload[songId]?['progress'] = progress;
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (progress >= 1.0 || nowMs - lastNotifyMs >= 150) {
              lastNotifyMs = nowMs;
              dataProgressDownload.refresh(); // Agar UI terupdate tanpa spam rebuild
            }
          }
        },
      );

      // Setelah file diunduh, simpan metadata di SharedPreferences
      await saveDownloadedSong(mediaItem, filePath);
    } catch (e, st) {
      dataProgressDownload.remove(songId);
      dataProgressDownload.refresh();
      if (filePath != null) {
        final partialFile = File(filePath);
        if (await partialFile.exists()) {
          await partialFile.delete();
        }
      }
      logError("Error downloading song: $e", error: e, stack: st);
      showRemoveAlbumToast('Failed to download song');
    }
  }

  Future<void> saveDownloadedSong(MediaItem mediaItem, String filePath) async {
    // Menyimpan metadata (ID lagu, info lagu, dan path lokal) ke SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    final downloadedSongs = prefs.getStringList('downloadedSongs') ?? [];
    final uidDownloadedSongs = prefs.getStringList('uidDownloadedSongs') ?? [];

    final String songId =
        (mediaItem.extras?['music_id'] ?? mediaItem.id).toString();
    final metadata = mediaItem.extras?['metadata'] as Map<String, dynamic>?;
    final dominantColor =
        mediaItem.extras?['dominant_color'] as Map<String, dynamic>?;

    final entryMap = {
      'id_music': songId,
      'title': mediaItem.title,
      'artist': mediaItem.artist ?? 'Unknown Artist',
      'album': mediaItem.album ?? 'Unknown Album',
      'cover': mediaItem.artUri?.toString() ?? '',
      'favorite': (mediaItem.extras?['favorite'] ?? false).toString(),
      'is_downloaded': 'true',
      'filePath': filePath,
      'disc_number':
          int.tryParse(mediaItem.extras?['disc_number']?.toString() ?? '') ?? 1,
      'uploader': mediaItem.extras?['uploader']?.toString() ?? 'Cybeat',
      'music_quality':
          mediaItem.extras?['is_lossless'] == true ? 'lossless' : 'lossy',
      'codec_name': metadata?['codec_name']?.toString() ?? '--',
      'sample_rate': metadata?['sample_rate']?.toString() ?? '--',
      'bit_rate': metadata?['bit_rate']?.toString() ?? '--',
      'bits_per_raw_sample':
          metadata?['bits_per_raw_sample']?.toString() ?? '--',
      'bg_color': dominantColor?['bg_color']?.toString() ?? '',
      'text_color': dominantColor?['text_color']?.toString() ?? '',
    };

    // Hapus entri lama jika lagu dengan ID sama pernah tersimpan
    downloadedSongs.removeWhere((song) => _extractSongIdFromEntry(song) == songId);
    uidDownloadedSongs.removeWhere((uid) => uid == songId);

    downloadedSongs.add(jsonEncode(entryMap));
    uidDownloadedSongs.add(songId);

    await prefs.setStringList('downloadedSongs', downloadedSongs);
    await prefs.setStringList('uidDownloadedSongs', uidDownloadedSongs);

    downloadedSongIds.add(songId);
    mediaItem.extras?['is_downloaded'] = true;

    showRemoveAlbumToast('Song downloaded successfully');

    dataProgressDownload.remove(songId);
    dataProgressDownload.refresh();
    logSuccess("Song successfully downloaded and saved in $filePath");
  }

  Future<void> getDownloadedSongs() async {
    final prefs = await SharedPreferences.getInstance();
    final downloadedSongs = prefs.getStringList('downloadedSongs') ?? [];
    final uids = prefs.getStringList('uidDownloadedSongs') ?? [];
    downloadedSongIds.assignAll(uids);

    await checkListTempDir();

    final list = downloadedSongs
        .map(_parseSongEntry)
        .whereType<Map<String, dynamic>>()
        .toList();

    musicOfflineList.value = list;
  }

  Future<void> deleteSpecificFile(
    String filePath,
    MediaItem mediaItem,
    AudioStateController audioState,
  ) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final appDirPath = directory.path;
      final namefile = filePath.split('/').last;

      File file = File(filePath);
      if (!await file.exists()) {
        file = File('$appDirPath/$namefile');
      }

      if (await file.exists()) {
        await file.delete();
        logInfo('File deleted: ${file.path}');
      } else {
        logWarning('File does not exist on disk, cleaning metadata: $filePath');
      }

      final prefs = await SharedPreferences.getInstance();
      final downloadedSongs = prefs.getStringList('downloadedSongs') ?? [];
      final uidDownloadedSongs =
          prefs.getStringList('uidDownloadedSongs') ?? [];
      final String songId =
          (mediaItem.extras?['music_id'] ?? mediaItem.id).toString();

      // Cari dan hapus entri yang mengandung songId (baik format JSON maupun legacy)
      downloadedSongs
          .removeWhere((song) => _extractSongIdFromEntry(song) == songId);
      uidDownloadedSongs.removeWhere((uid) => uid == songId);

      // Simpan kembali daftar yang sudah diperbarui
      await prefs.setStringList('downloadedSongs', downloadedSongs);
      await prefs.setStringList('uidDownloadedSongs', uidDownloadedSongs);
      downloadedSongIds.remove(songId);

      final list = downloadedSongs
          .map(_parseSongEntry)
          .whereType<Map<String, dynamic>>()
          .toList();

      musicOfflineList.value = list;

      // Jika musik yang dihapus sedang diputar atau playlist aktif adalah offline, hentikan pemutaran
      final isDeletingCurrentSong =
          musicPlayerController.getCurrentMediaItem?.id == songId;
      final isActiveOffline =
          musicPlayerController.currentActivePlaylist.value?.type
                  .toLowerCase() ==
              'offline';
      if (isDeletingCurrentSong || isActiveOffline) {
        await audioState.clear();
        musicPlayerController.killMusic();
      }

      final targetAlbum = musicPlayerController.currentViewedAlbum.value ??
          musicPlayerController.currentActivePlaylist.value;
      if (targetAlbum != null) {
        await audioState.init(targetAlbum);
        if (isActiveOffline) {
          musicPlayerController.setActivePlaylist(targetAlbum);
          musicPlayerController.setPlayingPlaylist(audioState.playlist);
        }
      }

      // Untuk memberitahu bahwa musik sudah tidak ada di offline,
      // (Ikon centang downloaded hilang).
      mediaItem.extras?['is_downloaded'] = false;

      showRemoveAlbumToast('Music has been deleted from offline');
      Get.back();
    } catch (e, st) {
      logError('Error deleting file: $e', error: e, stack: st);
    } finally {
      // Ini dipakai agar musik di azlistview di-rebuild.
      rebuildDelete.value = !rebuildDelete.value;
    }
  }
}
