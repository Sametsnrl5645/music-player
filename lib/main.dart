import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:video_player/video_player.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:permission_handler/permission_handler.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => LunaState(),
      child: const LunaApp(),
    ),
  );
}

// ============================================================
// MODELLER & TEMA PALETLERİ
// ============================================================

enum RepeatMode { none, one, all }

enum LunaThemePreset {
  neonCyber('Luna Neon', Color(0xFF0A0B14), Color(0xFF141729), Color(0xFF00F5D4), Color(0xFFFF2A85)),
  midnightGold('Sabrihoş Gold', Color(0xFF0D0B0E), Color(0xFF1C1722), Color(0xFFFFB703), Color(0xFFFB8500)),
  deepOcean('Afro Deep', Color(0xFF06111C), Color(0xFF0E2236), Color(0xFF38BDF8), Color(0xFF818CF8)),
  emeraldPulse('Jarvis Matrix', Color(0xFF07120E), Color(0xFF10241C), Color(0xFF10B981), Color(0xFFA3E635)),
  crimsonNight('Gece İstanbul', Color(0xFF14070B), Color(0xFF260E16), Color(0xFFF43F5E), Color(0xFFC084FC));

  final String label;
  final Color bg;
  final Color card;
  final Color primary;
  final Color secondary;
  const LunaThemePreset(this.label, this.bg, this.card, this.primary, this.secondary);
}

class Song {
  final int? id;
  final String path;
  final String name;
  final String? artist;
  final String? album;
  final String? genre;
  final String? albumArtPath;
  final String? lyrics;
  final String? moodTag;
  final int? duration;
  final int playCount;
  final String? lastPlayed;
  final bool isFavorite;
  final String addedAt;

  Song({
    this.id,
    required this.path,
    required this.name,
    this.artist,
    this.album,
    this.genre,
    this.albumArtPath,
    this.lyrics,
    this.moodTag,
    this.duration,
    this.playCount = 0,
    this.lastPlayed,
    this.isFavorite = false,
    required this.addedAt,
  });

  bool get isVideo {
    final ext = p.extension(path).toLowerCase();
    return ext == '.mp4' || ext == '.mkv' || ext == '.webm' || ext == '.mov' || ext == '.avi';
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'path': path,
        'name': name,
        'artist': artist,
        'album': album,
        'genre': genre,
        'albumArtPath': albumArtPath,
        'lyrics': lyrics,
        'moodTag': moodTag,
        'duration': duration,
        'playCount': playCount,
        'lastPlayed': lastPlayed,
        'isFavorite': isFavorite ? 1 : 0,
        'addedAt': addedAt,
      };

  factory Song.fromMap(Map<String, dynamic> m) => Song(
        id: m['id'],
        path: m['path'],
        name: m['name'],
        artist: m['artist'],
        album: m['album'],
        genre: m['genre'],
        albumArtPath: m['albumArtPath'],
        lyrics: m['lyrics'],
        moodTag: m['moodTag'],
        duration: m['duration'],
        playCount: m['playCount'] ?? 0,
        lastPlayed: m['lastPlayed'],
        isFavorite: m['isFavorite'] == 1,
        addedAt: m['addedAt'] ?? DateTime.now().toIso8601String(),
      );

  Song copyWith({
    String? name,
    String? artist,
    String? album,
    String? genre,
    String? albumArtPath,
    String? lyrics,
    String? moodTag,
    int? duration,
    int? playCount,
    String? lastPlayed,
    bool? isFavorite,
  }) {
    return Song(
      id: id,
      path: path,
      name: name ?? this.name,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      genre: genre ?? this.genre,
      albumArtPath: albumArtPath ?? this.albumArtPath,
      lyrics: lyrics ?? this.lyrics,
      moodTag: moodTag ?? this.moodTag,
      duration: duration ?? this.duration,
      playCount: playCount ?? this.playCount,
      lastPlayed: lastPlayed ?? this.lastPlayed,
      isFavorite: isFavorite ?? this.isFavorite,
      addedAt: addedAt,
    );
  }
}

class Playlist {
  final int? id;
  final String name;
  final String createdAt;

  Playlist({this.id, required this.name, required this.createdAt});

  Map<String, dynamic> toMap() => {'id': id, 'name': name, 'createdAt': createdAt};

  factory Playlist.fromMap(Map<String, dynamic> m) => Playlist(
        id: m['id'],
        name: m['name'],
        createdAt: m['createdAt'] ?? DateTime.now().toIso8601String(),
      );
}

// ============================================================
// VERİTABANI
// ============================================================

class DatabaseHelper {
  static Database? _db;

  Future<Database> get db async => _db ??= await _init();

  Future<Database> _init() async {
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'luna.db');
    return await openDatabase(
      dbPath,
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE songs(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            path TEXT NOT NULL,
            name TEXT NOT NULL,
            artist TEXT,
            album TEXT,
            genre TEXT,
            albumArtPath TEXT,
            lyrics TEXT,
            moodTag TEXT,
            duration INTEGER,
            playCount INTEGER DEFAULT 0,
            lastPlayed TEXT,
            isFavorite INTEGER DEFAULT 0,
            addedAt TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE playlists(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            createdAt TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE playlist_songs(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            playlistId INTEGER NOT NULL,
            songId INTEGER NOT NULL,
            position INTEGER NOT NULL,
            FOREIGN KEY(playlistId) REFERENCES playlists(id),
            FOREIGN KEY(songId) REFERENCES songs(id)
          )
        ''');
        await db.execute('''
          CREATE TABLE settings(
            key TEXT PRIMARY KEY,
            value TEXT
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE songs ADD COLUMN genre TEXT');
          await db.execute('ALTER TABLE songs ADD COLUMN albumArtPath TEXT');
        }
        if (oldVersion < 3) {
          await db.execute('ALTER TABLE songs ADD COLUMN lyrics TEXT');
          await db.execute('ALTER TABLE songs ADD COLUMN moodTag TEXT');
        }
      },
    );
  }

  Future<String?> getSetting(String key) async {
    final d = await db;
    final res = await d.query('settings', where: 'key = ?', whereArgs: [key]);
    return res.isNotEmpty ? res.first['value'] as String? : null;
  }

