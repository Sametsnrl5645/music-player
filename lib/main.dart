import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:sqflite/sqflite.dart';
import 'package:video_player/video_player.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => LunaPlayerProvider()..initializeApp(),
      child: const LunaLarkApp(),
    ),
  );
}

// ============================================================================
// 1. VERİ MODELLERİ (SES & VİDEO)
// ============================================================================
enum MediaType { audio, video }
enum RepeatMode { none, one, all }

class MediaItem {
  final int? id;
  final String path;
  final String title;
  final String artist;
  final String album;
  final String folderName;
  final MediaType type;
  final int sizeBytes;
  final int playCount;
  final bool isFavorite;
  final String addedAt;

  MediaItem({
    this.id,
    required this.path,
    required this.title,
    this.artist = 'Bilinmeyen Sanatçı',
    this.album = 'Yerel Depolama',
    required this.folderName,
    required this.type,
    this.sizeBytes = 0,
    this.playCount = 0,
    this.isFavorite = false,
    required this.addedAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'path': path,
        'title': title,
        'artist': artist,
        'album': album,
        'folderName': folderName,
        'type': type == MediaType.video ? 'video' : 'audio',
        'sizeBytes': sizeBytes,
        'playCount': playCount,
        'isFavorite': isFavorite ? 1 : 0,
        'addedAt': addedAt,
      };

  factory MediaItem.fromMap(Map<String, dynamic> m) => MediaItem(
        id: m['id'],
        path: m['path'],
        title: m['title'],
        artist: m['artist'] ?? 'Bilinmeyen Sanatçı',
        album: m['album'] ?? 'Yerel Depolama',
        folderName: m['folderName'] ?? 'Kök Dizin',
        type: m['type'] == 'video' ? MediaType.video : MediaType.audio,
        sizeBytes: m['sizeBytes'] ?? 0,
        playCount: m['playCount'] ?? 0,
        isFavorite: m['isFavorite'] == 1,
        addedAt: m['addedAt'] ?? DateTime.now().toIso8601String(),
      );

  MediaItem copyWith({bool? isFavorite, int? playCount}) => MediaItem(
        id: id,
        path: path,
        title: title,
        artist: artist,
        album: album,
        folderName: folderName,
        type: type,
        sizeBytes: sizeBytes,
        playCount: playCount ?? this.playCount,
        isFavorite: isFavorite ?? this.isFavorite,
        addedAt: addedAt,
      );
}

// ============================================================================
// 2. GÜVENLİ VERİTABANI KATMANI
// ============================================================================
class LunaDatabase {
  static Database? _db;

  Future<Database> get database async => _db ??= await _initDb();

