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
      duration: (json['duration'] is num) ? (json['duration'] as num).toInt() : 0,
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

class MusicService {
  static const String _appName = 'NatiMusicPlayer';
  static const String _storageKey = 'downloaded_tracks_v1';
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

  Future<List<Track>> loadDownloadedTracks() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    final List decoded = jsonDecode(raw);
    final tracks = decoded
        .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
        .where((t) => t.isDownloaded)
        .toList();
    return tracks;
  }

  Future<void> _saveDownloadedTracks(List<Track> tracks) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(tracks.map((e) => e.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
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
}