  Future<void> setSetting(String key, String value) async {
    final d = await db;
    await d.insert('settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> insertSong(Song s) async {
    final d = await db;
    return await d.insert('songs', s.toMap());
  }

  Future<List<Song>> getSongs() async {
    final d = await db;
    final list = await d.query('songs', orderBy: 'addedAt DESC');
    return list.map((m) => Song.fromMap(m)).toList();
  }

  Future<Song?> getSongById(int id) async {
    final d = await db;
    final res = await d.query('songs', where: 'id = ?', whereArgs: [id]);
    return res.isNotEmpty ? Song.fromMap(res.first) : null;
  }

  Future<int> updateSong(Song s) async {
    final d = await db;
    return await d.update('songs', s.toMap(), where: 'id = ?', whereArgs: [s.id]);
  }

  Future<int> deleteSong(int id) async {
    final d = await db;
    await d.delete('playlist_songs', where: 'songId = ?', whereArgs: [id]);
    return await d.delete('songs', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> toggleFavorite(int id, bool val) async {
    final d = await db;
    return await d.update('songs', {'isFavorite': val ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<int> incrementPlayCount(int id, String lastPlayed) async {
    final song = await getSongById(id);
    if (song == null) return 0;
    return await updateSong(
        song.copyWith(playCount: song.playCount + 1, lastPlayed: lastPlayed));
  }

  Future<int> insertPlaylist(Playlist p) async {
    final d = await db;
    return await d.insert('playlists', p.toMap());
  }

  Future<List<Playlist>> getPlaylists() async {
    final d = await db;
    final list = await d.query('playlists', orderBy: 'createdAt DESC');
    return list.map((m) => Playlist.fromMap(m)).toList();
  }

  Future<int> deletePlaylist(int id) async {
    final d = await db;
    await d.delete('playlist_songs', where: 'playlistId = ?', whereArgs: [id]);
    return await d.delete('playlists', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> addSongToPlaylist(int playlistId, int songId, int position) async {
    final d = await db;
    return await d.insert('playlist_songs', {
      'playlistId': playlistId,
      'songId': songId,
      'position': position,
    });
  }

  Future<List<Song>> getPlaylistSongs(int playlistId) async {
    final d = await db;
    final list = await d.rawQuery('''
      SELECT s.* FROM songs s
      JOIN playlist_songs ps ON s.id = ps.songId
      WHERE ps.playlistId = ?
      ORDER BY ps.position
    ''', [playlistId]);
    return list.map((m) => Song.fromMap(m)).toList();
  }

  Future<int> removeSongFromPlaylist(int playlistId, int songId) async {
    final d = await db;
    return await d.delete('playlist_songs',
        where: 'playlistId = ? AND songId = ?', whereArgs: [playlistId, songId]);
  }
}

// ============================================================
// UYGULAMA DURUMU
// ============================================================

class LunaState extends ChangeNotifier {
  final DatabaseHelper _db = DatabaseHelper();
  final AudioPlayer _player = AudioPlayer();
  VideoPlayerController? _videoController;
  final stt.SpeechToText _speech = stt.SpeechToText();

  List<Song> _library = [];
  List<Playlist> _playlists = [];
  List<Song> _queue = [];
  int? _currentIndex;
  bool _isPlaying = false;
  RepeatMode _repeatMode = RepeatMode.all;
  bool _isShuffle = false;
  double _volume = 0.8;
  double _speed = 1.0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  Timer? _sleepTimer;
  int _sleepSecondsLeft = 0;
  LunaThemePreset _themePreset = LunaThemePreset.neonCyber;
  String _searchQuery = '';
  String _selectedFilter = 'Tümü';
  String _sortBy = 'newest';

  Duration? _loopStart;
  Duration? _loopEnd;
  String _soundProfile = 'Standart';

  bool _isListening = false;
  String _lastVoiceText = '';
  String _lunaIslandMessage = 'Luna : MyIsland Hazır ✨';
  Timer? _islandTimer;

  int _sessionSeconds = 0;
  Timer? _sessionTimer;

  List<Song> get library => _library;
  List<Playlist> get playlists => _playlists;
  List<Song> get queue => _queue;
  int? get currentIndex => _currentIndex;
  Song? get currentSong =>
      _currentIndex != null && _currentIndex! >= 0 && _currentIndex! < _queue.length
          ? _queue[_currentIndex!]
          : null;
  bool get isPlaying => _isPlaying;
  RepeatMode get repeatMode => _repeatMode;
  bool get isShuffle => _isShuffle;
  double get volume => _volume;
  double get speed => _speed;
  Duration get position => _position;
  Duration get duration => _duration;
  int get sleepSecondsLeft => _sleepSecondsLeft;
  LunaThemePreset get themePreset => _themePreset;
  String get searchQuery => _searchQuery;
  String get selectedFilter => _selectedFilter;
  String get sortBy => _sortBy;
  Duration? get loopStart => _loopStart;
  Duration? get loopEnd => _loopEnd;
  String get soundProfile => _soundProfile;
  bool get isListening => _isListening;
  String get lastVoiceText => _lastVoiceText;
  String get lunaIslandMessage => _lunaIslandMessage;
  int get sessionSeconds => _sessionSeconds;
  VideoPlayerController? get videoController => _videoController;

  List<Song> get filteredLibrary {
    Iterable<Song> items = _library;
    if (_selectedFilter == 'Favoriler') {
      items = items.where((s) => s.isFavorite);
    } else if (_selectedFilter == 'Klipler') {
      items = items.where((s) => s.isVideo);
    } else if (_selectedFilter != 'Tümü') {
      items = items.where((s) =>
          (s.genre?.toLowerCase() == _selectedFilter.toLowerCase()) ||
          (s.moodTag?.toLowerCase() == _selectedFilter.toLowerCase()));
    }

    if (_searchQuery.trim().isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      items = items.where((s) =>
          s.name.toLowerCase().contains(q) ||
          (s.artist?.toLowerCase().contains(q) ?? false) ||
          (s.album?.toLowerCase().contains(q) ?? false) ||
          (s.genre?.toLowerCase().contains(q) ?? false));
    }

    final list = items.toList();
    switch (_sortBy) {
      case 'mostPlayed':
        list.sort((a, b) => b.playCount.compareTo(a.playCount));
        break;
      case 'name':
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        break;
      case 'duration':
        list.sort((a, b) => (b.duration ?? 0).compareTo(a.duration ?? 0));
        break;
      default:
        break;
    }
    return list;
  }

  LunaState() {
    _initPlayer();
    _loadAll();
    _startSessionCounter();
  }

  void _startSessionCounter() {
    _sessionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_isPlaying) {
        _sessionSeconds++;
        if (_sessionSeconds % 60 == 0) {
          notifyListeners();
        }
      }
    });
  }

  void showIslandNotice(String msg, {int seconds = 4}) {
    _lunaIslandMessage = msg;
    _islandTimer?.cancel();
    notifyListeners();
    _islandTimer = Timer(Duration(seconds: seconds), () {
      if (currentSong != null && _isPlaying) {
        _lunaIslandMessage = '♪ ${currentSong!.name}';
      } else {
        _lunaIslandMessage = 'Luna : MyIsland ✨';
      }
      notifyListeners();
    });
  }

  Future<void> _initPlayer() async {
    _player.onPlayerStateChanged.listen((state) {
      _isPlaying = state == PlayerState.playing;
      notifyListeners();
    });

    _player.onPositionChanged.listen((p) {
      _position = p;
      if (_loopStart != null && _loopEnd != null && _loopEnd! > _loopStart!) {
        if (_position >= _loopEnd!) {
          seek(_loopStart!);
        }
      }
      notifyListeners();
    });

    _player.onDurationChanged.listen((d) {
      _duration = d;
      notifyListeners();
    });

    _player.onPlayerComplete.listen((_) {
      if (_repeatMode == RepeatMode.one) {
        _player.seek(Duration.zero);
        _player.resume();
      } else {
        next();
      }
    });

    await _player.setVolume(_volume);
    await _player.setPlaybackRate(_speed);
  }

  Future<void> _loadAll() async {
    _library = await _db.getSongs();
    _playlists = await _db.getPlaylists();
    if (_queue.isEmpty && _library.isNotEmpty) {
      _queue = List.of(_library);
    }
    final themeIdx = int.tryParse(await _db.getSetting('themePreset') ?? '0') ?? 0;
    if (themeIdx >= 0 && themeIdx < LunaThemePreset.values.length) {
      _themePreset = LunaThemePreset.values[themeIdx];
    }
    final vol = await _db.getSetting('volume');
    if (vol != null) _volume = double.tryParse(vol) ?? 0.8;
    await _player.setVolume(_volume);
    notifyListeners();
  }

  void setThemePreset(LunaThemePreset preset) {
    _themePreset = preset;
    _db.setSetting('themePreset', preset.index.toString());
    showIslandNotice('Tema: ${preset.label} 🎨');
    notifyListeners();
  }

  void setSearchQuery(String q) {
    _searchQuery = q;
    notifyListeners();
  }

  void setFilter(String f) {
    _selectedFilter = f;
    notifyListeners();
  }

  void setSortBy(String s) {
    _sortBy = s;
    notifyListeners();
  }

  Future<void> playQueue(List<Song> queue, {int index = 0}) async {
    if (queue.isEmpty) return;
    _queue = List.of(queue);
    _currentIndex = index.clamp(0, _queue.length - 1);
    clearABLoop(silent: true);
    await _playCurrent();
  }

  Future<void> _disposeVideo() async {
    if (_videoController != null) {
      await _videoController!.pause();
      await _videoController!.dispose();
      _videoController = null;
    }
  }

  Future<void> _playCurrent() async {
    if (_currentIndex == null || _currentIndex! < 0 || _currentIndex! >= _queue.length) {
      return;
    }
    final song = _queue[_currentIndex!];
    final file = File(song.path);
    if (!await file.exists()) {
      showIslandNotice('Dosya bulunamadı: ${song.name} ⚠️');
      return;
    }

    await _player.stop();
    await _disposeVideo();
    _position = Duration.zero;
    _duration = Duration.zero;

    if (song.isVideo) {
      final vc = VideoPlayerController.file(file);
      await vc.initialize();
      await vc.setVolume(_volume);
      await vc.setPlaybackSpeed(_speed);
      await vc.setLooping(_repeatMode == RepeatMode.one);
      vc.addListener(() {
        if (!vc.value.isInitialized) return;
        _position = vc.value.position;
        _duration = vc.value.duration;
        _isPlaying = vc.value.isPlaying;
        if (_loopStart != null && _loopEnd != null && _position >= _loopEnd!) {
          vc.seekTo(_loopStart!);
        }
        if (vc.value.position >= vc.value.duration &&
            vc.value.duration > Duration.zero &&
            !vc.value.isPlaying &&
            _repeatMode != RepeatMode.one) {
          next();
        }
        notifyListeners();
      });
      await vc.play();
      _videoController = vc;
      _isPlaying = true;
    } else {
      await _player.play(DeviceFileSource(song.path));
      await _player.setVolume(_volume);
      await _player.setPlaybackRate(_speed);
      _isPlaying = true;
    }

    if (song.id != null) {
      await _db.incrementPlayCount(song.id!, DateTime.now().toIso8601String());
      final libIdx = _library.indexWhere((s) => s.id == song.id);
      if (libIdx != -1) {
        _library[libIdx] = _library[libIdx].copyWith(
          playCount: _library[libIdx].playCount + 1,
          lastPlayed: DateTime.now().toIso8601String(),
        );
      }
    }

    showIslandNotice('♪ ${song.name}');
    notifyListeners();
  }

  Future<void> togglePlayPause() async {
    if (currentSong == null) {
      if (_library.isNotEmpty) {
        await playQueue(_library, index: 0);
      }
      return;
    }
    if (_videoController != null && _videoController!.value.isInitialized) {
      if (_isPlaying) {
        await _videoController!.pause();
      } else {
        await _videoController!.play();
      }
      _isPlaying = !_isPlaying;
    } else {
      if (_isPlaying) {
        await _player.pause();
      } else {
        await _player.resume();
      }
      _isPlaying = !_isPlaying;
    }
    notifyListeners();
  }

  Future<void> seek(Duration pos) async {
    if (_videoController != null && _videoController!.value.isInitialized) {
      await _videoController!.seekTo(pos);
    } else {
      await _player.seek(pos);
    }
    _position = pos;
    notifyListeners();
  }

  Future<void> seekRelative(int seconds) async {
    final target = _position + Duration(seconds: seconds);
    final clamped = target < Duration.zero
        ? Duration.zero
        : (_duration > Duration.zero && target > _duration ? _duration : target);
    await seek(clamped);
    showIslandNotice(seconds > 0 ? '+${seconds}sn İleri ⏩' : '${seconds}sn Geri ⏪', seconds: 2);
  }

  Future<void> next() async {
    if (_queue.isEmpty) return;
    int nextIdx;
    if (_isShuffle && _queue.length > 1) {
      final rnd = math.Random();
      nextIdx = rnd.nextInt(_queue.length);
      while (nextIdx == _currentIndex) {
        nextIdx = rnd.nextInt(_queue.length);
      }
    } else {
      nextIdx = (_currentIndex ?? -1) + 1;
      if (nextIdx >= _queue.length) {
        if (_repeatMode == RepeatMode.all) {
          nextIdx = 0;
        } else {
          _isPlaying = false;
          notifyListeners();
          return;
        }
      }
    }
    _currentIndex = nextIdx;
    clearABLoop(silent: true);
    await _playCurrent();
  }

  Future<void> previous() async {
    if (_currentIndex == null) return;
    if (_position.inSeconds > 3) {
      await seek(Duration.zero);
    } else {
      int prev = _currentIndex! - 1;
      if (prev < 0) {
        if (_repeatMode == RepeatMode.all) {
          prev = _queue.length - 1;
        } else {
          await seek(Duration.zero);
          return;
        }
      }
      _currentIndex = prev;
      clearABLoop(silent: true);
      await _playCurrent();
    }
  }

  void cycleRepeat() {
    _repeatMode = RepeatMode.values[(_repeatMode.index + 1) % RepeatMode.values.length];
    if (_videoController != null) {
      _videoController!.setLooping(_repeatMode == RepeatMode.one);
    }
    final labels = ['Tekrar Kapalı', 'Tek Parça Tekrar 🔂', 'Liste Tekrar 🔁'];
    showIslandNotice(labels[_repeatMode.index], seconds: 2);
    notifyListeners();
  }

  void toggleShuffle() {
    _isShuffle = !_isShuffle;
    showIslandNotice(_isShuffle ? 'Karışık Çalma Açık 🔀' : 'Sıralı Çalma ➡️', seconds: 2);
    notifyListeners();
  }

  void setVolume(double v) {
    _volume = v.clamp(0.0, 1.0);
    _player.setVolume(_volume);
    _videoController?.setVolume(_volume);
    _db.setSetting('volume', _volume.toString());
    notifyListeners();
  }

  void setSpeed(double v) {
    _speed = v.clamp(0.5, 2.0);
    _player.setPlaybackRate(_speed);
    _videoController?.setPlaybackSpeed(_speed);
    notifyListeners();
  }

  void applySoundProfile(String profile) {
    _soundProfile = profile;
    switch (profile) {
      case 'Nightcore':
        setSpeed(1.22);
        break;
      case 'Slowed+Reverb':
        setSpeed(0.84);
        break;
      case 'Club House':
        setSpeed(1.05);
        break;
      default:
        setSpeed(1.0);
        break;
    }
    showIslandNotice('Ses Modu: $profile 🎛️');
    notifyListeners();
  }

  void setLoopPointA() {
    _loopStart = _position;
    if (_loopEnd != null && _loopEnd! <= _loopStart!) {
      _loopEnd = null;
    }
    showIslandNotice('A-B Döngü Başlangıcı (A) Ayarlandı 🔁');
    notifyListeners();
  }

  void setLoopPointB() {
    _loopStart ??= Duration.zero;
    if (_position > _loopStart!) {
      _loopEnd = _position;
      showIslandNotice('A-B Döngü Aktif! 🎯');
      notifyListeners();
    }
  }

  void clearABLoop({bool silent = false}) {
    _loopStart = null;
    _loopEnd = null;
    if (!silent) showIslandNotice('A-B Döngü Kapatıldı');
    notifyListeners();
  }

  void startSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    _sleepSecondsLeft = minutes * 60;
    showIslandNotice('Uyku Sayacı: $minutes dk 🌙');
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_sleepSecondsLeft > 0) {
        _sleepSecondsLeft--;
        notifyListeners();
      } else {
        _sleepTimer?.cancel();
        _player.pause();
        _videoController?.pause();
        _isPlaying = false;
        showIslandNotice('İyi geceler sahip, müzik durduruldu 💤');
        notifyListeners();
      }
    });
    notifyListeners();
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepSecondsLeft = 0;
    showIslandNotice('Uyku Sayacı İptal Edildi');
    notifyListeners();
  }

  Future<int> importMediaFiles() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['mp3', 'wav', 'm4a', 'aac', 'flac', 'ogg', 'mp4', 'mkv', 'webm', 'mov'],
    );
    if (result == null || result.files.isEmpty) return 0;

