import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Track {
  final String id;
  final String title;
  final String artist;
  final String artworkUrl;
  final int duration;
  final String? localPath;

  Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.artworkUrl,
    required this.duration,
    this.localPath,
  });

  bool get isDownloaded => localPath != null && File(localPath!).existsSync();

  Track copyWith({String? localPath}) {
    return Track(
      id: id,
      title: title,
      artist: artist,
      artworkUrl: artworkUrl,
      duration: duration,
      localPath: localPath ?? this.localPath,
    );
  }

  factory Track.fromJson(Map<String, dynamic> json) {
    final artwork = json['artwork'];
    String image = '';
    if (artwork is Map) {
      image = (artwork['480x480'] ?? artwork['150x150'] ?? '').toString();
    } else if (json['artworkUrl'] is String) {
      image = json['artworkUrl'];
    }
    return Track(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Unknown Track',
      artist: (json['user']?['name'] ?? json['artist'] ?? 'Unknown Artist')
          .toString(),
      artworkUrl: image,
      duration:
          (json['duration'] is num) ? (json['duration'] as num).toInt() : 0,
      localPath: json['localPath']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'artworkUrl': artworkUrl,
        'duration': duration,
        'localPath': localPath,
      };
}

class LyricLine {
  final Duration timestamp;
  final String text;

  const LyricLine({required this.timestamp, required this.text});
}

class LyricsResult {
  final List<LyricLine> synced;
  final String plain;

  const LyricsResult({this.synced = const [], this.plain = ''});

  bool get isEmpty => synced.isEmpty && plain.trim().isEmpty;
  bool get hasSynced => synced.isNotEmpty;
}

class MusicService {
  static const String _appName = 'NatiSpotifyPremium';
  static const String _downloadsKey = 'downloaded_tracks_v1';
  static const String _likedKey = 'liked_tracks_v1';
  String _host = 'https://discoveryprovider.audius.co';
  final Dio _dio = Dio();

