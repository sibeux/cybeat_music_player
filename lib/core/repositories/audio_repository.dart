import 'dart:async';

import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/url_formatter.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:dio/dio.dart';

class AudioRepository {
  final dio = DioClient().dio;

  String _resolveV2SongsBaseUrl() {
    String v1Url = getEndpoint('GET_SONG_API_URL').replaceAll(RegExp(r'/+$'), '');
    if (v1Url.endsWith('/music/song/index.php')) {
      return '${v1Url.substring(0, v1Url.length - '/music/song/index.php'.length)}/v2/music/songs';
    }
    if (v1Url.endsWith('/music/song')) {
      return '${v1Url.substring(0, v1Url.length - '/music/song'.length)}/v2/music/songs';
    }
    return '$v1Url/v2/music/songs';
  }

  Future<Map<String, Object?>> getSongs({
    required String albumType,
    required String albumId,
  }) async {
    String endpoint = getEndpoint('GET_SONG_API_URL');
    try {
      final response = await dio.get(
        endpoint,
        queryParameters: {
          'uid': albumId,
          'type': albumType,
        },
      ).timeout(const Duration(seconds: 30));
      return response.data;
    } on TimeoutException {
      logError('getSongs timed out for albumId=$albumId, type=$albumType');
      return {};
    } on DioException catch (e) {
      // Jika Interceptor gagal refresh (misal refresh token habis),
      // dia akan melempar DioException 401 ke sini.
      if (e.response?.statusCode == 401 || e.response?.statusCode == 403) {
        logWarning('User is not authorized. Showing limited data.');
        return e.response?.data; // Return data limited jika ada
      }

      logError('Critical error: ${e.toString()}');
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getSongsV2({
    required String albumType,
    required String albumId,
    int limit = 50,
    String? cursor,
    bool includeTotal = true,
    String? search,
    String? sort,
    String? order,
    CancelToken? cancelToken,
  }) async {
    final String endpoint = '${_resolveV2SongsBaseUrl()}/';
    final Map<String, dynamic> queryParams = {
      'type': albumType,
      'uid': albumId,
      'limit': limit,
      'include_total': includeTotal ? 1 : 0,
    };
    if (cursor != null && cursor.isNotEmpty) {
      queryParams['cursor'] = cursor;
    }
    if (search != null && search.trim().isNotEmpty) {
      queryParams['search'] = search.trim();
    }
    if (sort != null && sort.isNotEmpty) {
      queryParams['sort'] = sort;
    }
    if (order != null && order.isNotEmpty) {
      queryParams['order'] = order;
    }

    try {
      final response = await dio
          .get(
            endpoint,
            queryParameters: queryParams,
            cancelToken: cancelToken,
          )
          .timeout(const Duration(seconds: 30));
      return Map<String, dynamic>.from(response.data as Map);
    } on TimeoutException {
      logError('getSongsV2 timed out for albumId=$albumId, type=$albumType');
      return {};
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      if (e.response?.statusCode == 401 || e.response?.statusCode == 403) {
        logWarning('User is not authorized. Showing limited data.');
        return Map<String, dynamic>.from((e.response?.data as Map?) ?? {});
      }
      logError('Critical error in getSongsV2: ${e.toString()}');
      rethrow;
    }
  }

  Future<List<int>> getSongIdsV2({
    required String albumType,
    required String albumId,
    bool excludeAlac = false,
    CancelToken? cancelToken,
  }) async {
    final String endpoint = '${_resolveV2SongsBaseUrl()}/ids/';
    final Map<String, dynamic> queryParams = {
      'type': albumType,
      'uid': albumId,
    };
    if (excludeAlac) {
      queryParams['exclude_alac'] = 1;
    }

    try {
      final response = await dio
          .get(
            endpoint,
            queryParameters: queryParams,
            cancelToken: cancelToken,
          )
          .timeout(const Duration(seconds: 30));
      final data = response.data;
      if (data is Map && data['data'] is List) {
        return (data['data'] as List)
            .map((id) => int.tryParse(id.toString()) ?? 0)
            .where((id) => id > 0)
            .toList();
      }
      return [];
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      logWarning('getSongIdsV2 failed for $albumType:$albumId -> ${e.message}');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getSongsByIdsV2({
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    if (ids.isEmpty) return [];
    final String endpoint = '${_resolveV2SongsBaseUrl()}/by-ids/';
    try {
      final response = await dio
          .post(
            endpoint,
            data: {'ids': ids},
            cancelToken: cancelToken,
          )
          .timeout(const Duration(seconds: 30));
      final data = response.data;
      if (data is Map && data['data'] is List) {
        return (data['data'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
      }
      return [];
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      logWarning('getSongsByIdsV2 failed -> ${e.message}');
      return [];
    }
  }

  // [CYBEAT-FLOW-001-E] Repository layer untuk set recent music, codec, dan dominant color.
  // Dipanggil dari AudioStateController.setRecentsCodecDominantColor secara fire & forget.
  // Lihat: docs/CYBEAT-FLOW-001_recent_codec_dominant_color.md
  Future<Map<String, Object?>> setRecentCodecDominantColor(
      {required int? musicId,
      required int albumId,
      required String albumType,
      required String musicUrl,
      required String imageUrl,
      required bool isCodecExist,
      required bool isDominantColorExist,
      required bool isFromGdrive}) async {
    String endpoint = getEndpoint('RECENT_MUSIC_API_URL');
    try {
      final response = await dio
          .post(
            endpoint,
            // [CYBEAT-FLOW-001-E] WAJIB pakai FormData.fromMap(), BUKAN plain Map.
            // PHP $_POST hanya bisa baca multipart/form-data atau x-www-form-urlencoded.
            // Kalau dikirim sebagai JSON (Map biasa), $_POST di PHP akan kosong → 400 Bad Request.
            // Lihat BUG-002 di docs/CYBEAT-FLOW-001_recent_codec_dominant_color.md
            data: FormData.fromMap({
              'music_id': musicId,
              'album_id': albumId,
              'album_type': albumType,
              // Jika codec sudah ada ATAU berasal dari stream drive,
              // maka tidak perlu dicek lewat backend recent music.
              'codec_exist': (isCodecExist || isFromGdrive) ? "true" : "false",
              // Dominant color tidak perlu cek isFromGdrive karena hanya lewat recent.
              'dominant_color_exist': isDominantColorExist ? "true" : "false",
              'music_url': musicUrl,
              'image_url': imageUrl,
            }),
            // // Konfigurasi ini HANYA berlaku untuk request ini saja
            // options: Options(
            //   validateStatus: (status) {
            //     // Izinkan status 200 (Success) DAN 401 (Unauthorized) atau status lain
            //     // agar tidak langsung masuk ke catch block.
            //     return status == 200 ||
            //         status == 400 ||
            //         status == 401 ||
            //         status == 403 ||
            //         status == 500;
            //   },
            // ),
          )
          .timeout(const Duration(seconds: 30));

      return response.data;
    } on TimeoutException {
      throw Exception(
          'Failed to setRecentCodecDominantColor. Error: TimeoutException');
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 || e.response?.statusCode == 403) {
        logWarning('User is not authorized. Showing limited data.');
        return e.response?.data; // Return data limited jika ada
      } else if (e.response?.statusCode == 400) {
        logError(
            'setRecentCodecDominantColor: 400 Bad Request. Check POST fields. Response: ${e.response?.data}');
        return {};
      } else if (e.response?.statusCode == 500) {
        logError(
            'Failed to setRecentCodecDominantColor. Error: ${e.response?.data}. Status code: ${e.response?.statusCode}');
        return {};
      } else {
        logError(
            'Critical error in setRecentCodecDominantColor. Error: ${e.response?.data}. Status code: ${e.response?.statusCode}');
      }
      rethrow;
    }
  }
}