    int added = 0;
    for (final f in result.files) {
      if (f.path == null) continue;
      final existing = _library.any((s) => s.path == f.path);
      if (existing) continue;

      final rawName = p.basenameWithoutExtension(f.path!);
      String title = rawName;
      String artist = 'Bilinmeyen Sanatçı';
      if (rawName.contains(' - ')) {
        final parts = rawName.split(' - ');
        artist = parts.first.trim();
        title = parts.sublist(1).join(' - ').trim();
      }

      final song = Song(
        path: f.path!,
        name: title,
        artist: artist,
        genre: _guessGenre(rawName),
        moodTag: 'Enerjik',
        addedAt: DateTime.now().toIso8601String(),
      );
      final id = await _db.insertSong(song);
      _library.insert(0, Song.fromMap({...song.toMap(), 'id': id}));
      added++;
    }

    if (_queue.isEmpty && _library.isNotEmpty) {
      _queue = List.of(_library);
    }
    if (added > 0) {
      showIslandNotice('+$added parça kütüphaneye eklendi! 🎵');
    }
    notifyListeners();
    return added;
  }

  String _guessGenre(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('remix') || lower.contains('house') || lower.contains('afro')) {
      return 'Afro / House';
    }
    if (lower.contains('rap') || lower.contains('drill') || lower.contains('beat')) {
      return 'Rap / Trap';
    }
    if (lower.contains('ritmi') || lower.contains('gece') || lower.contains('şeker')) {
      return 'Luna Özel';
    }
    return 'Pop / Mix';
  }

  Future<void> toggleFavoriteSong(Song song) async {
    if (song.id == null) return;
    final nextVal = !song.isFavorite;
    await _db.toggleFavorite(song.id!, nextVal);
    final idx = _library.indexWhere((s) => s.id == song.id);
    if (idx != -1) _library[idx] = _library[idx].copyWith(isFavorite: nextVal);
    final qIdx = _queue.indexWhere((s) => s.id == song.id);
    if (qIdx != -1) _queue[qIdx] = _queue[qIdx].copyWith(isFavorite: nextVal);
    showIslandNotice(nextVal ? 'Favorilere Eklendi ❤️' : 'Favorilerden Çıkarıldı', seconds: 2);
    notifyListeners();
  }

  Future<void> updateSongMetadata(Song updated) async {
    if (updated.id == null) return;
    await _db.updateSong(updated);
    final idx = _library.indexWhere((s) => s.id == updated.id);
    if (idx != -1) _library[idx] = updated;
    final qIdx = _queue.indexWhere((s) => s.id == updated.id);
    if (qIdx != -1) _queue[qIdx] = updated;
    showIslandNotice('Parça bilgileri güncellendi ✨');
    notifyListeners();
  }

  Future<void> pickCoverForSong(Song song) async {
    final picker = ImagePicker();
    final img = await picker.pickImage(source: ImageSource.gallery);
    if (img == null) return;
    await updateSongMetadata(song.copyWith(albumArtPath: img.path));
  }

  Future<void> removeSongFromLibrary(Song song) async {
    if (song.id == null) return;
    await _db.deleteSong(song.id!);
    _library.removeWhere((s) => s.id == song.id);
    _queue.removeWhere((s) => s.id == song.id);
    notifyListeners();
  }

  Future<void> createPlaylist(String name) async {
    if (name.trim().isEmpty) return;
    final pl = Playlist(name: name.trim(), createdAt: DateTime.now().toIso8601String());
    final id = await _db.insertPlaylist(pl);
    _playlists.insert(0, Playlist(id: id, name: pl.name, createdAt: pl.createdAt));
    showIslandNotice('Liste oluşturuldu: ${pl.name} 📂');
    notifyListeners();
  }

  Future<void> deletePlaylist(int id) async {
    await _db.deletePlaylist(id);
    _playlists.removeWhere((p) => p.id == id);
    notifyListeners();
  }

  Future<void> addSongToPlaylist(int playlistId, int songId) async {
    final existing = await _db.getPlaylistSongs(playlistId);
    if (existing.any((s) => s.id == songId)) {
      showIslandNotice('Bu parça zaten listede var!');
      return;
    }
    await _db.addSongToPlaylist(playlistId, songId, existing.length);
    showIslandNotice('Listeye eklendi ✅');
  }

  Future<List<Song>> fetchPlaylistSongs(int playlistId) async {
    return await _db.getPlaylistSongs(playlistId);
  }

  void addToQueue(Song song) {
    _queue.add(song);
    notifyListeners();
  }

  Future<void> startSmartDJMix() async {
    if (_library.isEmpty) {
      showIslandNotice('Önce kütüphaneye şarkı ekle sahip!');
      return;
    }
    final mixed = List<Song>.of(_library)..shuffle();
    _isShuffle = true;
    await playQueue(mixed, index: 0);
    showIslandNotice('Luna DJ Mix Başladı! 🔥🎧');
  }

  Future<void> toggleVoiceCommand() async {
    if (_isListening) {
      await _speech.stop();
      _isListening = false;
      notifyListeners();
      return;
    }

    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      showIslandNotice('Mikrofon izni gerekli sahip 🎤');
      return;
    }

    final available = await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          _isListening = false;
          notifyListeners();
        }
      },
      onError: (_) {
        _isListening = false;
        notifyListeners();
      },
    );

    if (!available) {
      showIslandNotice('Ses tanıma şu an kullanılamıyor');
      return;
    }

    _isListening = true;
    _lastVoiceText = '';
    showIslandNotice('Dinliyorum sahip... 🎙️', seconds: 8);
    notifyListeners();

    await _speech.listen(
      localeId: 'tr_TR',
      onResult: (res) {
        _lastVoiceText = res.recognizedWords;
        notifyListeners();
        if (res.finalResult) {
          _executeVoiceCommand(_lastVoiceText);
        }
      },
    );
  }

  void _executeVoiceCommand(String raw) {
    final cmd = raw.toLowerCase().trim();
    if (cmd.isEmpty) return;

    if (cmd.contains('dur') || cmd.contains('durdur') || cmd.contains('bekle')) {
      if (_isPlaying) togglePlayPause();
      showIslandNotice('Duraklatıldı ⏸️');
    } else if (cmd.contains('başlat') || cmd.contains('devam') || cmd.contains('çal')) {
      final cleaned = cmd
          .replaceAll('luna', '')
          .replaceAll('çal', '')
          .replaceAll('başlat', '')
          .trim();
      if (cleaned.isNotEmpty) {
        final match = _library.where((s) => s.name.toLowerCase().contains(cleaned)).toList();
        if (match.isNotEmpty) {
          playQueue(match, index: 0);
          return;
        }
      }
      if (!_isPlaying) togglePlayPause();
      showIslandNotice('Devam ediyor ▶️');
    } else if (cmd.contains('sonraki') || cmd.contains('geç') || cmd.contains('atla')) {
      next();
    } else if (cmd.contains('önceki') || cmd.contains('geri')) {
      previous();
    } else if (cmd.contains('favori')) {
      if (currentSong != null) toggleFavoriteSong(currentSong!);
    } else if (cmd.contains('karıştır') || cmd.contains('dj')) {
      startSmartDJMix();
    } else if (cmd.contains('sesi aç') || cmd.contains('ses artır')) {
      setVolume((_volume + 0.2).clamp(0.0, 1.0));
      showIslandNotice('Ses: %${(_volume * 100).round()} 🔊');
    } else if (cmd.contains('sesi kıs') || cmd.contains('ses azalt')) {
      setVolume((_volume - 0.2).clamp(0.0, 1.0));
      showIslandNotice('Ses: %${(_volume * 100).round()} 🔉');
    } else {
      showIslandNotice('Komut: "$raw" 🎙️');
    }
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _sessionTimer?.cancel();
    _islandTimer?.cancel();
    _videoController?.dispose();
    _player.dispose();
    super.dispose();
  }
}

