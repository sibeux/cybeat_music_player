import 'package:cybeat_music_player/common/utils/colorize_terminal.dart';
import 'package:cybeat_music_player/common/utils/url_formatter.dart';
import 'package:cybeat_music_player/core/models/music.dart';
import 'package:cybeat_music_player/core/networks/dio_client.dart';
import 'package:cybeat_music_player/core/services/auth_service.dart';
import 'package:cybeat_music_player/features/recent_music/widgets/recents_music_list.dart';
import 'package:cybeat_music_player/common/widgets/shimmer_music_list.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hexcolor/hexcolor.dart';

var isPlaying = false;

class RecentsMusicScreen extends StatefulWidget {
  const RecentsMusicScreen({super.key});

  @override
  State<RecentsMusicScreen> createState() => _RecentsMusicScreenState();
}

class _RecentsMusicScreenState extends State<RecentsMusicScreen> {
  String? _error;
  var isLoading = true;
  List<Music> _musicItems = [];

  @override
  void initState() {
    super.initState();
    getMusicData();
  }

  Future<void> getMusicData() async {
    String userId = Get.find<AuthService>().userId.value.toString();
    String api = getEndpoint('PLAYLIST_API_URL');

    try {
      final response = await DioClient().dio.get(
        api,
        queryParameters: {'recents_music': userId},
      );

      final dynamic decoded = response.data;
      if (decoded == null ||
          (decoded is String &&
              (decoded.trim().isEmpty || decoded.trim() == 'null'))) {
        if (!mounted) return;
        setState(() {
          isLoading = false;
        });
        return;
      }

      List<dynamic> listData = [];

      if (decoded is List) {
        listData = decoded;
      } else if (decoded is Map<String, dynamic>) {
        if (decoded['data'] is List) {
          listData = decoded['data'] as List<dynamic>;
        } else if (decoded['status'] == 'error' ||
            decoded.containsKey('error')) {
          final msg = 'Recents API returned error: $decoded';
          logError(msg);
          if (!mounted) return;
          setState(() {
            _error = decoded['message']?.toString() ??
                decoded['error']?.toString() ??
                'Failed to load items';
            isLoading = false;
          });
          return;
        }
      }

      final List<Music> loadedItems = [];

      for (final item in listData) {
        if (item is! Map) continue;
        loadedItems.add(
          Music(
            musicId: int.tryParse(item['id_music']?.toString() ?? '') ?? 0,
            title: item['title']?.toString() ?? 'Unknown Title',
            artist: item['artist']?.toString() ?? 'Unknown Artist',
            album: item['album']?.toString() ?? 'Unknown Album',
            cover: regexGdriveHostUrl(
              url: item['cover']?.toString() ?? '',
              musicId: '0',
              isAudio: false,
            ),
            linkDrive: '',
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _musicItems = loadedItems;
        isLoading = false;
      });
    } on DioException catch (e, st) {
      final status = e.response?.statusCode;
      logError(
        'Failed to load recents (HTTP $status): ${e.response?.data ?? e.message}',
        error: e,
        stack: st,
      );
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load items';
        isLoading = false;
      });
    } catch (e, st) {
      logError('Error loading recents music: $e', error: e, stack: st);
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget content = const Center(
      child: Text('No music in recents!'),
    );

    if (isLoading) {
      content = const ShimmerMusicList();
    }

    if (_musicItems.isNotEmpty) {
      content = ListView.builder(
        itemCount: _musicItems.length,
        physics: const ClampingScrollPhysics(),
        primary: false,
        itemBuilder: (context, index) {
          return RecentMusicList(
            index: index,
            music: _musicItems[index],
          );
        },
      );
    }

    if (_error != null) {
      content = const Padding(
        padding: EdgeInsets.all(20.0),
        child: Center(
          child: Text("Error occured. Try Again later."),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: HexColor('#fefffe'),
        scrolledUnderElevation: 0.0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded),
          tooltip: 'Menu',
          onPressed: () {
            Get.back(id: 1);
          },
        ),
        centerTitle: true,
        toolbarHeight: 60,
        title: Text(
          'Recents Music',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: HexColor('#1e0b2b'),
            fontSize: 21,
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: Container(
                          color: HexColor('#fefffe'),
                          padding: const EdgeInsets.only(top: 8),
                          width: double.infinity,
                          child: content,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