  Future<void> initHost() async {
    try {
      final res = await http
          .get(Uri.parse('https://api.audius.co'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final List data = jsonDecode(res.body)['data'] ?? [];
        if (data.isNotEmpty) {
          _host = data.first.toString();
        }
      }
    } catch (_) {}
  }

  Future<List<Track>> getTrendingTracks() async {
    final url = Uri.parse('$_host/v1/tracks/trending?app_name=$_appName');
    final res = await http.get(url).timeout(const Duration(seconds: 12));
    if (res.statusCode == 200) {
      final List data = jsonDecode(res.body)['data'] ?? [];
      return data.map((e) => Track.fromJson(e)).toList();
    }
    throw Exception('Failed to load trending tracks (${res.statusCode})');
  }

  Future<List<Track>> searchTracks(String query) async {
    final encoded = Uri.encodeComponent(query.trim());
    final url =
        Uri.parse('$_host/v1/tracks/search?query=$encoded&app_name=$_appName');
    final res = await http.get(url).timeout(const Duration(seconds: 12));
    if (res.statusCode == 200) {
      final List data = jsonDecode(res.body)['data'] ?? [];
      return data.map((e) => Track.fromJson(e)).toList();
    }
    throw Exception('Search failed (${res.statusCode})');
  }

  String getStreamUrl(String trackId) {
    return '$_host/v1/tracks/$trackId/stream?app_name=$_appName';
  }

  // ==================== SYNCED LYRICS (LRCLIB API) ====================
  Future<LyricsResult> fetchLyrics(Track track) async {
    final cleanTitle = track.title
        .replaceAll(RegExp(r'[\(\[].*?[\)\]]'), '')
        .replaceAll(RegExp(r'feat\.?.*|ft\.?.*', caseSensitive: false), '')
        .trim();

    final queries = [
      '$cleanTitle ${track.artist}'.trim(),
      cleanTitle,
    ];

    for (final q in queries) {
      if (q.isEmpty) continue;
      try {
        final uri = Uri.parse(
          'https://lrclib.net/api/search?q=${Uri.encodeComponent(q)}',
        );
        final res = await http.get(uri, headers: {
          'User-Agent': 'NatiSpotifyApp/2.0',
        }).timeout(const Duration(seconds: 8));

        if (res.statusCode == 200) {
          final List items = jsonDecode(res.body);
          if (items.isEmpty) continue;

          Map<String, dynamic>? bestSynced;
          Map<String, dynamic>? bestPlain;

          for (final raw in items) {
            final item = Map<String, dynamic>.from(raw);
            final synced = (item['syncedLyrics'] ?? '').toString().trim();
            final plain = (item['plainLyrics'] ?? '').toString().trim();
            if (synced.isNotEmpty && bestSynced == null) {
              bestSynced = item;
              break;
            }
            if (plain.isNotEmpty && bestPlain == null) {
              bestPlain = item;
            }
          }

          final chosen = bestSynced ?? bestPlain;
          if (chosen != null) {
            final syncedStr = (chosen['syncedLyrics'] ?? '').toString();
            final plainStr = (chosen['plainLyrics'] ?? '').toString();
            final parsed = _parseLrc(syncedStr);
            return LyricsResult(synced: parsed, plain: plainStr);
          }
        }
      } catch (_) {}
    }
    return const LyricsResult();
  }

  List<LyricLine> _parseLrc(String lrc) {
    if (lrc.trim().isEmpty) return [];
    final regex = RegExp(r'\[(\d+):(\d+)(?:\.(\d+))?\](.*)');
    final List<LyricLine> lines = [];

    for (final rawLine in lrc.split('\n')) {
      final match = regex.firstMatch(rawLine.trim());
      if (match != null) {
        final min = int.tryParse(match.group(1) ?? '0') ?? 0;
        final sec = int.tryParse(match.group(2) ?? '0') ?? 0;
        final fracStr = match.group(3) ?? '0';
        int ms = int.tryParse(fracStr) ?? 0;
        if (fracStr.length == 2) ms *= 10;
        if (fracStr.length == 1) ms *= 100;
        final text = (match.group(4) ?? '').trim();
        if (text.isNotEmpty) {
          lines.add(LyricLine(
            timestamp: Duration(minutes: min, seconds: sec, milliseconds: ms),
            text: text,
          ));
        }
      }
    }
    lines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return lines;
  }

  // ==================== OFFLINE DOWNLOADS ====================
  Future<List<Track>> loadDownloadedTracks() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_downloadsKey);
    if (raw == null || raw.isEmpty) return [];
    final List decoded = jsonDecode(raw);
    return decoded
        .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
        .where((t) => t.isDownloaded)
        .toList();
  }

  Future<void> _saveDownloadedTracks(List<Track> tracks) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(tracks.map((e) => e.toJson()).toList());
    await prefs.setString(_downloadsKey, encoded);
  }

  Future<Track> downloadTrack(
    Track track,
    void Function(double progress) onProgress,
  ) async {
    final dir = await getApplicationDocumentsDirectory();
    final safeId = track.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final savePath = '${dir.path}/track_$safeId.mp3';

    await _dio.download(
      getStreamUrl(track.id),
      savePath,
      onReceiveProgress: (received, total) {
        if (total > 0) {
          onProgress(received / total);
        }
      },
    );

    final updated = track.copyWith(localPath: savePath);
    final existing = await loadDownloadedTracks();
    existing.removeWhere((t) => t.id == updated.id);
    existing.insert(0, updated);
    await _saveDownloadedTracks(existing);
    return updated;
  }

  Future<void> deleteDownload(Track track) async {
    if (track.localPath != null) {
      final file = File(track.localPath!);
      if (file.existsSync()) {
        await file.delete();
      }
    }
    final existing = await loadDownloadedTracks();
    existing.removeWhere((t) => t.id == track.id);
    await _saveDownloadedTracks(existing);
  }

  // ==================== LIKED SONGS (PERSISTENT) ====================
  Future<List<Track>> loadLikedTracks() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_likedKey);
    if (raw == null || raw.isEmpty) return [];
    final List decoded = jsonDecode(raw);
    return decoded
        .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<Track>> toggleLikedTrack(Track track) async {
    final existing = await loadLikedTracks();
    final exists = existing.any((t) => t.id == track.id);
    if (exists) {
      existing.removeWhere((t) => t.id == track.id);
    } else {
      existing.insert(0, track);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _likedKey,
      jsonEncode(existing.map((e) => e.toJson()).toList()),
    );
    return existing;
  }
}