// ============================================================
// ANA UYGULAMA KABUĞU
// ============================================================

class LunaApp extends StatelessWidget {
  const LunaApp({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final preset = state.themePreset;

    return MaterialApp(
      title: 'Luna : music player v2',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: preset.bg,
        cardColor: preset.card,
        colorScheme: ColorScheme.dark(
          primary: preset.primary,
          secondary: preset.secondary,
          surface: preset.card,
        ),
        useMaterial3: true,
      ),
      home: const LunaMainShell(),
    );
  }
}

class LunaMainShell extends StatefulWidget {
  const LunaMainShell({super.key});

  @override
  State<LunaMainShell> createState() => _LunaMainShellState();
}

class _LunaMainShellState extends State<LunaMainShell> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final preset = state.themePreset;

    final pages = [
      const LibraryTab(),
      const PlaylistsTab(),
      const StudioTab(),
      const StatsAndSettingsTab(),
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _LunaDynamicIslandBar(
              onTapIsland: () {
                if (state.currentSong != null) {
                  _openFullPlayer(context);
                }
              },
            ),
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: pages,
              ),
            ),
            if (state.currentSong != null)
              _MiniPlayerCard(
                onTap: () => _openFullPlayer(context),
              ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: preset.card.withOpacity(0.95),
        indicatorColor: preset.primary.withOpacity(0.22),
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.library_music_rounded), label: 'Kütüphane'),
          NavigationDestination(icon: Icon(Icons.queue_music_rounded), label: 'Listeler'),
          NavigationDestination(icon: Icon(Icons.graphic_eq_rounded), label: 'Luna DJ'),
          NavigationDestination(icon: Icon(Icons.auto_awesome_rounded), label: 'Stüdyo'),
        ],
      ),
    );
  }

  void _openFullPlayer(BuildContext context) {
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => const FullPlayerScreen(),
        transitionsBuilder: (_, anim, __, child) {
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
                .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
            child: child,
          );
        },
      ),
    );
  }
}