  Future<Database> _initDb() async {
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'luna_lark_v2.db');
    return openDatabase(
      dbPath,
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE media_items(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            path TEXT UNIQUE NOT NULL,
            title TEXT NOT NULL,
            artist TEXT,
            album TEXT,
            folderName TEXT,
            type TEXT NOT NULL,
            sizeBytes INTEGER DEFAULT 0,
            playCount INTEGER DEFAULT 0,
            isFavorite INTEGER DEFAULT 0,
            addedAt TEXT
          )
        ''');
        await db.execute('CREATE INDEX idx_media_type ON media_items(type)');
        await db.execute('CREATE INDEX idx_media_fav ON media_items(isFavorite)');
      },
    );
  }

  Future<void> upsertScannedMedia(List<MediaItem> items) async {
    final db = await database;
    final batch = db.batch();
    for (final item in items) {
      batch.insert(
        'media_items',
        item.toMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<MediaItem>> getAllMedia() async {
    final db = await database;
    final rows = await db.query('media_items', orderBy: 'title COLLATE NOCASE ASC');
    return rows.map((e) => MediaItem.fromMap(e)).toList();
  }

  Future<void> toggleFavorite(int id, bool newVal) async {
    final db = await database;
    await db.update(
      'media_items',
      {'isFavorite': newVal ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> removeMissingFiles(Set<String> existingPaths) async {
    final db = await database;
    final rows = await db.query('media_items', columns: ['id', 'path']);
    for (final row in rows) {
      if (!existingPaths.contains(row['path'])) {
        await db.delete('media_items', where: 'id = ?', whereArgs: [row['id']]);
      }
    }
  }
}

// ============================================================================
// 3. OTOMATİK MEDYA TARAYICI SERVİSİ (MP3, FLAC, WAV, MP4, MKV VB.)
// ============================================================================
class AutoMediaScanner {
  static const Set<String> _audioExts = {
    '.mp3', '.m4a', '.aac', '.wav', '.flac', '.ogg', '.opus', '.wma'
  };
  static const Set<String> _videoExts = {
    '.mp4', '.mkv', '.avi', '.mov', '.webm', '.3gp', '.flv'
  };

  /// Kullanıcının dosya seçmesine gerek kalmadan depolamayı otomatik tarar
  static Future<List<MediaItem>> scanDeviceStorage() async {
    final List<MediaItem> discovered = [];
    final Set<String> visitedPaths = {};

    // Android ortak medya dizinleri
    final List<Directory> candidateDirs = [
      Directory('/storage/emulated/0/Music'),
      Directory('/storage/emulated/0/Download'),
      Directory('/storage/emulated/0/Downloads'),
      Directory('/storage/emulated/0/Movies'),
      Directory('/storage/emulated/0/DCIM'),
      Directory('/storage/emulated/0/Video'),
      Directory('/storage/emulated/0/Audiobooks'),
      Directory('/storage/emulated/0/Podcasts'),
      Directory('/storage/emulated/0/Documents'),
    ];

    // Ek olarak uygulamanın kendi dizinini de tara
    final appDocDir = await getApplicationDocumentsDirectory();
    candidateDirs.add(appDocDir);

    for (final dir in candidateDirs) {
      if (!await dir.exists()) continue;
      await _walkDirectory(dir, discovered, visitedPaths);
    }

    return discovered;
  }

  static Future<void> _walkDirectory(
    Directory dir,
    List<MediaItem> out,
    Set<String> visited,
  ) async {
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final filePath = entity.path;
        if (visited.contains(filePath)) continue;

        // Gizli veya sistem klasörlerini (.thumbnails, Android/data) atla
        if (filePath.contains('/.') || filePath.contains('/Android/')) continue;

        final ext = p.extension(filePath).toLowerCase();
        final isAudio = _audioExts.contains(ext);
        final isVideo = _videoExts.contains(ext);
        if (!isAudio && !isVideo) continue;

        final stat = await entity.stat();
        // 15 KB altındaki bildirim/zil sesi parçalarını filtrele
        if (stat.size < 15 * 1024) continue;

        visited.add(filePath);
        final rawName = p.basenameWithoutExtension(filePath);
        final parsed = _parseTitleAndArtist(rawName);
        final parentFolder = p.basename(p.dirname(filePath));

        out.add(
          MediaItem(
            path: filePath,
            title: parsed.$1,
            artist: parsed.$2,
            folderName: parentFolder,
            type: isVideo ? MediaType.video : MediaType.audio,
            sizeBytes: stat.size,
            addedAt: stat.modified.toIso8601String(),
          ),
        );
      }
    } catch (_) {
      // Erişim kısıtlı alt klasörlerde taramayı kesmeden devam et
    }
  }

  /// "Sanatçı - Şarkı Adı" formatındaki dosya isimlerini otomatik ayrıştırır
  static (String, String) _parseTitleAndArtist(String fileName) {
    final cleaned = fileName.replaceAll('_', ' ').trim();
    if (cleaned.contains(' - ')) {
      final parts = cleaned.split(' - ');
      final artist = parts.first.trim();
      final title = parts.sublist(1).join(' - ').trim();
      return (title.isEmpty ? cleaned : title, artist.isEmpty ? 'Bilinmeyen Sanatçı' : artist);
    }
    return (cleaned, 'Bilinmeyen Sanatçı');
  }
}

// ============================================================================
// 4. UYGULAMA DURUM YÖNETİMİ (SES + VİDEO + HEY LUNA)
// ============================================================================
class LunaPlayerProvider extends ChangeNotifier {
  final LunaDatabase _db = LunaDatabase();
  final AudioPlayer _audioPlayer = AudioPlayer();
  final stt.SpeechToText _speech = stt.SpeechToText();

  List<MediaItem> _allMedia = [];
  List<MediaItem> _activeQueue = [];
  int _currentIndex = -1;
  bool _isScanning = false;
  bool _isPlaying = false;
  bool _isShuffle = false;
  RepeatMode _repeatMode = RepeatMode.all;
  double _playbackSpeed = 1.0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String _searchQuery = '';
  String? _selectedFolderFilter;
  bool _isListeningVoice = false;
  String _lunaStatusText = 'Hey Luna aktif • Şarkı veya video söyle';

  VideoPlayerController? _videoController;

  List<MediaItem> get audioList => _allMedia
      .where((m) => m.type == MediaType.audio && _matchesFilter(m))
      .toList();

  List<MediaItem> get videoList => _allMedia
      .where((m) => m.type == MediaType.video && _matchesFilter(m))
      .toList();

  List<MediaItem> get favoriteList =>
      _allMedia.where((m) => m.isFavorite && _matchesFilter(m)).toList();

  Map<String, List<MediaItem>> get folderGroups {
    final Map<String, List<MediaItem>> map = {};
    for (final item in _allMedia) {
      map.putIfAbsent(item.folderName, () => []).add(item);
    }
    return map;
  }

  MediaItem? get currentItem =>
      (_currentIndex >= 0 && _currentIndex < _activeQueue.length)
          ? _activeQueue[_currentIndex]
          : null;

  bool get isScanning => _isScanning;
  bool get isPlaying => _isPlaying;
  bool get isShuffle => _isShuffle;
  RepeatMode get repeatMode => _repeatMode;
  double get playbackSpeed => _playbackSpeed;
  Duration get position => _position;
  Duration get duration => _duration;
  String? get selectedFolderFilter => _selectedFolderFilter;
  bool get isListeningVoice => _isListeningVoice;
  String get lunaStatusText => _lunaStatusText;
  VideoPlayerController? get videoController => _videoController;

  bool _matchesFilter(MediaItem m) {
    if (_selectedFolderFilter != null && m.folderName != _selectedFolderFilter) {
      return false;
    }
    if (_searchQuery.isEmpty) return true;
    final q = _searchQuery.toLowerCase();
    return m.title.toLowerCase().contains(q) ||
        m.artist.toLowerCase().contains(q) ||
        m.folderName.toLowerCase().contains(q);
  }

  void setSearchQuery(String q) {
    _searchQuery = q;
    notifyListeners();
  }

  void setFolderFilter(String? folder) {
    _selectedFolderFilter = folder;
    notifyListeners();
  }

  Future<void> initializeApp() async {
    _bindAudioStreams();
    // Önce önbellekteki veritabanı kayıtlarını anında göster
    _allMedia = await _db.getAllMedia();
    notifyListeners();

    // İzin iste ve arka planda otomatik taramayı başlat
    await requestPermissionsAndScan();
  }

  void _bindAudioStreams() {
    _audioPlayer.onPositionChanged.listen((pos) {
      if (currentItem?.type == MediaType.audio) {
        _position = pos;
        notifyListeners();
      }
    });
    _audioPlayer.onDurationChanged.listen((dur) {
      if (currentItem?.type == MediaType.audio) {
        _duration = dur;
        notifyListeners();
      }
    });
    _audioPlayer.onPlayerStateChanged.listen((state) {
      if (currentItem?.type == MediaType.audio) {
        _isPlaying = state == PlayerState.playing;
        notifyListeners();
      }
    });
    _audioPlayer.onPlayerComplete.listen((_) {
      _handleTrackCompletion();
    });
  }

  Future<void> requestPermissionsAndScan() async {
    _isScanning = true;
    notifyListeners();

    await [
      Permission.audio,
      Permission.videos,
      Permission.storage,
    ].request();

    final scanned = await AutoMediaScanner.scanDeviceStorage();
    final validPaths = scanned.map((e) => e.path).toSet();

    await _db.removeMissingFiles(validPaths);
    await _db.upsertScannedMedia(scanned);
    _allMedia = await _db.getAllMedia();

    _isScanning = false;
    notifyListeners();
  }

  Future<void> playFromList(List<MediaItem> list, int index) async {
    if (index < 0 || index >= list.length) return;
    _activeQueue = List.of(list);
    _currentIndex = index;
    await _startCurrentMedia();
  }

  Future<void> _startCurrentMedia() async {
    final item = currentItem;
    if (item == null) return;

    // Önceki video kontrolcüsünü temizle
    await _disposeVideoController();
    await _audioPlayer.stop();
    _position = Duration.zero;
    _duration = Duration.zero;

    if (item.type == MediaType.audio) {
      await _audioPlayer.setPlaybackRate(_playbackSpeed);
      await _audioPlayer.play(DeviceFileSource(item.path));
      _isPlaying = true;
    } else {
      final controller = VideoPlayerController.file(File(item.path));
      await controller.initialize();
      await controller.setPlaybackSpeed(_playbackSpeed);
      _videoController = controller;
      _duration = controller.value.duration;
      controller.addListener(_onVideoTick);
      await controller.play();
      _isPlaying = true;
    }
    notifyListeners();
  }

  void _onVideoTick() {
    final vc = _videoController;
    if (vc == null || !vc.value.isInitialized) return;
    _position = vc.value.position;
    _duration = vc.value.duration;
    _isPlaying = vc.value.isPlaying;
    if (_position >= _duration && _duration > Duration.zero && !_isPlaying) {
      _handleTrackCompletion();
    }
    notifyListeners();
  }

  Future<void> _disposeVideoController() async {
    if (_videoController != null) {
      _videoController!.removeListener(_onVideoTick);
      await _videoController!.dispose();
      _videoController = null;
    }
  }

  Future<void> togglePlayPause() async {
    final item = currentItem;
    if (item == null) {
      if (audioList.isNotEmpty) {
        await playFromList(audioList, 0);
      }
      return;
    }

    if (item.type == MediaType.audio) {
      if (_isPlaying) {
        await _audioPlayer.pause();
      } else {
        await _audioPlayer.resume();
      }
    } else if (_videoController != null) {
      if (_videoController!.value.isPlaying) {
        await _videoController!.pause();
      } else {
        await _videoController!.play();
      }
    }
    notifyListeners();
  }

  Future<void> seekTo(Duration target) async {
    final item = currentItem;
    if (item == null) return;
    if (item.type == MediaType.audio) {
      await _audioPlayer.seek(target);
    } else if (_videoController != null) {
      await _videoController!.seekTo(target);
    }
    _position = target;
    notifyListeners();
  }

  Future<void> playNext() async {
    if (_activeQueue.isEmpty) return;
    if (_isShuffle && _activeQueue.length > 1) {
      _currentIndex = math.Random().nextInt(_activeQueue.length);
    } else {
      _currentIndex = (_currentIndex + 1) % _activeQueue.length;
    }
    await _startCurrentMedia();
  }

  Future<void> playPrevious() async {
    if (_activeQueue.isEmpty) return;
    if (_position.inSeconds > 4) {
      await seekTo(Duration.zero);
      return;
    }
    _currentIndex = (_currentIndex - 1 + _activeQueue.length) % _activeQueue.length;
    await _startCurrentMedia();
  }

  Future<void> _handleTrackCompletion() async {
    if (_repeatMode == RepeatMode.one) {
      await seekTo(Duration.zero);
      await togglePlayPause();
    } else if (_repeatMode == RepeatMode.all || _currentIndex < _activeQueue.length - 1) {
      await playNext();
    } else {
      _isPlaying = false;
      notifyListeners();
    }
  }

  void toggleShuffle() {
    _isShuffle = !_isShuffle;
    notifyListeners();
  }

  void cycleRepeatMode() {
    _repeatMode = RepeatMode.values[(_repeatMode.index + 1) % RepeatMode.values.length];
    notifyListeners();
  }

  Future<void> cycleSpeed() async {
    const speeds = [1.0, 1.25, 1.5, 2.0, 0.75];
    final nextIdx = (speeds.indexOf(_playbackSpeed) + 1) % speeds.length;
    _playbackSpeed = speeds[nextIdx];
    if (currentItem?.type == MediaType.audio) {
      await _audioPlayer.setPlaybackRate(_playbackSpeed);
    } else if (_videoController != null) {
      await _videoController!.setPlaybackSpeed(_playbackSpeed);
    }
    notifyListeners();
  }

  Future<void> toggleFavorite(MediaItem item) async {
    if (item.id == null) return;
    final nextVal = !item.isFavorite;
    await _db.toggleFavorite(item.id!, nextVal);
    final idx = _allMedia.indexWhere((e) => e.id == item.id);
    if (idx != -1) {
      _allMedia[idx] = _allMedia[idx].copyWith(isFavorite: nextVal);
    }
    final qIdx = _activeQueue.indexWhere((e) => e.id == item.id);
    if (qIdx != -1) {
      _activeQueue[qIdx] = _activeQueue[qIdx].copyWith(isFavorite: nextVal);
    }
    notifyListeners();
  }

  /// Hey Luna Sesli Komut Eşleştirme
  Future<void> startVoiceCommand() async {
    final available = await _speech.initialize();
    if (!available) {
      _lunaStatusText = 'Mikrofon erişimi başlatılamadı.';
      notifyListeners();
      return;
    }
    _isListeningVoice = true;
    _lunaStatusText = 'Dinliyorum sahip... Şarkı veya video adını söyle';
    notifyListeners();

    await _speech.listen(
      localeId: 'tr_TR',
      listenFor: const Duration(seconds: 8),
      onResult: (result) async {
        if (result.finalResult) {
          _isListeningVoice = false;
          final spoken = result.recognizedWords;
          _lunaStatusText = 'Algılandı: "$spoken"';
          notifyListeners();
          await _matchAndPlayByVoice(spoken);
        }
      },
    );
  }

  Future<void> _matchAndPlayByVoice(String query) async {
    final clean = query
        .toLowerCase()
        .replaceAll(RegExp(r'\b(hey luna|luna|aç|çal|oynat|şarkısını|videosunu)\b'), '')
        .trim();
    if (clean.isEmpty || _allMedia.isEmpty) return;

    final idx = _allMedia.indexWhere(
      (m) => m.title.toLowerCase().contains(clean) || m.artist.toLowerCase().contains(clean),
    );
    if (idx != -1) {
      _lunaStatusText = 'Açılıyor: ${_allMedia[idx].title}';
      await playFromList(_allMedia, idx);
    } else {
      _lunaStatusText = '"$clean" kütüphanede bulunamadı sahip.';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _audioPlayer.dispose();
    _disposeVideoController();
    super.dispose();
  }
}

// ============================================================================
// 5. LARK PLAYER TARZI ARAYÜZ TASARIMI
// ============================================================================
class LunaLarkApp extends StatelessWidget {
  const LunaLarkApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Luna Player',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0D0E15),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFFFF2E93),
          surface: Color(0xFF171926),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0D0E15),
          elevation: 0,
        ),
      ),
      home: const LarkHomeScreen(),
    );
  }
}

class LarkHomeScreen extends StatefulWidget {
  const LarkHomeScreen({super.key});

  @override
  State<LarkHomeScreen> createState() => _LarkHomeScreenState();
}

class _LarkHomeScreenState extends State<LarkHomeScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _showSearchBar = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LunaPlayerProvider>();

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: _showSearchBar
            ? TextField(
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: 'Şarkı, video veya klasör ara...',
                  hintStyle: TextStyle(color: Colors.white54),
                  border: InputBorder.none,
                ),
                onChanged: provider.setSearchQuery,
              )
            : Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Color(0xFF00E5FF), Color(0xFFFF2E93)],
                      ),
                    ),
                    child: const Icon(Icons.graphic_eq, color: Colors.black, size: 20),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'LUNA',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.8,
                      fontSize: 20,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00E5FF).withOpacity(0.16),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'PLAYER',
                      style: TextStyle(
                        color: Color(0xFF00E5FF),
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
        actions: [
          IconButton(
            icon: Icon(_showSearchBar ? Icons.close : Icons.search_rounded),
            onPressed: () {
              setState(() => _showSearchBar = !_showSearchBar);
              if (!_showSearchBar) provider.setSearchQuery('');
            },
          ),
          IconButton(
            tooltip: 'Kütüphaneyi Yeniden Tara',
            icon: provider.isScanning
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00E5FF)),
                  )
                : const Icon(Icons.radar_rounded, color: Color(0xFF00E5FF)),
            onPressed: provider.isScanning ? null : provider.requestPermissionsAndScan,
          ),
          IconButton(
            tooltip: 'Hey Luna Sesli Komut',
            icon: Icon(
              provider.isListeningVoice ? Icons.mic : Icons.mic_none_rounded,
              color: provider.isListeningVoice ? const Color(0xFFFF2E93) : Colors.white,
            ),
            onPressed: provider.startVoiceCommand,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: const Color(0xFF00E5FF),
          indicatorWeight: 3,
          labelColor: const Color(0xFF00E5FF),
          unselectedLabelColor: Colors.white60,
          labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          tabs: [
            Tab(text: 'Müzik (${provider.audioList.length})'),
            Tab(text: 'Video (${provider.videoList.length})'),
            Tab(text: 'Klasörler (${provider.folderGroups.length})'),
            Tab(text: 'Favoriler (${provider.favoriteList.length})'),
          ],
        ),
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Hey Luna Durum Şeridi
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                color: const Color(0xFF141724),
                child: Row(
                  children: [
                    Icon(
                      provider.isListeningVoice ? Icons.record_voice_over : Icons.auto_awesome,
                      size: 15,
                      color: const Color(0xFFFF2E93),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        provider.lunaStatusText,
                        style: const TextStyle(fontSize: 12, color: Colors.white70),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (provider.selectedFolderFilter != null)
                      GestureDetector(
                        onTap: () => provider.setFolderFilter(null),
                        child: Chip(
                          label: Text(
                            '${provider.selectedFolderFilter} ✕',
                            style: const TextStyle(fontSize: 11),
                          ),
                          backgroundColor: const Color(0xFF00E5FF).withOpacity(0.2),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _MediaListView(items: provider.audioList, isVideoTab: false),
                    _MediaListView(items: provider.videoList, isVideoTab: true),
                    _FolderGridView(
                      onFolderSelected: (folderName) {
                        provider.setFolderFilter(folderName);
                        _tabController.animateTo(0);
                      },
                    ),
                    _MediaListView(items: provider.favoriteList, isVideoTab: false),
                  ],
                ),
              ),
            ],
          ),

          // LARK PLAYER İMZASI: YÜZEN MİNİ OYNATICI (FLOATING PILL PLAYER)
          if (provider.currentItem != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 14,
              child: _LarkFloatingMiniPlayer(
                onTapExpand: () {
                  Navigator.of(context).push(
                    PageRouteBuilder(
                      pageBuilder: (_, __, ___) => const LarkFullPlayerScreen(),
                      transitionsBuilder: (_, anim, __, child) {
                        return SlideTransition(
                          position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                              .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
                          child: child,
                        );
                      },
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

// ============================================================================
// LİSTE VE KLASÖR GÖRÜNÜMLERİ
// ============================================================================
class _MediaListView extends StatelessWidget {
  final List<MediaItem> items;
  final bool isVideoTab;

  const _MediaListView({required this.items, required this.isVideoTab});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LunaPlayerProvider>();

    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isVideoTab ? Icons.video_library_outlined : Icons.music_off_rounded,
              size: 56,
              color: Colors.white24,
            ),
            const SizedBox(height: 12),
            Text(
              provider.isScanning
                  ? 'Cihazdaki medya dosyaları otomatik taranıyor...'
                  : 'Henüz dosya bulunamadı. Sağ üstten taramayı yenileyin.',
              style: const TextStyle(color: Colors.white54),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(top: 6, bottom: 96),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final isCurrent = provider.currentItem?.path == item.path;

        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          leading: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                colors: item.type == MediaType.video
                    ? [const Color(0xFFFF2E93), const Color(0xFF7B2CBF)]
                    : [const Color(0xFF1E2438), const Color(0xFF2B3554)],
              ),
              border: isCurrent
                  ? Border.all(color: const Color(0xFF00E5FF), width: 1.5)
                  : null,
            ),
            child: Icon(
              item.type == MediaType.video
                  ? Icons.play_circle_fill_rounded
                  : (isCurrent ? Icons.equalizer_rounded : Icons.music_note_rounded),
              color: isCurrent ? const Color(0xFF00E5FF) : Colors.white,
            ),
          ),
          title: Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
              color: isCurrent ? const Color(0xFF00E5FF) : Colors.white,
              fontSize: 14.5,
            ),
          ),
          subtitle: Text(
            '${item.artist} • ${item.folderName}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          trailing: IconButton(
            icon: Icon(
              item.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: item.isFavorite ? const Color(0xFFFF2E93) : Colors.white38,
              size: 20,
            ),
            onPressed: () => provider.toggleFavorite(item),
          ),
          onTap: () => provider.playFromList(items, index),
        );
      },
    );
  }
}

class _FolderGridView extends StatelessWidget {
  final ValueChanged<String> onFolderSelected;

  const _FolderGridView({required this.onFolderSelected});

  @override
  Widget build(BuildContext context) {
    final groups = context.watch<LunaPlayerProvider>().folderGroups;
    final keys = groups.keys.toList();

    return ListView.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 96),
      itemCount: keys.length,
      itemBuilder: (context, idx) {
        final folder = keys[idx];
        final count = groups[folder]!.length;
        return ListTile(
          leading: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: const Color(0xFF1A1E2E),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.folder_rounded, color: Color(0xFF00E5FF)),
          ),
          title: Text(folder, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text('$count medya dosyası', style: const TextStyle(color: Colors.white54, fontSize: 12)),
          trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
          onTap: () => onFolderSelected(folder),
        );
      },
    );
  }
}

// ============================================================================
// LARK PLAYER YÜZEN MİNİ OYNATICI (ALT HAP ÇUBUK + DÖNER DİSK)
// ============================================================================
class _LarkFloatingMiniPlayer extends StatefulWidget {
  final VoidCallback onTapExpand;

  const _LarkFloatingMiniPlayer({required this.onTapExpand});

  @override
  State<_LarkFloatingMiniPlayer> createState() => _LarkFloatingMiniPlayerState();
}

class _LarkFloatingMiniPlayerState extends State<_LarkFloatingMiniPlayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinCtrl;

  @override
  void initState() {
    super.initState();
    _spinCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 10))..repeat();
  }

  @override
  void dispose() {
    _spinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LunaPlayerProvider>();
    final item = provider.currentItem!;
    if (provider.isPlaying && !_spinCtrl.isAnimating) {
      _spinCtrl.repeat();
    } else if (!provider.isPlaying && _spinCtrl.isAnimating) {
      _spinCtrl.stop();
    }

    final totalMs = provider.duration.inMilliseconds;
    final progress = totalMs > 0
        ? (provider.position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return GestureDetector(
      onTap: widget.onTapExpand,
      child: Container(
        height: 66,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(34),
          gradient: const LinearGradient(
            colors: [Color(0xFF1C2033), Color(0xFF261D36)],
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF00E5FF).withOpacity(0.18),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
          border: Border.all(color: Colors.white12),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(34),
          child: Stack(
            children: [
              // Alt kısımda ince neon ilerleme çizgisi
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 2.5,
                  backgroundColor: Colors.transparent,
                  valueColor: const AlwaysStoppedAnimation(Color(0xFF00E5FF)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    RotationTransition(
                      turns: _spinCtrl,
                      child: Container(
                        width: 46,
                        height: 46,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: SweepGradient(
                            colors: [
                              Color(0xFF00E5FF),
                              Color(0xFFFF2E93),
                              Color(0xFF11131D),
                              Color(0xFF00E5FF),
                            ],
                          ),
                        ),
                        child: Center(
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(0xFF0D0E15),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            item.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white60, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        provider.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill,
                        color: const Color(0xFF00E5FF),
                        size: 36,
                      ),
                      onPressed: provider.togglePlayPause,
                    ),
                    IconButton(
                      icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 28),
                      onPressed: provider.playNext,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// LARK PLAYER TAM EKRAN OYNATICI (SES PLAK ANİMASYONU + VİDEO EKRANI)
// ============================================================================
class LarkFullPlayerScreen extends StatelessWidget {
  const LarkFullPlayerScreen({super.key});

  String _formatDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LunaPlayerProvider>();
    final item = provider.currentItem;

    if (item == null) {
      return const Scaffold(body: Center(child: Text('Medya seçilmedi')));
    }

    final maxSec = math.max(1.0, provider.duration.inSeconds.toDouble());
    final curSec = provider.position.inSeconds.toDouble().clamp(0.0, maxSec);

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF191D32), Color(0xFF0D0E15), Color(0xFF211326)],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
            child: Column(
              children: [
                // Üst Bar
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Column(
                      children: [
                        Text(
                          item.type == MediaType.video ? 'VİDEO OYNATICI' : 'ŞU AN ÇALIYOR',
                          style: const TextStyle(
                            fontSize: 11,
                            letterSpacing: 1.5,
                            color: Color(0xFF00E5FF),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          item.folderName,
                          style: const TextStyle(fontSize: 12, color: Colors.white54),
                        ),
                      ],
                    ),
                    // Hız Kontrol Butonu (1.0x / 1.25x / 1.5x / 2.0x)
                    TextButton(
                      onPressed: provider.cycleSpeed,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF00E5FF)),
                        ),
                        child: Text(
                          '${provider.playbackSpeed}x',
                          style: const TextStyle(
                            color: Color(0xFF00E5FF),
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const Spacer(),

                // Orta Alan: Video ise VideoPlayer, Müzik ise Neon Vinil Plak
                if (item.type == MediaType.video &&
                    provider.videoController != null &&
                    provider.videoController!.value.isInitialized)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: AspectRatio(
                      aspectRatio: provider.videoController!.value.aspectRatio,
                      child: VideoPlayer(provider.videoController!),
                    ),
                  )
                else
                  Container(
                    width: 250,
                    height: 250,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const SweepGradient(
                        colors: [
                          Color(0xFF00E5FF),
                          Color(0xFFFF2E93),
                          Color(0xFF151828),
                          Color(0xFF00E5FF),
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFFF2E93).withOpacity(0.28),
                          blurRadius: 36,
                          spreadRadius: 4,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Container(
                        width: 195,
                        height: 195,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFF11131F),
                        ),
                        child: const Icon(
                          Icons.album_rounded,
                          size: 96,
                          color: Color(0xFF00E5FF),
                        ),
                      ),
                    ),
                  ),

                const Spacer(),

                // Şarkı / Video Başlığı & Favori Kalbi
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item.artist,
                            style: const TextStyle(color: Colors.white60, fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        item.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                        color: item.isFavorite ? const Color(0xFFFF2E93) : Colors.white70,
                        size: 30,
                      ),
                      onPressed: () => provider.toggleFavorite(item),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // İlerleme Çubuğu (Slider)
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: const Color(0xFF00E5FF),
                    inactiveTrackColor: Colors.white12,
                    thumbColor: const Color(0xFFFF2E93),
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  ),
                  child: Slider(
                    value: curSec,
                    max: maxSec,
                    onChanged: (val) => provider.seekTo(Duration(seconds: val.toInt())),
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_formatDuration(provider.position),
                          style: const TextStyle(color: Colors.white54, fontSize: 12)),
                      Text(_formatDuration(provider.duration),
                          style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                // Oynatma Kontrolleri (Karıştır, Önceki, Oynat/Duraklat, Sonraki, Tekrarla)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.shuffle_rounded,
                        color: provider.isShuffle ? const Color(0xFF00E5FF) : Colors.white54,
                      ),
                      onPressed: provider.toggleShuffle,
                    ),
                    IconButton(
                      icon: const Icon(Icons.skip_previous_rounded, size: 40),
                      onPressed: provider.playPrevious,
                    ),
                    GestureDetector(
                      onTap: provider.togglePlayPause,
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [Color(0xFF00E5FF), Color(0xFFFF2E93)],
                          ),
                        ),
                        child: Icon(
                          provider.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: Colors.black,
                          size: 42,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.skip_next_rounded, size: 40),
                      onPressed: provider.playNext,
                    ),
                    IconButton(
                      icon: Icon(
                        provider.repeatMode == RepeatMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        color: provider.repeatMode != RepeatMode.none
                            ? const Color(0xFF00E5FF)
                            : Colors.white54,
                      ),
                      onPressed: provider.cycleRepeatMode,
                    ),
                  ],
                ),

                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
