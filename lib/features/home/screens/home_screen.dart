import 'package:cybeat_music_player/features/home/controllers/home_controller.dart';
import 'package:cybeat_music_player/core/controllers/audio_state_controller.dart';
import 'package:cybeat_music_player/features/home/widgets/home_filter/home_filter_grid.dart';
import 'package:cybeat_music_player/features/home/widgets/home_list/home_list_scale_tap.dart';
import 'package:cybeat_music_player/features/home/widgets/scale_tap_profile.dart';
import 'package:cybeat_music_player/features/playlist/new_playlist/widgets/show_new_playlist_modal.dart';
import 'package:cybeat_music_player/features/home/widgets/home_sort/scale_tap_sort.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_reorderable_grid_view/widgets/reorderable_builder.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:pull_to_refresh/pull_to_refresh.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _homeController = Get.find<HomeController>();
  final _audioStateController = Get.find<AudioStateController>();
  final _scrollController = ScrollController();
  final _refreshController = RefreshController(initialRefresh: false);

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.white,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.white,
      systemNavigationBarIconBrightness: Brightness.dark,
    ));
  }

  @override
  void dispose() {
    _refreshController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: HexColor('#fefffe'),
      appBar: AppBar(
        backgroundColor: HexColor('#fefffe'),
        scrolledUnderElevation: 0,
        elevation: 0,
        toolbarHeight: 20.h,
        automaticallyImplyLeading: false,
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 20.w),
            child: Column(
              children: [
                Row(
                  children: [
                    ScaleTapProfile(
                      onTap: () {
                        // ** Kalau drawer dari file ini, perlu Builder.
                        // Ini memanggil drawer di root page.
                        _homeController.openDrawer(context);
                      },
                    ),
                    Container(
                      margin: EdgeInsets.only(left: 10.w),
                      child: Obx(
                        () => Text(
                          _homeController.fullName.isNotEmpty
                              ? 'Hi, ${_homeController.fullName}'
                              : 'Welcome',
                          maxLines: 1,
                          style: TextStyle(
                            overflow: TextOverflow.ellipsis,
                            fontSize: 22.sp,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: () {
                        Get.toNamed('/search_album', id: 1);
                      },
                      child: const Icon(
                        Icons.search_outlined,
                        color: Colors.black,
                        size: 30,
                      ),
                    ),
                    const SizedBox(
                      width: 10,
                    ),
                    GestureDetector(
                      onTap: () {
                        showNewPlaylistModal(context);
                      },
                      child: const Icon(
                        Icons.add,
                        color: Colors.black,
                        size: 30,
                      ),
                    )
                  ],
                ),
                SizedBox(
                  height: 15.h,
                ),
                Obx(
                  // Awalnya, HomeFilterGrid ada const, tetapi di release mode,
                  // dia tidak bergeser, sehingga const dihapus.
                  () => _homeController.filterIsTapped.value ||
                          !_homeController.filterIsTapped.value
                      ? HomeFilterGrid()
                      : SizedBox(),
                ),
              ],
            ),
          ),
          const SizedBox(
            height: 15,
          ),
          Container(
            decoration: BoxDecoration(
              boxShadow: [
                BoxShadow(
                  color: Colors.grey.withValues(alpha: 0.3),
                  spreadRadius: 2,
                  blurRadius: 2,
                  offset: const Offset(0, 1), // changes position of shadow
                ),
              ],
            ),
            child: Divider(
              color: Colors.grey.withValues(alpha: 0.3),
              thickness: 2,
              height: 0,
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: 20.w, right: 10.w),
              child: RawScrollbar(
                radius: const Radius.circular(10),
                controller: _scrollController,
                thumbVisibility: false,
                timeToFade: const Duration(milliseconds: 500),
                padding: EdgeInsets.only(top: 55.h),
                thickness: 5,
                thumbColor: HexColor('#ac8bc9').withValues(alpha: 0.7),
                trackVisibility: false,
                child: Obx(
                  () => ReorderableBuilder.builder(
                    itemCount: _homeController.selectedAlbum.length,
                    scrollController: _scrollController,
                    enableDraggable: false,
                    childBuilder: (itemBuilder) {
                    return SmartRefresher(
                      // FIX [CYBEAT-ERR-002]: Use local RefreshController to avoid shared controller bugs
                      controller: _refreshController,
                      scrollController: _scrollController,
                      onRefresh: () =>
                          _homeController.onRefresh(_refreshController),
                      onLoading: () =>
                          _homeController.onLoading(_refreshController),
                      enablePullDown: true,
                      enablePullUp: true,
                      header: const ClassicHeader(
                        height: 40,
                        refreshStyle: RefreshStyle.Follow,
                        refreshingIcon: SizedBox(
                          width: 25,
                          height: 25,
                          child: CircularProgressIndicator(
                            color: Colors.black,
                            strokeWidth: 2,
                          ),
                        ),
                        releaseText: 'Release to refresh',
                        refreshingText: 'Loading data...',
                        completeText: 'Success',
                        idleText: 'Pull down to refresh',
                        failedText: 'Failed',
                        textStyle: TextStyle(
                          color: Colors.black,
                          fontSize: 12,
                        ),
                      ),
                      footer: const ClassicFooter(
                        height: 40,
                        loadStyle: LoadStyle.ShowWhenLoading,
                        loadingIcon: SizedBox(
                          width: 25,
                          height: 25,
                          child: CircularProgressIndicator(
                            color: Colors.black,
                            strokeWidth: 2,
                          ),
                        ),
                        idleText: 'Pull up to load more',
                        loadingText: 'Loading data...',
                        noDataText: 'No more data',
                        textStyle: TextStyle(
                          color: Colors.black,
                          fontSize: 12,
                        ),
                      ),
                      child: CustomScrollView(
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.only(right: 10.w),
                            sliver: SliverToBoxAdapter(
                              child: Column(
                                children: [
                                  SizedBox(
                                    height: 15.h,
                                  ),
                                  Row(
                                    children: [
                                      ScaleTapSort(),
                                      const Spacer(),
                                      InkWell(
                                        onTap: () {
                                          _homeController.changeLayoutGrid();
                                        },
                                        child: Obx(
                                          () => _homeController
                                                      .albumCountGrid.value ==
                                                  1
                                              ? const Icon(
                                                  Icons.view_list_outlined)
                                              : const Icon(
                                                  Icons.grid_view_outlined),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(
                                    height: 15,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Obx(() {
                            // Touch isTapped so pin/unpin/remove/loadMore still trigger updates
                            _homeController.isTapped.value;
                            if (_homeController.isLoading) {
                              return const SliverToBoxAdapter(
                                child: SizedBox(
                                  height: 400,
                                  child: Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                ),
                              );
                            }
                            final albums = _homeController.selectedAlbum;
                            if (albums.isEmpty) {
                              return const SliverToBoxAdapter(
                                child: Center(
                                  child: Text('No album found'),
                                ),
                              );
                            }
                            final crossAxisCount =
                                _homeController.albumCountGrid.value;
                            return SliverPadding(
                              padding: EdgeInsets.only(right: 10.w),
                              sliver: SliverGrid(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisSpacing: 15,
                                  mainAxisSpacing: 10,
                                  crossAxisCount: crossAxisCount,
                                  childAspectRatio:
                                      crossAxisCount == 1 ? 40 / 9 : 2 / 3.5,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final album = albums[index];
                                    if (album == null) {
                                      return const SizedBox.shrink();
                                    }
                                    return itemBuilder(
                                      HomeListScaleTap(
                                        key: ValueKey(
                                            '${album.type.toLowerCase()}:${album.uid}'),
                                        playlist: album,
                                        audioState: _audioStateController,
                                      ),
                                      index,
                                    );
                                  },
                                  childCount: albums.length,
                                  addAutomaticKeepAlives: false,
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    );
                  },
                ),
                ),
              ),
            ),
          ),
          Obx(
            () => SizedBox(
              height: _homeController
                      .musicPlayerController.isMusicActiveNow.value
                  ? 50.h
                  : 0,
            ),
          ),
        ],
      ),
    );
  }
}