class _LunaDynamicIslandBar extends StatelessWidget {
  final VoidCallback onTapIsland;
  const _LunaDynamicIslandBar({required this.onTapIsland});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final preset = state.themePreset;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.asset(
              'assets/images/luna_music_logo.jpg',
              width: 38,
              height: 38,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [preset.primary, preset.secondary]),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.music_note_rounded, color: Colors.black),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              onTap: onTapIsland,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.75),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: state.isPlaying
                        ? preset.primary.withOpacity(0.75)
                        : Colors.white.withOpacity(0.12),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  children: [
                    _MiniEqualizerBars(isPlaying: state.isPlaying, color: preset.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        state.lunaIslandMessage,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (state.sleepSecondsLeft > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: preset.secondary.withOpacity(0.25),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${(state.sleepSecondsLeft / 60).ceil()}dk',
                          style: TextStyle(fontSize: 10, color: preset.secondary),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => state.toggleVoiceCommand(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: state.isListening ? preset.secondary : preset.card,
                border: Border.all(color: preset.primary.withOpacity(0.4)),
              ),
              child: Icon(
                state.isListening ? Icons.mic_rounded : Icons.mic_none_rounded,
                size: 20,
                color: state.isListening ? Colors.white : preset.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniEqualizerBars extends StatefulWidget {
  final bool isPlaying;
  final Color color;
  const _MiniEqualizerBars({required this.isPlaying, required this.color});

  @override
  State<_MiniEqualizerBars> createState() => _MiniEqualizerBarsState();
}

class _MiniEqualizerBarsState extends State<_MiniEqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        final t = widget.isPlaying ? _ctrl.value : 0.15;
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(3, (i) {
            final factor = i == 1 ? (1.0 - t * 0.6) : (0.3 + t * 0.7);
            return Container(
              width: 2.8,
              height: 4 + 10 * factor,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        );
      },
    );
  }
}

// ============================================================
// 1. SEKME: KÜTÜPHANE
// ============================================================

class LibraryTab extends StatelessWidget {
  const LibraryTab({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final preset = state.themePreset;
    final songs = state.filteredLibrary;
    final filters = ['Tümü', 'Favoriler', 'Klipler', 'Afro / House', 'Luna Özel', 'Pop / Mix'];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Luna : music player v2',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: preset.primary,
                      ),
                    ),
                    Text(
                      '${state.library.length} parça • ${state.library.where((s) => s.isFavorite).length} favori',
                      style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.6)),
                    ),
                  ],
                ),
              ),
              IconButton.filledTonal(
                onPressed: () => state.startSmartDJMix(),
                tooltip: 'Luna DJ Mix',
                icon: Icon(Icons.auto_fix_high_rounded, color: preset.secondary),
              ),
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: () => state.importMediaFiles(),
                style: FilledButton.styleFrom(
                  backgroundColor: preset.primary,
                  foregroundColor: Colors.black,
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Ekle', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: state.setSearchQuery,
                  decoration: InputDecoration(
                    hintText: 'Şarkı, sanatçı veya tür ara...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: preset.card,
                    contentPadding: const EdgeInsets.symmetric(vertical: 0),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                initialValue: state.sortBy,
                onSelected: state.setSortBy,
                icon: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: preset.card,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(Icons.sort_rounded, color: preset.primary),
                ),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'newest', child: Text('En Yeni Eklenen')),
                  PopupMenuItem(value: 'mostPlayed', child: Text('En Çok Dinlenen')),
                  PopupMenuItem(value: 'name', child: Text('İsme Göre (A-Z)')),
                ],
              ),
            ],
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            itemCount: filters.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final f = filters[i];
              final selected = state.selectedFilter == f;
              return ChoiceChip(
                label: Text(f),
                selected: selected,
                selectedColor: preset.primary.withOpacity(0.25),
                labelStyle: TextStyle(
                  color: selected ? preset.primary : Colors.white70,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  fontSize: 12,
                ),
                onSelected: (_) => state.setFilter(f),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: songs.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.album_rounded, size: 64, color: preset.primary.withOpacity(0.4)),
                      const SizedBox(height: 12),
                      const Text(
                        'Henüz parça yok sahip!',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Sağ üstteki "Ekle" butonundan MP3, FLAC veya MP4 kliplerini seç.',
                        style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 12.5),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: songs.length,
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    final isCurrent = state.currentSong?.id == song.id;
                    return _SongTile(
                      song: song,
                      isCurrent: isCurrent,
                      isPlaying: isCurrent && state.isPlaying,
                      onTap: () => state.playQueue(songs, index: index),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SongTile extends StatelessWidget {
  final Song song;
  final bool isCurrent;
  final bool isPlaying;
  final VoidCallback onTap;

  const _SongTile({
    required this.song,
    required this.isCurrent,
    required this.isPlaying,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final state = context.read<LunaState>();
    final preset = context.watch<LunaState>().themePreset;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: isCurrent ? preset.primary.withOpacity(0.14) : preset.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isCurrent ? preset.primary.withOpacity(0.6) : Colors.white.withOpacity(0.05),
        ),
      ),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: _SongCoverWidget(song: song, size: 48, isPlaying: isPlaying),
        title: Text(
          song.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: isCurrent ? preset.primary : Colors.white,
          ),
        ),
        subtitle: Row(
          children: [
            if (song.isVideo)
              Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: preset.secondary.withOpacity(0.25),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text('KLİP', style: TextStyle(fontSize: 9.5, color: preset.secondary, fontWeight: FontWeight.bold)),
              ),
            Expanded(
              child: Text(
                '${song.artist ?? "Bilinmeyen"} • ${song.playCount} dinleme',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.6)),
              ),
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(
                song.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: song.isFavorite ? preset.secondary : Colors.white54,
                size: 20,
              ),
              onPressed: () => state.toggleFavoriteSong(song),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, size: 20),
              onSelected: (val) => _handleMenu(context, state, val),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'queue', child: Text('Sıraya Ekle')),
                PopupMenuItem(value: 'playlist', child: Text('Çalma Listesine Ekle')),
                PopupMenuItem(value: 'cover', child: Text('Kapak Resmi Seç')),
                PopupMenuItem(value: 'edit', child: Text('Bilgileri / Sözleri Düzenle')),
                PopupMenuItem(value: 'delete', child: Text('Kütüphaneden Sil')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _handleMenu(BuildContext context, LunaState state, String action) {
    switch (action) {
      case 'queue':
        state.addToQueue(song);
        state.showIslandNotice('Sıraya eklendi: ${song.name}');
        break;
      case 'playlist':
        _showAddToPlaylistDialog(context, state, song);
        break;
      case 'cover':
        state.pickCoverForSong(song);
        break;
      case 'edit':
        _showEditSongDialog(context, state, song);
        break;
      case 'delete':
        state.removeSongFromLibrary(song);
        break;
    }
  }

  void _showAddToPlaylistDialog(BuildContext context, LunaState state, Song song) {
    showModalBottomSheet(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Çalma Listesi Seç', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            if (state.playlists.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Henüz liste yok. "Listeler" sekmesinden oluşturabilirsin.'),
              )
            else
              ...state.playlists.map(
                (pl) => ListTile(
                  leading: const Icon(Icons.playlist_add_rounded),
                  title: Text(pl.name),
                  onTap: () {
                    if (pl.id != null && song.id != null) {
                      state.addSongToPlaylist(pl.id!, song.id!);
                    }
                    Navigator.pop(context);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showEditSongDialog(BuildContext context, LunaState state, Song song) {
    final nameCtrl = TextEditingController(text: song.name);
    final artistCtrl = TextEditingController(text: song.artist ?? '');
    final genreCtrl = TextEditingController(text: song.genre ?? '');
    final lyricsCtrl = TextEditingController(text: song.lyrics ?? '');

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Parça & Söz Düzenle'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Şarkı Adı')),
              TextField(controller: artistCtrl, decoration: const InputDecoration(labelText: 'Sanatçı')),
              TextField(controller: genreCtrl, decoration: const InputDecoration(labelText: 'Tür / Etiket')),
              const SizedBox(height: 8),
              TextField(
                controller: lyricsCtrl,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Şarkı Sözleri / Notlar',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('İptal')),
          FilledButton(
            onPressed: () {
              state.updateSongMetadata(song.copyWith(
                name: nameCtrl.text.trim().isEmpty ? song.name : nameCtrl.text.trim(),
                artist: artistCtrl.text.trim(),
                genre: genreCtrl.text.trim(),
                lyrics: lyricsCtrl.text,
              ));
              Navigator.pop(context);
            },
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
  }
}

class _SongCoverWidget extends StatelessWidget {
  final Song song;
  final double size;
  final bool isPlaying;

  const _SongCoverWidget({required this.song, required this.size, this.isPlaying = false});

  @override
  Widget build(BuildContext context) {
    final preset = context.watch<LunaState>().themePreset;
    Widget inner;
    if (song.albumArtPath != null && File(song.albumArtPath!).existsSync()) {
      inner = Image.file(File(song.albumArtPath!), width: size, height: size, fit: BoxFit.cover);
    } else {
      inner = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [preset.primary.withOpacity(0.8), preset.secondary.withOpacity(0.8)],
          ),
        ),
        child: Icon(
          song.isVideo ? Icons.movie_filter_rounded : Icons.music_note_rounded,
          color: Colors.black87,
          size: size * 0.5,
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.25),
      child: inner,
    );
  }
}

class _MiniPlayerCard extends StatelessWidget {
  final VoidCallback onTap;
  const _MiniPlayerCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final song = state.currentSong;
    if (song == null) return const SizedBox.shrink();
    final preset = state.themePreset;

    final progress = state.duration.inMilliseconds > 0
        ? (state.position.inMilliseconds / state.duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        decoration: BoxDecoration(
          color: preset.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: preset.primary.withOpacity(0.45)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 6),
              child: Row(
                children: [
                  _SongCoverWidget(song: song, size: 42, isPlaying: state.isPlaying),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                        ),
                        Text(
                          song.artist ?? 'Luna Müzik',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: Colors.white.withOpacity(0.6)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: state.previous,
                  ),
                  FilledButton(
                    onPressed: state.togglePlayPause,
                    style: FilledButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: const EdgeInsets.all(10),
                      backgroundColor: preset.primary,
                      foregroundColor: Colors.black,
                    ),
                    child: Icon(state.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: state.next,
                  ),
                ],
              ),
            ),
            ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 3,
                backgroundColor: Colors.white12,
                valueColor: AlwaysStoppedAnimation(preset.primary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// TAM EKRAN ÇALAR
// ============================================================

class FullPlayerScreen extends StatefulWidget {
  const FullPlayerScreen({super.key});

  @override
  State<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends State<FullPlayerScreen> {
  bool _showLyrics = false;

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final song = state.currentSong;
    final preset = state.themePreset;

    if (song == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Çalan parça yok')),
      );
    }

    final maxMs = state.duration.inMilliseconds > 0 ? state.duration.inMilliseconds.toDouble() : 1.0;
    final curMs = state.position.inMilliseconds.toDouble().clamp(0.0, maxMs);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              preset.primary.withOpacity(0.22),
              preset.bg,
              preset.bg,
            ],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Column(
                      children: [
                        Text(
                          'ŞU AN ÇALIYOR',
                          style: TextStyle(
                            fontSize: 10.5,
                            letterSpacing: 1.8,
                            color: preset.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          state.soundProfile,
                          style: TextStyle(fontSize: 11.5, color: Colors.white.withOpacity(0.65)),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: Icon(
                        _showLyrics ? Icons.album_rounded : Icons.lyrics_rounded,
                        color: _showLyrics ? preset.primary : Colors.white70,
                      ),
                      onPressed: () => setState(() => _showLyrics = !_showLyrics),
                    ),
                  ],
                ),
                const Spacer(),
                if (_showLyrics)
                  Container(
                    height: 270,
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: preset.card,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: preset.primary.withOpacity(0.3)),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        (song.lyrics != null && song.lyrics!.trim().isNotEmpty)
                            ? song.lyrics!
                            : 'Bu parça için henüz şarkı sözü eklenmedi sahip.\n\nKütüphaneden parçanın yanındaki üç noktaya basıp sözlerini yazabilirsin!',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 15, height: 1.6),
                      ),
                    ),
                  )
                else if (song.isVideo &&
                    state.videoController != null &&
                    state.videoController!.value.isInitialized)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: AspectRatio(
                      aspectRatio: state.videoController!.value.aspectRatio,
                      child: VideoPlayer(state.videoController!),
                    ),
                  )
                else
                  Column(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(28),
                          boxShadow: [
                            BoxShadow(
                              color: preset.primary.withOpacity(state.isPlaying ? 0.32 : 0.1),
                              blurRadius: 30,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: _SongCoverWidget(song: song, size: 220, isPlaying: state.isPlaying),
                      ),
                      const SizedBox(height: 18),
                      _WaveSpectrumVisualizer(isPlaying: state.isPlaying, color: preset.primary),
                    ],
                  ),
                const Spacer(),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${song.artist ?? "Bilinmeyen Sanatçı"} • ${song.genre ?? "Mix"}',
                            style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 13.5),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        song.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                        color: song.isFavorite ? preset.secondary : Colors.white70,
                        size: 28,
                      ),
                      onPressed: () => state.toggleFavoriteSong(song),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  ),
                  child: Slider(
                    value: curMs,
                    max: maxMs,
                    activeColor: preset.primary,
                    inactiveColor: Colors.white12,
                    onChanged: (v) => state.seek(Duration(milliseconds: v.round())),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_fmt(state.position), style: const TextStyle(fontSize: 12, color: Colors.white60)),
                    if (state.loopStart != null)
                      Text(
                        'A: ${_fmt(state.loopStart!)} ${state.loopEnd != null ? "→ B: ${_fmt(state.loopEnd!)}" : ""}',
                        style: TextStyle(fontSize: 11, color: preset.secondary, fontWeight: FontWeight.bold),
                      ),
                    Text(_fmt(state.duration), style: const TextStyle(fontSize: 12, color: Colors.white60)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.shuffle_rounded,
                        color: state.isShuffle ? preset.primary : Colors.white54,
                      ),
                      onPressed: state.toggleShuffle,
                    ),
                    IconButton(
                      icon: const Icon(Icons.replay_10_rounded, size: 26),
                      onPressed: () => state.seekRelative(-10),
                    ),
                    IconButton(
                      icon: const Icon(Icons.skip_previous_rounded, size: 34),
                      onPressed: state.previous,
                    ),
                    GestureDetector(
                      onTap: state.togglePlayPause,
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(colors: [preset.primary, preset.secondary]),
                        ),
                        child: Icon(
                          state.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: Colors.black,
                          size: 38,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.skip_next_rounded, size: 34),
                      onPressed: state.next,
                    ),
                    IconButton(
                      icon: const Icon(Icons.forward_10_rounded, size: 26),
                      onPressed: () => state.seekRelative(10),
                    ),
                    IconButton(
                      icon: Icon(
                        state.repeatMode == RepeatMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        color: state.repeatMode != RepeatMode.none ? preset.primary : Colors.white54,
                      ),
                      onPressed: state.cycleRepeat,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    ActionChip(
                      label: const Text('A Noktası', style: TextStyle(fontSize: 11.5)),
                      onPressed: state.setLoopPointA,
                    ),
                    ActionChip(
                      label: const Text('B Noktası', style: TextStyle(fontSize: 11.5)),
                      onPressed: state.setLoopPointB,
                    ),
                    if (state.loopStart != null)
                      ActionChip(
                        label: const Text('Döngü İptal', style: TextStyle(fontSize: 11.5)),
                        onPressed: () => state.clearABLoop(),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.speed_rounded, size: 15),
                      label: Text('${state.speed.toStringAsFixed(2)}x', style: const TextStyle(fontSize: 11.5)),
                      onPressed: () {
                        final nextSpeed = state.speed >= 1.5 ? 0.85 : (state.speed + 0.15);
                        state.setSpeed(double.parse(nextSpeed.toStringAsFixed(2)));
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WaveSpectrumVisualizer extends StatefulWidget {
  final bool isPlaying;
  final Color color;
  const _WaveSpectrumVisualizer({required this.isPlaying, required this.color});

  @override
  State<_WaveSpectrumVisualizer> createState() => _WaveSpectrumVisualizerState();
}

class _WaveSpectrumVisualizerState extends State<_WaveSpectrumVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        return SizedBox(
          height: 34,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(24, (i) {
              final wave = widget.isPlaying
                  ? (math.sin((_controller.value * 2 * math.pi) + (i * 0.55)) + 1) / 2
                  : 0.12;
              return Container(
                width: 4,
                height: 6 + (wave * 26),
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: widget.color.withOpacity(0.4 + wave * 0.6),
                  borderRadius: BorderRadius.circular(4),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}

// ============================================================
// 2. SEKME: ÇALMA LİSTELERİ
// ============================================================

class PlaylistsTab extends StatelessWidget {
  const PlaylistsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final preset = state.themePreset;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Çalma Listelerin',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
              FilledButton.icon(
                onPressed: () => _createPlaylistDialog(context, state),
                style: FilledButton.styleFrom(
                  backgroundColor: preset.primary,
                  foregroundColor: Colors.black,
                ),
                icon: const Icon(Icons.playlist_add_rounded),
                label: const Text('Yeni Liste'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _SmartPlaylistCard(
                  title: 'En Çok Çalınanlar',
                  subtitle: 'Top Hitlerin',
                  icon: Icons.local_fire_department_rounded,
                  color: preset.secondary,
                  onTap: () {
                    final top = List<Song>.of(state.library)
                      ..sort((a, b) => b.playCount.compareTo(a.playCount));
                    state.playQueue(top.take(25).toList());
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SmartPlaylistCard(
                  title: 'Favori Mix',
                  subtitle: '${state.library.where((s) => s.isFavorite).length} parça',
                  icon: Icons.favorite_rounded,
                  color: preset.primary,
                  onTap: () {
                    final favs = state.library.where((s) => s.isFavorite).toList();
                    if (favs.isNotEmpty) state.playQueue(favs);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: state.playlists.isEmpty
                ? Center(
                    child: Text(
                      'Özel çalma listeni oluştur ve şarkılarını grupla!',
                      style: TextStyle(color: Colors.white.withOpacity(0.6)),
                    ),
                  )
                : ListView.builder(
                    itemCount: state.playlists.length,
                    itemBuilder: (_, i) {
                      final pl = state.playlists[i];
                      return Card(
                        color: preset.card,
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: preset.primary.withOpacity(0.2),
                            child: Icon(Icons.queue_music_rounded, color: preset.primary),
                          ),
                          title: Text(pl.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: Icon(Icons.play_circle_fill_rounded, color: preset.primary, size: 30),
                                onPressed: () async {
                                  if (pl.id == null) return;
                                  final listSongs = await state.fetchPlaylistSongs(pl.id!);
                                  if (listSongs.isNotEmpty) {
                                    state.playQueue(listSongs);
                                  } else {
                                    state.showIslandNotice('Bu liste henüz boş!');
                                  }
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded, color: Colors.white54),
                                onPressed: () {
                                  if (pl.id != null) state.deletePlaylist(pl.id!);
                                },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  void _createPlaylistDialog(BuildContext context, LunaState state) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Yeni Çalma Listesi'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Örn: Gece Sürüşü / Afro House'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('İptal')),
          FilledButton(
            onPressed: () {
              state.createPlaylist(ctrl.text);
              Navigator.pop(context);
            },
            child: const Text('Oluştur'),
          ),
        ],
      ),
    );
  }
}

class _SmartPlaylistCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _SmartPlaylistCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            colors: [color.withOpacity(0.28), color.withOpacity(0.08)],
          ),
          border: Border.all(color: color.withOpacity(0.45)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(height: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            Text(subtitle, style: TextStyle(fontSize: 11.5, color: Colors.white.withOpacity(0.65))),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// 3. SEKME: LUNA DJ
// ============================================================

class StudioTab extends StatelessWidget {
  const StudioTab({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final preset = state.themePreset;
    final profiles = [
      ('Standart', 'Orijinal stüdyo dengesi', Icons.tune_rounded),
      ('Club House', '1.05x kulüp temposu & enerji', Icons.nightlife_rounded),
      ('Nightcore', '1.22x yüksek tempo & parlak tiz', Icons.bolt_rounded),
      ('Slowed+Reverb', '0.84x derin gece atmosferi', Icons.nights_stay_rounded),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Luna DJ & Atmosfer Stüdyosu',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          'Parçalarının hızını, ses seviyesini ve atmosferini canlı değiştir.',
          style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 12.5),
        ),
        const SizedBox(height: 16),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: profiles.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.55,
          ),
          itemBuilder: (_, i) {
            final (name, desc, icon) = profiles[i];
            final active = state.soundProfile == name;
            return GestureDetector(
              onTap: () => state.applySoundProfile(name),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: active ? preset.primary.withOpacity(0.22) : preset.card,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: active ? preset.primary : Colors.white.withOpacity(0.08),
                    width: 1.4,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, color: active ? preset.primary : Colors.white70),
                    const SizedBox(height: 6),
                    Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: Colors.white.withOpacity(0.6))),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: preset.card,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Oynatma Hızı (Tempo)', style: TextStyle(fontWeight: FontWeight.bold)),
                  Text('${state.speed.toStringAsFixed(2)}x', style: TextStyle(color: preset.primary, fontWeight: FontWeight.bold)),
                ],
              ),
              Slider(
                value: state.speed,
                min: 0.5,
                max: 2.0,
                divisions: 30,
                activeColor: preset.primary,
                onChanged: state.setSpeed,
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Ana Ses Çıkışı', style: TextStyle(fontWeight: FontWeight.bold)),
                  Text('%${(state.volume * 100).round()}', style: TextStyle(color: preset.secondary, fontWeight: FontWeight.bold)),
                ],
              ),
              Slider(
                value: state.volume,
                min: 0.0,
                max: 1.0,
                activeColor: preset.secondary,
                onChanged: state.setVolume,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Çalma Kuyruğu (${state.queue.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            TextButton.icon(
              onPressed: state.startSmartDJMix,
              icon: const Icon(Icons.shuffle_rounded, size: 18),
              label: const Text('Karıştır'),
            ),
          ],
        ),
        ...List.generate(math.min(state.queue.length, 15), (idx) {
          final s = state.queue[idx];
          final current = idx == state.currentIndex;
          return ListTile(
            dense: true,
            leading: Text('${idx + 1}', style: TextStyle(color: current ? preset.primary : Colors.white54)),
            title: Text(
              s.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: current ? preset.primary : Colors.white,
                fontWeight: current ? FontWeight.bold : FontWeight.normal,
              ),
            ),
            onTap: () => state.playQueue(state.queue, index: idx),
          );
        }),
      ],
    );
  }
}

// ============================================================
// 4. SEKME: STÜDYO & İSTATİSTİKLER
// ============================================================

class StatsAndSettingsTab extends StatelessWidget {
  const StatsAndSettingsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<LunaState>();
    final preset = state.themePreset;
    final totalPlays = state.library.fold<int>(0, (sum, s) => sum + s.playCount);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Luna Kişiselleştirme & İstatistik',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _StatBox(
                label: 'Toplam Dinleme',
                value: '$totalPlays',
                color: preset.primary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatBox(
                label: 'Bu Oturum',
                value: '${(state.sessionSeconds / 60).floor()} dk',
                color: preset.secondary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatBox(
                label: 'Arşiv',
                value: '${state.library.length}',
                color: Colors.amberAccent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const Text('Renk Evreni Seç', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: LunaThemePreset.values.map((tp) {
            final selected = tp == preset;
            return GestureDetector(
              onTap: () => state.setThemePreset(tp),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: tp.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: selected ? tp.primary : Colors.white12,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(radius: 7, backgroundColor: tp.primary),
                    const SizedBox(width: 4),
                    CircleAvatar(radius: 7, backgroundColor: tp.secondary),
                    const SizedBox(width: 8),
                    Text(tp.label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 22),
        const Text('Uyku Zamanlayıcısı 🌙', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [15, 30, 45, 60].map((min) {
            return ActionChip(
              label: Text('$min Dakika'),
              onPressed: () => state.startSleepTimer(min),
            );
          }).toList(),
        ),
        if (state.sleepSecondsLeft > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton.icon(
              onPressed: state.cancelSleepTimer,
              icon: const Icon(Icons.timer_off_rounded),
              label: Text('Kalan Süreyi İptal Et (${(state.sleepSecondsLeft / 60).ceil()} dk)'),
            ),
          ),
      ],
    );
  }
}

class _StatBox extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatBox({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    final preset = context.watch<LunaState>().themePreset;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      decoration: BoxDecoration(
        color: preset.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Column(
        children: [
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(fontSize: 11, color: Colors.white.withOpacity(0.65))),
        ],
      ),
    );
  }
}
