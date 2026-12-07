import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'music_service.dart';

const Color kSpotifyBg = Color(0xFF121212);
const Color kSpotifySurface = Color(0xFF181818);
const Color kSpotifyCard = Color(0xFF282828);
const Color kSpotifyGreen = Color(0xFF1DB954);
const Color kSpotifyGrey = Color(0xFFB3B3B3);
const Color kSpotifyMiniBg = Color(0xFF2A1E1B);
const Color kLyricsCardColor = Color(0xFFAF3B2C);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.nati.music.channel.audio',
    androidNotificationChannelName: 'Nati Spotify Playback',
    androidNotificationOngoing: true,
  );
  runApp(const SpotifyPremiumApp());
}

class SpotifyPremiumApp extends StatelessWidget {
  const SpotifyPremiumApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nati Spotify',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: kSpotifyBg,
        colorScheme: const ColorScheme.dark(
          primary: kSpotifyGreen,
          surface: kSpotifySurface,
        ),
        sliderTheme: const SliderThemeData(
          trackHeight: 3,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
          overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
          activeTrackColor: Colors.white,
          inactiveTrackColor: Color(0x3DFFFFFF),
          thumbColor: Colors.white,
        ),
      ),
      home: const MainShell(),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  final MusicService _service = MusicService();
  final AudioPlayer _player = AudioPlayer();
  final TextEditingController _searchController = TextEditingController();

  int _navIndex = 0;
  String _homeFilter = 'All';
  String _libraryFilter = 'Downloads';

  bool _loadingHome = true;
  bool _searching = false;
  String? _homeError;

  List<Track> _trending = [];
  List<Track> _searchResults = [];
  List<Track> _downloads = [];
  List<Track> _queue = [];
  ConcatenatingAudioSource? _playlistSource;

  final ValueNotifier<Track?> _currentTrack = ValueNotifier<Track?>(null);
  final ValueNotifier<List<Track>> _likedTracks =
      ValueNotifier<List<Track>>([]);
  final ValueNotifier> _downloadProgress =
      ValueNotifier>({});
  final ValueNotifier<LyricsResult> _currentLyrics =
      ValueNotifier<LyricsResult>(const LyricsResult());
  final ValueNotifier<bool> _loadingLyrics = ValueNotifier<bool>(false);
  final ValueNotifier<double> _playbackSpeed = ValueNotifier<double>(1.0);
  final ValueNotifier<int> _sleepSecondsLeft = ValueNotifier<int>(0);

  StreamSubscription<int?>? _indexSub;
  Timer? _sleepTimer;
  String _lastLyricsTrackId = '';

  final List> _browseGenres = const [
    {'title': 'Afrobeats', 'color': Color(0xFFE13300)},
    {'title': 'Hip-Hop', 'color': Color(0xFFDC148C)},
    {'title': 'Pop', 'color': Color(0xFF148A08)},
    {'title': 'Electronic', 'color': Color(0xFF0D73EC)},
    {'title': 'Chill', 'color': Color(0xFF8D67AB)},
    {'title': 'R&B', 'color': Color(0xFFBA5D07)},
    {'title': 'Ethiopian', 'color': Color(0xFF1E3264)},
    {'title': 'Lo-Fi', 'color': Color(0xFF503750)},
  ];

  @override
  void initState() {
    super.initState();
    _initApp();

    // Sync track & lyrics automatically when changed via Notification Bar or Bluetooth
    _indexSub = _player.currentIndexStream.listen((idx) {
      if (idx != null && idx >= 0 && idx < _queue.length) {
        final active = _resolveTrack(_queue[idx]);
        _currentTrack.value = active;
        _loadLyrics(active);
      }
    });
  }

  Future<void> _initApp() async {
    await _refreshLocalData();
    await _service.initHost();
    await _loadTrending();
  }

  Future<void> _refreshLocalData() async {
    final savedDownloads = await _service.loadDownloadedTracks();
    final savedLikes = await _service.loadLikedTracks();
    if (!mounted) return;
    setState(() => _downloads = savedDownloads);
    _likedTracks.value = _mergeDownloadPaths(savedLikes);
  }

  Future<void> _loadTrending() async {
    setState(() {
      _loadingHome = true;
      _homeError = null;
    });
    try {
      final list = await _service.getTrendingTracks();
      if (!mounted) return;
      setState(() {
        _trending = _mergeDownloadPaths(list);
        _loadingHome = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _homeError = 'ኢንተርኔት የለም — የወረዱ ሙዚቃዎችን ከYour Library ማጫወት ትችላለህ።';
        _loadingHome = false;
      });
    }
  }

  List<Track> _mergeDownloadPaths(List<Track> tracks) {
    final map = {for (final d in _downloads) d.id: d.localPath};
    return tracks
        .map((t) => map.containsKey(t.id) ? t.copyWith(localPath: map[t.id]) : t)
        .toList();
  }

  Track _resolveTrack(Track track) {
    for (final d in _downloads) {
      if (d.id == track.id && d.isDownloaded) return d;
    }
    return track;
  }

  AudioSource _buildAudioSource(Track track) {
    final resolved = _resolveTrack(track);
    final tag = MediaItem(
      id: resolved.id,
      album: resolved.isDownloaded ? 'Offline Downloads' : 'Spotify Premium',
      title: resolved.title,
      artist: resolved.artist,
      duration:
          resolved.duration > 0 ? Duration(seconds: resolved.duration) : null,
      artUri: resolved.artworkUrl.isNotEmpty
          ? Uri.tryParse(resolved.artworkUrl)
          : null,
    );

    if (resolved.isDownloaded && resolved.localPath != null) {
      return AudioSource.file(resolved.localPath!, tag: tag);
    }
    return AudioSource.uri(
      Uri.parse(_service.getStreamUrl(resolved.id)),
      tag: tag,
    );
  }

  Future<void> _playTrack(Track rawTrack, List<Track> sourceList) async {
    final track = _resolveTrack(rawTrack);
    final resolvedQueue = sourceList.map(_resolveTrack).toList();
    int startIndex = resolvedQueue.indexWhere((t) => t.id == track.id);
    if (startIndex == -1) {
      resolvedQueue.insert(0, track);
      startIndex = 0;
    }

    _queue = resolvedQueue;
    _currentTrack.value = track;
    _loadLyrics(track);

    try {
      final playlist = ConcatenatingAudioSource(
        children: _queue.map(_buildAudioSource).toList(),
      );
      _playlistSource = playlist;
      await _player.setAudioSource(playlist, initialIndex: startIndex);
      await _player.setSpeed(_playbackSpeed.value);
      await _player.play();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: kSpotifyCard,
          content: Text(
            'ሙዚቃውን ማጫወት አልተቻለም፤ ኢንተርኔትህን አረጋግጥ።',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _addToQueue(Track track) async {
    final resolved = _resolveTrack(track);
    if (_playlistSource == null || _queue.isEmpty) {
      await _playTrack(resolved, [resolved]);
      return;
    }
    _queue.add(resolved);
    await _playlistSource!.add(_buildAudioSource(resolved));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: kSpotifyCard,
        content: Text(
          '"${resolved.title}" ወደ Queue ገብቷል',
          style: const TextStyle(color: Colors.white),
        ),
      ),
    );
  }

  Future<void> _loadLyrics(Track track) async {
    if (_lastLyricsTrackId == track.id) return;
    _lastLyricsTrackId = track.id;
    _loadingLyrics.value = true;
    _currentLyrics.value = const LyricsResult();

    final result = await _service.fetchLyrics(track);
    if (_lastLyricsTrackId == track.id) {
      _currentLyrics.value = result;
      _loadingLyrics.value = false;
    }
  }

  Future<void> _toggleLike(Track track) async {
    final updated = await _service.toggleLikedTrack(_resolveTrack(track));
    _likedTracks.value = _mergeDownloadPaths(updated);
  }

  bool _isLiked(String trackId) => _likedTracks.value.any((t) => t.id == trackId);

  Future<void> _playNext() async {
    if (_player.hasNext) {
      await _player.seekToNext();
    } else if (_queue.isNotEmpty) {
      await _player.seek(Duration.zero, index: 0);
    }
  }

  Future<void> _playPrevious() async {
    if (_player.position.inSeconds > 3) {
      await _player.seek(Duration.zero);
    } else if (_player.hasPrevious) {
      await _player.seekToPrevious();
    }
  }

  Future<void> _runSearch(String query) async {
    if (query.trim().isEmpty) {
      setState(() {
        _searchResults = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    try {
      final results = await _service.searchTracks(query);
      if (!mounted) return;
      setState(() {
        _searchResults = _mergeDownloadPaths(results);
        _searching = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _searching = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: kSpotifyCard,
          content: Text('ፍለጋው አልተሳካም፤ ደግመህ ሞክር።',
              style: TextStyle(color: Colors.white)),
        ),
      );
    }
  }

  Future<void> _handleDownload(Track track) async {
    final resolved = _resolveTrack(track);
    if (resolved.isDownloaded) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: kSpotifyCard,
          content: Text('ይህ ሙዚቃ ቀድሞውኑ ወርዷል (Offline ዝግጁ ነው)።',
              style: TextStyle(color: Colors.white)),
        ),
      );
      return;
    }
    if (_downloadProgress.value.containsKey(track.id)) return;

    final startMap = Map<String, double>.from(_downloadProgress.value);
    startMap[track.id] = 0.02;
    _downloadProgress.value = startMap;

    try {
      final saved = await _service.downloadTrack(track, (progress) {
        final next = Map<String, double>.from(_downloadProgress.value);
        next[track.id] = progress;
        _downloadProgress.value = next;
      });
      await _refreshLocalData();
      if (!mounted) return;
      setState(() {
        _trending = _mergeDownloadPaths(_trending);
        _searchResults = _mergeDownloadPaths(_searchResults);
      });
      if (_currentTrack.value?.id == saved.id) {
        _currentTrack.value = saved;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: kSpotifyGreen,
          content: Text(
            '${track.title} ወርዷል! (Offline ዝግጁ)',
            style: const TextStyle(
                color: Colors.black, fontWeight: FontWeight.bold),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text('Download አልተሳካም፤ ኢንተርኔትህን አረጋግጥ።'),
        ),
      );
    } finally {
      final done = Map<String, double>.from(_downloadProgress.value);
      done.remove(track.id);
      _downloadProgress.value = done;
    }
  }

  Future<void> _handleDeleteDownload(Track track) async {
    await _service.deleteDownload(track);
    await _refreshLocalData();
    if (!mounted) return;
    setState(() {
      _trending = _mergeDownloadPaths(_trending);
      _searchResults = _mergeDownloadPaths(_searchResults);
    });
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    if (minutes <= 0) {
      _sleepSecondsLeft.value = 0;
      return;
    }
    _sleepSecondsLeft.value = minutes * 60;
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_sleepSecondsLeft.value <= 1) {
        timer.cancel();
        _sleepSecondsLeft.value = 0;
        _player.pause();
      } else {
        _sleepSecondsLeft.value = _sleepSecondsLeft.value - 1;
      }
    });
  }

  int _findActiveLyricIndex(List<LyricLine> lines, Duration pos) {
    int idx = -1;
    for (int i = 0; i < lines.length; i++) {
      if (pos >= lines[i].timestamp) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString();
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _indexSub?.cancel();
    _player.dispose();
    _searchController.dispose();
    _currentTrack.dispose();
    _likedTracks.dispose();
    _downloadProgress.dispose();
    _currentLyrics.dispose();
    _loadingLyrics.dispose();
    _playbackSpeed.dispose();
    _sleepSecondsLeft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kSpotifyBg,
      body: Stack(
        children: [
          IndexedStack(
            index: _navIndex,
            children: [
              _buildHomeTab(),
              _buildSearchTab(),
              _buildLibraryTab(),
            ],
          ),
          // Floating Spotify Mini-Player
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: ValueListenableBuilder<Track?>(
              valueListenable: _currentTrack,
              builder: (context, track, _) {
                if (track == null) return const SizedBox.shrink();
                return _buildMiniPlayer(track);
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xE6121212), Color(0xFF0A0A0A)],
          ),
        ),
        child: BottomNavigationBar(
          currentIndex: _navIndex,
          onTap: (i) => setState(() => _navIndex = i),
          backgroundColor: Colors.transparent,
          elevation: 0,
          type: BottomNavigationBarType.fixed,
          selectedItemColor: Colors.white,
          unselectedItemColor: kSpotifyGrey,
          selectedFontSize: 11,
          unselectedFontSize: 11,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.home_outlined, size: 26),
              activeIcon: Icon(Icons.home_filled, size: 26),
              label: 'Home',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.search, size: 26),
              activeIcon: Icon(Icons.search, size: 28),
              label: 'Search',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.library_music_outlined, size: 25),
              activeIcon: Icon(Icons.library_music, size: 25),
              label: 'Your Library',
            ),
          ],
        ),
      ),
    );
  }

  // ==================== HOME TAB ====================
  Widget _buildHomeTab() {
    final List<Track> activeList = _homeFilter == 'Downloads'
        ? _downloads
        : _homeFilter == 'Liked'
            ? _likedTracks.value
            : _trending;
    final quickPicks = activeList.take(6).toList();

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.28, 0.55],
          colors: [Color(0xFF1F3D2E), Color(0xFF141D18), kSpotifyBg],
        ),
      ),
      child: SafeArea(
        child: RefreshIndicator(
          color: kSpotifyGreen,
          backgroundColor: kSpotifyCard,
          onRefresh: _loadTrending,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            children: [
              // Top Profile + Spotify Filter Pills + Premium Tag
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    const CircleAvatar(
                      radius: 17,
                      backgroundColor: Colors.black,
                      child: Text(
                        'N',
                        style: TextStyle(
                          color: kSpotifyGreen,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _filterPill('All'),
                    const SizedBox(width: 8),
                    _filterPill('Downloads'),
                    const SizedBox(width: 8),
                    _filterPill('Liked'),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        border: Border.all(color: kSpotifyGreen, width: 1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.workspace_premium,
                              size: 14, color: kSpotifyGreen),
                          SizedBox(width: 4),
                          Text(
                            'PREMIUM',
                            style: TextStyle(
                              color: kSpotifyGreen,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              if (_loadingHome)
                const Padding(
                  padding: EdgeInsets.only(top: 120),
                  child: Center(
                    child: CircularProgressIndicator(color: kSpotifyGreen),
                  ),
                )
              else if (_homeError != null && activeList.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 80),
                  child: Column(
                    children: [
                      const Icon(Icons.wifi_off, size: 52, color: kSpotifyGrey),
                      const SizedBox(height: 12),
                      Text(
                        _homeError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: kSpotifyGrey),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: kSpotifyGreen,
                          foregroundColor: Colors.black,
                        ),
                        onPressed: _loadTrending,
                        child: const Text('ደግመህ ሞክር'),
                      ),
                    ],
                  ),
                )
              else ...[
                // 2-Column Spotify Quick Picks Grid
                if (quickPicks.isNotEmpty) ...[
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: quickPicks.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 3.1,
                    ),
                    itemBuilder: (context, index) {
                      final t = quickPicks[index];
                      return InkWell(
                        onTap: () => _playTrack(t, activeList),
                        borderRadius: BorderRadius.circular(5),
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xCC2A2A2A),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Row(
                            children: [
                              _artworkBox(t.artworkUrl, size: 56, radius: 0),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  t.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                ],

                // Made For You Carousel
                if (activeList.isNotEmpty) ...[
                  const Text(
                    'Made For You',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 205,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: math.min(activeList.length, 10),
                      separatorBuilder: (_, __) => const SizedBox(width: 14),
                      itemBuilder: (context, i) {
                        final t = activeList[i];
                        return GestureDetector(
                          onTap: () => _playTrack(t, activeList),
                          child: SizedBox(
                            width: 148,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _artworkBox(t.artworkUrl, size: 148, radius: 6),
                                const SizedBox(height: 8),
                                Text(
                                  t.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  t.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: kSpotifyGrey,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 20),
                ],

                Text(
                  _homeFilter == 'Downloads'
                      ? 'Downloaded Songs'
                      : _homeFilter == 'Liked'
                          ? 'Liked Songs'
                          : 'Trending Now',
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 8),
                if (activeList.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: Center(
                      child: Text(
                        'እዚህ ጋር ገና ሙዚቃ የለም።',
                        style: TextStyle(color: kSpotifyGrey),
                      ),
                    ),
                  )
                else
                  ...activeList.map((t) => _buildTrackRow(t, activeList)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterPill(String label) {
    final active = _homeFilter == label;
    return GestureDetector(
      onTap: () => setState(() => _homeFilter = label),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
        decoration: BoxDecoration(
          color: active ? kSpotifyGreen : const Color(0xFF2A2A2A),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.black : Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  // ==================== SEARCH TAB ====================
  Widget _buildSearchTab() {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
        children: [
          const Text(
            'Search',
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
            ),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: _runSearch,
              decoration: InputDecoration(
                hintText: 'What do you want to listen to?',
                hintStyle: const TextStyle(
                  color: Color(0xFF535353),
                  fontWeight: FontWeight.w600,
                ),
                prefixIcon: const Icon(Icons.search, color: Colors.black),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: Colors.black),
                        onPressed: () {
                          _searchController.clear();
                          _runSearch('');
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 20),
          if (_searching)
            const Padding(
              padding: EdgeInsets.only(top: 60),
              child: Center(
                child: CircularProgressIndicator(color: kSpotifyGreen),
              ),
            )
          else if (_searchResults.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Top Results',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                TextButton(
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchResults = []);
                  },
                  child: const Text('Clear',
                      style: TextStyle(color: kSpotifyGrey)),
                ),
              ],
            ),
            ..._searchResults.map((t) => _buildTrackRow(t, _searchResults)),
          ] else ...[
            const Text(
              'Browse all',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _browseGenres.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.75,
              ),
              itemBuilder: (context, i) {
                final genre = _browseGenres[i];
                return InkWell(
                  onTap: () {
                    _searchController.text = genre['title'];
                    _runSearch(genre['title']);
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    decoration: BoxDecoration(
                      color: genre['color'] as Color,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            genre['title'],
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        Positioned(
                          right: -12,
                          bottom: -8,
                          child: Transform.rotate(
                            angle: 0.42,
                            child: Container(
                              width: 62,
                              height: 62,
                              decoration: BoxDecoration(
                                color: const Color(0x40000000),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(
                                Icons.music_note,
                                color: Colors.white70,
                                size: 32,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  // ==================== LIBRARY TAB (OFFLINE & LIKED) ====================
  Widget _buildLibraryTab() {
    return SafeArea(
      child: ValueListenableBuilder<List<Track>>(
        valueListenable: _likedTracks,
        builder: (context, likedList, _) {
          final isDownloads = _libraryFilter == 'Downloads';
          final shownList = isDownloads ? _downloads : likedList;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
            children: [
              Row(
                children: [
                  const CircleAvatar(
                    radius: 17,
                    backgroundColor: Colors.black,
                    child: Text(
                      'N',
                      style: TextStyle(
                        color: kSpotifyGreen,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Text(
                    'Your Library',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: kSpotifyGreen,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '${_downloads.length} Offline',
                      style: const TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Iconic Spotify Liked Songs Banner Card
              InkWell(
                onTap: () => setState(() => _libraryFilter = 'Liked'),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: kSpotifySurface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF450AF5), Color(0xFFC4EFD9)],
                          ),
                        ),
                        child: const Icon(Icons.favorite,
                            color: Colors.white, size: 28),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Liked Songs',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                const Icon(Icons.push_pin,
                                    size: 14, color: kSpotifyGreen),
                                const SizedBox(width: 4),
                                Text(
                                  'Playlist • ${likedList.length} songs',
                                  style: const TextStyle(
                                      color: kSpotifyGrey, fontSize: 13),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (likedList.isNotEmpty)
                        IconButton(
                          icon: const Icon(Icons.play_circle_fill,
                              color: kSpotifyGreen, size: 38),
                          onPressed: () =>
                              _playTrack(likedList.first, likedList),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // Filter Chips
              Row(
                children: [
                  _libraryPill('Downloads (${_downloads.length})', 'Downloads'),
                  const SizedBox(width: 8),
                  _libraryPill('Liked (${likedList.length})', 'Liked'),
                ],
              ),
              const SizedBox(height: 14),
              if (shownList.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 70),
                  child: Column(
                    children: [
                      Icon(
                        isDownloads
                            ? Icons.download_for_offline_outlined
                            : Icons.favorite_border,
                        size: 58,
                        color: kSpotifyGrey,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        isDownloads
                            ? 'ገና የወረደ ሙዚቃ የለም'
                            : 'ገና የወደድከው ሙዚቃ የለም',
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                )
              else
                ...shownList.map(
                  (t) =>
                      _buildTrackRow(t, shownList, allowDelete: isDownloads),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _libraryPill(String label, String keyVal) {
    final active = _libraryFilter == keyVal;
    return GestureDetector(
      onTap: () => setState(() => _libraryFilter = keyVal),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? kSpotifyGreen : kSpotifyCard,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.black : Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  // ==================== SHARED TRACK ROW ====================
  Widget _buildTrackRow(Track track, List<Track> queue,
      {bool allowDelete = false}) {
    final resolved = _resolveTrack(track);
    return ValueListenableBuilder<Track?>(
      valueListenable: _currentTrack,
      builder: (context, activeTrack, _) {
        final isPlayingThis = activeTrack?.id == resolved.id;
        return InkWell(
          onTap: () => _playTrack(resolved, queue),
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                _artworkBox(resolved.artworkUrl, size: 52, radius: 4),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        resolved.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: isPlayingThis ? kSpotifyGreen : Colors.white,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          if (resolved.isDownloaded) ...[
                            const Icon(Icons.arrow_circle_down,
                                size: 15, color: kSpotifyGreen),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              resolved.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: kSpotifyGrey,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                // Download Progress / Button
                ValueListenableBuilder>(
                  valueListenable: _downloadProgress,
                  builder: (context, progressMap, _) {
                    final prog = progressMap[resolved.id];
                    if (prog != null) {
                      return SizedBox(
                        width: 34,
                        height: 34,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CircularProgressIndicator(
                              value: prog,
                              strokeWidth: 2.5,
                              color: kSpotifyGreen,
                            ),
                            Text(
                              '${(prog * 100).toInt()}%',
                              style: const TextStyle(fontSize: 9),
                            ),
                          ],
                        ),
                      );
                    }
                    if (allowDelete && resolved.isDownloaded) {
                      return IconButton(
                        icon: const Icon(Icons.delete_outline,
                            color: kSpotifyGrey),
                        onPressed: () => _handleDeleteDownload(resolved),
                      );
                    }
                    return IconButton(
                      icon: Icon(
                        resolved.isDownloaded
                            ? Icons.check_circle
                            : Icons.arrow_circle_down_outlined,
                        color: resolved.isDownloaded
                            ? kSpotifyGreen
                            : kSpotifyGrey,
                      ),
                      onPressed: () => _handleDownload(resolved),
                    );
                  },
                ),
                // More menu (Add to Queue / Like)
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert,
                      color: kSpotifyGrey, size: 20),
                  color: kSpotifyCard,
                  onSelected: (val) {
                    if (val == 'queue') _addToQueue(resolved);
                    if (val == 'like') _toggleLike(resolved);
                    if (val == 'download') _handleDownload(resolved);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'queue',
                      child: Row(
                        children: [
                          Icon(Icons.queue_music, size: 20),
                          SizedBox(width: 10),
                          Text('Add to Queue'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'like',
                      child: Row(
                        children: [
                          Icon(
                            _isLiked(resolved.id)
                                ? Icons.favorite
                                : Icons.favorite_border,
                            size: 20,
                            color: _isLiked(resolved.id)
                                ? kSpotifyGreen
                                : Colors.white,
                          ),
                          const SizedBox(width: 10),
                          Text(_isLiked(resolved.id)
                              ? 'Remove from Liked'
                              : 'Add to Liked Songs'),
                        ],
                      ),
                    ),
                    if (!resolved.isDownloaded)
                      const PopupMenuItem(
                        value: 'download',
                        child: Row(
                          children: [
                            Icon(Icons.download, size: 20),
                            SizedBox(width: 10),
                            Text('Download Offline'),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ==================== FLOATING MINI-PLAYER ====================
  Widget _buildMiniPlayer(Track track) {
    return GestureDetector(
      onTap: _openFullPlayer,
      child: Container(
        decoration: BoxDecoration(
          color: kSpotifyMiniBg,
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [
            BoxShadow(
              color: Color(0x88000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 6, 8),
              child: Row(
                children: [
                  _artworkBox(track.artworkUrl, size: 42, radius: 5),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: kSpotifyGrey,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<List<Track>>(
                    valueListenable: _likedTracks,
                    builder: (context, _, __) {
                      final liked = _isLiked(track.id);
                      return IconButton(
                        icon: Icon(
                          liked ? Icons.favorite : Icons.favorite_border,
                          color: liked ? kSpotifyGreen : Colors.white,
                          size: 22,
                        ),
                        onPressed: () => _toggleLike(track),
                      );
                    },
                  ),
                  StreamBuilder<PlayerState>(
                    stream: _player.playerStateStream,
                    builder: (context, snap) {
                      final playing = snap.data?.playing ?? false;
                      final loading = snap.data?.processingState ==
                              ProcessingState.loading ||
                          snap.data?.processingState ==
                              ProcessingState.buffering;
                      if (loading) {
                        return const Padding(
                          padding: EdgeInsets.all(10),
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                        );
                      }
                      return IconButton(
                        icon: Icon(
                          playing ? Icons.pause : Icons.play_arrow,
                          color: Colors.white,
                          size: 28,
                        ),
                        onPressed: () =>
                            playing ? _player.pause() : _player.play(),
                      );
                    },
                  ),
                ],
              ),
            ),
            StreamBuilder<Duration>(
              stream: _player.positionStream,
              builder: (context, posSnap) {
                final pos = posSnap.data ?? Duration.zero;
                final total = _player.duration ?? const Duration(seconds: 1);
                final ratio = total.inMilliseconds > 0
                    ? (pos.inMilliseconds / total.inMilliseconds)
                        .clamp(0.0, 1.0)
                    : 0.0;
                return LinearProgressIndicator(
                  value: ratio,
                  minHeight: 2.2,
                  backgroundColor: const Color(0x33FFFFFF),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  // ==================== FULL-SCREEN PLAYER + LYRICS CARD ====================
  void _openFullPlayer() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return ValueListenableBuilder<Track?>(
          valueListenable: _currentTrack,
          builder: (context, track, _) {
            if (track == null) return const SizedBox.shrink();
            final resolved = _resolveTrack(track);
            final size = MediaQuery.of(context).size;
            final artSize = math.min(size.width * 0.82, size.height * 0.40);

            return Container(
              height: size.height,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF3E2A25), Color(0xFF1E1615), kSpotifyBg],
                ),
              ),
              child: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      // Top Header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.keyboard_arrow_down,
                                size: 32, color: Colors.white),
                            onPressed: () => Navigator.pop(context),
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                Text(
                                  resolved.isDownloaded
                                      ? 'PLAYING OFFLINE (PREMIUM)'
                                      : 'PLAYING FROM PREMIUM',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    letterSpacing: 1.1,
                                    color: Colors.white70,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  resolved.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              resolved.isDownloaded
                                  ? Icons.check_circle
                                  : Icons.arrow_circle_down_outlined,
                              color: resolved.isDownloaded
                                  ? kSpotifyGreen
                                  : Colors.white,
                            ),
                            onPressed: () => _handleDownload(resolved),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      // Album Art
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x99000000),
                              blurRadius: 24,
                              offset: Offset(0, 12),
                            ),
                          ],
                        ),
                        child: _artworkBox(
                          resolved.artworkUrl,
                          size: artSize,
                          radius: 10,
                        ),
                      ),
                      const SizedBox(height: 28),
                      // Title + Artist + Persistent Like
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  resolved.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  resolved.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: kSpotifyGrey,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ValueListenableBuilder<List<Track>>(
                            valueListenable: _likedTracks,
                            builder: (context, _, __) {
                              final liked = _isLiked(resolved.id);
                              return IconButton(
                                icon: Icon(
                                  liked
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                  color: liked ? kSpotifyGreen : Colors.white,
                                  size: 28,
                                ),
                                onPressed: () => _toggleLike(resolved),
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      // Seek Bar
                      StreamBuilder<Duration>(
                        stream: _player.positionStream,
                        builder: (context, posSnap) {
                          final pos = posSnap.data ?? Duration.zero;
                          final total = _player.duration ?? Duration.zero;
                          final maxMs = total.inMilliseconds > 0
                              ? total.inMilliseconds.toDouble()
                              : 1.0;
                          final curMs =
                              pos.inMilliseconds.toDouble().clamp(0.0, maxMs);
                          return Column(
                            children: [
                              Slider(
                                value: curMs,
                                max: maxMs,
                                onChanged: (v) => _player
                                    .seek(Duration(milliseconds: v.toInt())),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(_formatDuration(pos),
                                        style: const TextStyle(
                                            color: kSpotifyGrey, fontSize: 12)),
                                    Text(_formatDuration(total),
                                        style: const TextStyle(
                                            color: kSpotifyGrey, fontSize: 12)),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      // Playback Controls (Shuffle, Prev, Play, Next, Repeat)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          StreamBuilder<bool>(
                            stream: _player.shuffleModeEnabledStream,
                            builder: (context, snap) {
                              final enabled = snap.data ?? false;
                              return IconButton(
                                icon: Icon(
                                  Icons.shuffle,
                                  color:
                                      enabled ? kSpotifyGreen : kSpotifyGrey,
                                  size: 24,
                                ),
                                onPressed: () async {
                                  if (!enabled) {
                                    await _player.shuffle();
                                  }
                                  await _player
                                      .setShuffleModeEnabled(!enabled);
                                },
                              );
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.skip_previous,
                                color: Colors.white, size: 38),
                            onPressed: _playPrevious,
                          ),
                          StreamBuilder<PlayerState>(
                            stream: _player.playerStateStream,
                            builder: (context, snap) {
                              final playing = snap.data?.playing ?? false;
                              return GestureDetector(
                                onTap: () =>
                                    playing ? _player.pause() : _player.play(),
                                child: Container(
                                  width: 66,
                                  height: 66,
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    playing ? Icons.pause : Icons.play_arrow,
                                    color: Colors.black,
                                    size: 38,
                                  ),
                                ),
                              );
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.skip_next,
                                color: Colors.white, size: 38),
                            onPressed: _playNext,
                          ),
                          StreamBuilder<LoopMode>(
                            stream: _player.loopModeStream,
                            builder: (context, snap) {
                              final mode = snap.data ?? LoopMode.off;
                              return IconButton(
                                icon: Icon(
                                  mode == LoopMode.one
                                      ? Icons.repeat_one
                                      : Icons.repeat,
                                  color: mode == LoopMode.off
                                      ? kSpotifyGrey
                                      : kSpotifyGreen,
                                  size: 24,
                                ),
                                onPressed: () async {
                                  final next = mode == LoopMode.off
                                      ? LoopMode.all
                                      : mode == LoopMode.all
                                          ? LoopMode.one
                                          : LoopMode.off;
                                  await _player.setLoopMode(next);
                                },
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      // Premium Extra Controls Row (Speed, Sleep Timer, Queue)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          ValueListenableBuilder<double>(
                            valueListenable: _playbackSpeed,
                            builder: (context, speed, _) {
                              return TextButton.icon(
                                onPressed: () async {
                                  const speeds = [0.75, 1.0, 1.25, 1.5];
                                  final nextIdx =
                                      (speeds.indexOf(speed) + 1) %
                                          speeds.length;
                                  final nextSpeed = speeds[nextIdx];
                                  _playbackSpeed.value = nextSpeed;
                                  await _player.setSpeed(nextSpeed);
                                },
                                icon: const Icon(Icons.speed,
                                    size: 18, color: kSpotifyGrey),
                                label: Text(
                                  '${speed}x',
                                  style: TextStyle(
                                    color: speed == 1.0
                                        ? kSpotifyGrey
                                        : kSpotifyGreen,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              );
                            },
                          ),
                          ValueListenableBuilder<int>(
                            valueListenable: _sleepSecondsLeft,
                            builder: (context, secs, _) {
                              final active = secs > 0;
                              final mins = (secs / 60).ceil();
                              return TextButton.icon(
                                onPressed: _openSleepTimerSheet,
                                icon: Icon(
                                  Icons.bedtime_outlined,
                                  size: 18,
                                  color:
                                      active ? kSpotifyGreen : kSpotifyGrey,
                                ),
                                label: Text(
                                  active ? '${mins}m' : 'Timer',
                                  style: TextStyle(
                                    color:
                                        active ? kSpotifyGreen : kSpotifyGrey,
                                  ),
                                ),
                              );
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.queue_music,
                                color: Colors.white, size: 24),
                            onPressed: _openQueueSheet,
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      // ==================== SPOTIFY LYRICS CARD ====================
                      _buildLyricsCard(resolved),
                      const SizedBox(height: 36),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildLyricsCard(Track track) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: kLyricsCardColor,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Lyrics',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              GestureDetector(
                onTap: () => _openFullLyricsSheet(track),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0x4D000000),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Row(
                    children: [
                      Text(
                        'MORE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(Icons.open_in_full, size: 13, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ValueListenableBuilder<bool>(
            valueListenable: _loadingLyrics,
            builder: (context, loading, _) {
              if (loading) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  ),
                );
              }
              return ValueListenableBuilder<LyricsResult>(
                valueListenable: _currentLyrics,
                builder: (context, lyrics, _) {
                  if (lyrics.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'ለዚህ ሙዚቃ የተመዘገበ ግጥም (Lyrics) አልተገኘም።',
                        style: TextStyle(
                          color: Color(0xCCFFFFFF),
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    );
                  }

                  if (lyrics.hasSynced) {
                    return StreamBuilder<Duration>(
                      stream: _player.positionStream,
                      builder: (context, posSnap) {
                        final pos = posSnap.data ?? Duration.zero;
                        final activeIdx =
                            _findActiveLyricIndex(lyrics.synced, pos);
                        final start = math.max(0, activeIdx - 1);
                        final end =
                            math.min(lyrics.synced.length, start + 6);
                        final preview = lyrics.synced.sublist(start, end);

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: List.generate(preview.length, (i) {
                            final realIdx = start + i;
                            final line = preview[i];
                            final isCurrent = realIdx == activeIdx;
                            final isPast = realIdx < activeIdx;
                            return GestureDetector(
                              onTap: () => _player.seek(line.timestamp),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 5),
                                child: Text(
                                  line.text,
                                  style: TextStyle(
                                    fontSize: isCurrent ? 21 : 18,
                                    fontWeight: FontWeight.bold,
                                    height: 1.3,
                                    color: isCurrent
                                        ? Colors.white
                                        : isPast
                                            ? const Color(0xAAFFFFFF)
                                            : const Color(0x80000000),
                                  ),
                                ),
                              ),
                            );
                          }),
                        );
                      },
                    );
                  }

                  // Plain Lyrics Preview
                  final plainLines = lyrics.plain
                      .split('\n')
                      .where((l) => l.trim().isNotEmpty)
                      .take(6)
                      .toList();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: plainLines
                        .map(
                          (l) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              l,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }

  // ==================== FULL-SCREEN LYRICS MODAL ====================
  void _openFullLyricsSheet(Track track) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: kLyricsCardColor,
      builder: (context) {
        final size = MediaQuery.of(context).size;
        return SizedBox(
          height: size.height,
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.keyboard_arrow_down,
                            color: Colors.white, size: 30),
                        onPressed: () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xCCFFFFFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                ),
                Expanded(
                  child: ValueListenableBuilder<LyricsResult>(
                    valueListenable: _currentLyrics,
                    builder: (context, lyrics, _) {
                      if (lyrics.isEmpty) {
                        return const Center(
                          child: Text(
                            'ለዚህ ሙዚቃ ግጥም አልተገኘም።',
                            style: TextStyle(color: Colors.white, fontSize: 16),
                          ),
                        );
                      }
                      if (lyrics.hasSynced) {
                        return StreamBuilder<Duration>(
                          stream: _player.positionStream,
                          builder: (context, posSnap) {
                            final pos = posSnap.data ?? Duration.zero;
                            final activeIdx =
                                _findActiveLyricIndex(lyrics.synced, pos);
                            return ListView.builder(
                              padding: const EdgeInsets.fromLTRB(24, 16, 24, 40),
                              itemCount: lyrics.synced.length,
                              itemBuilder: (context, i) {
                                final line = lyrics.synced[i];
                                final isCurrent = i == activeIdx;
                                final isPast = i < activeIdx;
                                return GestureDetector(
                                  onTap: () => _player.seek(line.timestamp),
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 8),
                                    child: Text(
                                      line.text,
                                      style: TextStyle(
                                        fontSize: isCurrent ? 25 : 21,
                                        fontWeight: FontWeight.bold,
                                        height: 1.35,
                                        color: isCurrent
                                            ? Colors.white
                                            : isPast
                                                ? const Color(0xB3FFFFFF)
                                                : const Color(0x80000000),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        );
                      }
                      return SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          lyrics.plain,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.bold,
                            height: 1.5,
                            color: Colors.white,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ==================== QUEUE & SLEEP TIMER MODALS ====================
  void _openQueueSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: kSpotifySurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Play Queue',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: _queue.length,
                  itemBuilder: (context, i) {
                    final t = _queue[i];
                    final isCurrent = _player.currentIndex == i;
                    return ListTile(
                      leading: _artworkBox(t.artworkUrl, size: 46, radius: 4),
                      title: Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isCurrent ? kSpotifyGreen : Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        t.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: kSpotifyGrey),
                      ),
                      onTap: () {
                        _player.seek(Duration.zero, index: i);
                        _player.play();
                        Navigator.pop(context);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openSleepTimerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: kSpotifySurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        const options = [
          {'label': 'Turn off timer', 'min': 0},
          {'label': '5 minutes', 'min': 5},
          {'label': '15 minutes', 'min': 15},
          {'label': '30 minutes', 'min': 30},
          {'label': '60 minutes', 'min': 60},
        ];
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Sleep Timer',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              ...options.map(
                (o) => ListTile(
                  title: Text(o['label'] as String),
                  onTap: () {
                    _setSleepTimer(o['min'] as int);
                    Navigator.pop(context);
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _artworkBox(String url,
      {required double size, required double radius}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: size,
        height: size,
        color: kSpotifyCard,
        child: url.isNotEmpty
            ? Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.music_note,
                  color: kSpotifyGrey,
                  size: 28,
                ),
              )
            : const Icon(Icons.music_note, color: kSpotifyGrey, size: 28),
      ),
    );
  }
}
