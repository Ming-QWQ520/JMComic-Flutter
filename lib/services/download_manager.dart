import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/protocol/jm_api.dart';
import '../core/protocol/models.dart';
import '../core/utils/scramble.dart';
import 'storage_service.dart';

/// 下载任务状态。
enum DownloadStatus { waiting, running, paused, done, error }

/// 单章下载任务（对齐 qt download_item）。
class DownloadTask extends ChangeNotifier {
  DownloadTask({
    required this.albumId,
    required this.albumName,
    required this.epsId,
    required this.epsName,
    required this.imageUrls,
    required this.scrambleId,
    this.epsSort = '',
    this.isSeriesChapter = false,
  });

  final String albumId;
  final String albumName;
  final String epsId;
  final String epsName;

  /// 章节序号（服务端 series.sort，用于生成 [1]、[2] 章节文件夹名）。
  final String epsSort;

  /// 是否按多章节作品的章节入队（v0.1.5 修复：多章节漫画的第 1 章
  /// epsId 恒等于漫画 ID，仅凭 epsId == albumId 判定会把它错存为
  /// 平铺布局——必须由入队方显式声明）。
  final bool isSeriesChapter;
  final List<String> imageUrls;
  final int scrambleId;

  int completed = 0;
  DownloadStatus status = DownloadStatus.waiting;
  String error = '';

  double get progress =>
      imageUrls.isEmpty ? 0 : completed / imageUrls.length;

  bool get isDone => status == DownloadStatus.done;

  void tick() {
    completed++;
    notifyListeners();
  }

  void setStatus(DownloadStatus s, [String msg = '']) {
    status = s;
    error = msg;
    notifyListeners();
  }

  /// 章节文件夹名：纯数字序号（v0.1.5 需求：[编号] > [1]、[2]）；
  /// 无序号的命名章节（番外篇等）用去非法字符后的章节名兜底。
  String get folderName {
    final sort = epsSort.trim();
    if (RegExp(r'^\d+$').hasMatch(sort)) return sort;
    final digitsInName = RegExp(r'(\d+)').firstMatch(epsName)?.group(1);
    if (digitsInName != null && RegExp(r'^\d+$').hasMatch(digitsInName)) {
      return digitsInName;
    }
    final sanitized = epsName
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|.\s]'), '')
        .replaceAll(RegExp(r'[第话話回]'), '');
    return sanitized.isEmpty ? epsId : sanitized;
  }
}

/// 漫画专辑本地元信息。
///
/// v0.1.5 目录结构（需求：多章节下载按 [编号] > [1]、[2] 分类）：
/// - 单章节漫画：`{base}/{漫画号}/图片.jpg` + `meta.json`（平铺，
///   与旧版完全一致，兼容不受影响）；
/// - 多章节漫画：`{base}/{漫画号}/{章节序号}/图片.jpg`，每章一个
///   数字命名的子文件夹（[1]、[2]…），文件夹内有各自 meta.json；
///   专辑根的 meta.json 记录章节顺序（chapters 列表），本地书架
///   按漫画分组、离线阅读按章节顺序连续拼接。
@immutable
class AlbumMeta {
  const AlbumMeta({
    required this.albumId,
    required this.albumName,
    required this.chapters,
  });

  final String albumId;
  final String albumName;

  /// 按下载顺序记录的章节（含文件夹名与完成态）。
  final List<AlbumChapterMeta> chapters;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'albumId': albumId,
        'albumName': albumName,
        'chapters': chapters
            .map((AlbumChapterMeta c) => <String, dynamic>{
                  'id': c.id,
                  'name': c.name,
                  'sort': c.sort,
                  'folder': c.folder,
                  'pages': c.pages,
                  'done': c.done,
                })
            .toList(),
      };

  static AlbumMeta? fromMap(Map<String, dynamic> m) {
    final id = m['albumId']?.toString() ?? '';
    if (id.isEmpty) return null;
    final chapters = <AlbumChapterMeta>[];
    final raw = m['chapters'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map<String, dynamic>) {
          chapters.add(AlbumChapterMeta(
            id: e['id']?.toString() ?? '',
            name: e['name']?.toString() ?? '',
            sort: e['sort']?.toString() ?? '',
            folder: e['folder']?.toString() ?? '',
            pages: (e['pages'] as num?)?.toInt() ?? 0,
            done: e['done'] as bool? ?? false,
          ));
        }
      }
    }
    return AlbumMeta(
        albumId: id, albumName: m['albumName']?.toString() ?? '', chapters: chapters);
  }

  /// 章节排序键：优先序号（sort/名称数字），无数字的（番外篇等）
  /// 按下载顺序垫底。
  int _sortKey(AlbumChapterMeta c) {
    final mo = RegExp(r'(\d+)').firstMatch(c.sort) ??
        RegExp(r'(\d+)').firstMatch(c.name) ??
        RegExp(r'(\d+)').firstMatch(c.folder);
    return int.tryParse(mo?.group(1) ?? '') ?? 0;
  }

  /// 排好序的章节（整本连续阅读的顺序）。
  List<AlbumChapterMeta> get orderedChapters {
    final sorted = <int, List<AlbumChapterMeta>>{};
    for (final c in chapters) {
      final key = _sortKey(c);
      (sorted[key] ??= <AlbumChapterMeta>[]).add(c);
    }
    final keys = sorted.keys.toList()
      ..sort((int a, int b) {
        // 0（无数字键）排到最后，其余按数字升序。
        if (a == 0) return 1;
        if (b == 0) return -1;
        return a.compareTo(b);
      });
    final out = <AlbumChapterMeta>[];
    for (final k in keys) {
      out.addAll(sorted[k]!);
    }
    return out;
  }

  /// 是否包含某章节且该章节已完成。
  bool isChapterDone(String epsId) => chapters.any(
      (AlbumChapterMeta c) => c.id == epsId && c.done);
}

/// 专辑内单章的元信息。
@immutable
class AlbumChapterMeta {
  const AlbumChapterMeta({
    required this.id,
    required this.name,
    required this.sort,
    required this.pages,
    required this.done,
    this.folder = '',
  });

  final String id;
  final String name;
  final String sort;

  /// 章节子文件夹名（[1]、[2]…；空 = 单章节平铺布局）。
  final String folder;
  final int pages;
  final bool done;
}

/// 本地下载管理器（对齐 tonquer/JMComic-qt 下载体系）。
///
/// - 目录结构：`{下载位置}/{漫画号}/`；多章节漫画在漫画号文件夹中
///   为每章创建 [1]、[2]… 子文件夹（v0.1.5 需求）；单章节图片平铺；
/// - Windows 默认：`exe所在目录\download\{漫画号}\`（绿色便携）；
/// - 下载位置可在设置中修改（持久化）；其他平台回退应用文档目录；
/// - 首次使用前自动检查/申请存储权限（详见 [StorageService]）；
/// - 并发下载数（对齐 qt DownloadThreadNum = 5）；
/// - 下载后自动乱序还原为可直读图片（对齐 qt SegmentationPictureToDisk），
///   切片数以章节 ID 计算（对齐官方 2.1.15）；
/// - 支持暂停/继续/删除与本地离线阅读；
/// - 兼容历史布局：v0.1.3 `{漫画号}/{章节ID}/`、v0.1.4 `{epsId}_i.jpg`
///   前缀平铺与旧 documents/commics 布局均可读取。
class DownloadManager extends ChangeNotifier {
  DownloadManager._internal();
  static final DownloadManager instance = DownloadManager._internal();

  final List<DownloadTask> tasks = <DownloadTask>[];

  /// 并发下载数（对齐 qt config.DownloadThreadNum）。
  int concurrent = 5;

  /// 单任务内图片并行数（提速关键：此前单任务串行下载，
  /// 单章节漫画只有 1 个任务 → 网络吞吐利用率极低，体感很慢）。
  int imageConcurrency = 4;

  bool _running = false;
  Directory? _baseDir;

  /// 用户自定义下载根目录（设置页修改，持久化于 LocalStore）。
  String customBasePath = '';

  /// Android 默认下载位置（公共下载目录下的 JM-Flutter 文件夹）。
  static const String androidDefaultBase =
      '/storage/emulated/0/Download/JM-Flutter';

  /// Windows 默认下载位置：exe 所在目录下的 download 文件夹。
  static String get windowsDefaultBase {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    return '$exeDir\\download';
  }

  /// 平台默认下载根目录（设置页展示用）。
  String get defaultBase {
    if (Platform.isAndroid) return androidDefaultBase;
    if (Platform.isWindows) return windowsDefaultBase;
    return '';
  }

  /// 当前生效的下载根目录路径（解析前也可用于 UI 展示）。
  String get basePath {
    if (customBasePath.trim().isNotEmpty) return customBasePath.trim();
    if (Platform.isAndroid) return androidDefaultBase;
    if (Platform.isWindows) return windowsDefaultBase;
    return ''; // 其他平台解析时回退应用文档目录
  }

  Future<Directory> baseDir() async {
    if (_baseDir != null) return _baseDir!;
    String path = basePath;
    if (path.isEmpty) {
      final docs = await getApplicationDocumentsDirectory();
      path = '${docs.path}/JM-Flutter';
    }
    final dir = Directory(path);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    _baseDir = dir;
    return dir;
  }

  /// 设置新的下载根目录（设置页调用）。
  Future<void> setBasePath(String path) async {
    customBasePath = path.trim();
    _baseDir = null; // 下次访问重新解析
    await baseDir();
  }

  /// 专辑目录：`{base}/{albumId}/`。
  String albumDirPath(Directory base, String albumId) =>
      '${base.path}/$albumId';

  /// 专辑级 meta.json 读写互斥（多章节并行完成时避免覆盖）。
  final Map<String, Future<void>> _metaWriteLocks = <String, Future<void>>{};

  Future<T> _withAlbumLock<T>(String albumId, Future<T> Function() body) {
    final prev = _metaWriteLocks[albumId] ?? Future<void>.value();
    final completer = Completer<void>();
    _metaWriteLocks[albumId] = completer.future;
    return prev.then((_) => body()).then<T>((T v) {
      completer.complete();
      return v;
    }, onError: (Object e, StackTrace st) {
      completer.complete();
      Error.throwWithStackTrace(e, st);
    });
  }

  /// 某章节是否已完整下载（新专辑 meta 或旧版章节 meta 任一命中）。
  Future<bool> isDownloaded(String albumId, String epsId) async {
    // 新布局：专辑 meta.json 中的章节完成记录。
    final meta = await _readAlbumMeta(albumId);
    if (meta != null && meta.isChapterDone(epsId)) return true;
    // 旧版布局兼容：{albumId}/{epsId}/meta.json（v0.1.3 多章节布局）
    // 与平铺 meta（仅单章节，epsId == albumId 时才算）。
    final legacy = await _readLegacyChapterMeta(albumId, epsId);
    if (legacy != null && (legacy['done'] as bool? ?? false)) {
      final single = epsId.isEmpty || epsId == albumId;
      if (single) return true;
    }
    return false;
  }

  /// 读取专辑级 meta（新布局）。
  Future<AlbumMeta?> _readAlbumMeta(String albumId) async {
    try {
      final dir = await baseDir();
      final f = File('${albumDirPath(dir, albumId)}/meta.json');
      if (!f.existsSync()) return null;
      final m = _readJsonFile(f);
      if (m == null || !m.containsKey('chapters')) return null;
      return AlbumMeta.fromMap(m);
    } catch (_) {
      return null;
    }
  }

  /// 读取旧版章节 meta：平铺 `{albumId}/meta.json`（无 chapters 字段）
  /// 或 `{albumId}/{epsId}/meta.json`，或 documents/commics 布局。
  Future<Map<String, dynamic>?> _readLegacyChapterMeta(
    String albumId,
    String epsId,
  ) async {
    try {
      final dir = await baseDir();
      final candidates = <String>[
        // 旧章节子目录（v0.1.3 及以前的多章节布局）。
        if (epsId.isNotEmpty && epsId != albumId)
          '${albumDirPath(dir, albumId)}/$epsId/meta.json',
        // 平铺 meta（单章节）。
        '${albumDirPath(dir, albumId)}/meta.json',
      ];
      for (final path in candidates) {
        final f = File(path);
        if (!f.existsSync()) continue;
        final m = _readJsonFile(f);
        // 排除新专辑 meta（含 chapters 字段，无 done/total 平铺语义）。
        if (m != null && !m.containsKey('chapters')) return m;
      }
      // 更旧版布局兼容：{documents}/commics/{albumId}/{epsId}/meta.json。
      final docs = await getApplicationDocumentsDirectory();
      final old = File('${docs.path}/commics/$albumId/$epsId/meta.json');
      if (old.existsSync()) return _readJsonFile(old);
      return null;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _readJsonFile(File f) {
    try {
      if (!f.existsSync()) return null;
      final m = jsonDecode(f.readAsStringSync());
      if (m is Map<String, dynamic>) return m;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 追加/更新专辑 meta 中某章节的完成记录（带锁，防并行覆盖）。
  Future<void> _writeAlbumChapter(
    String albumId,
    String albumName,
    String epsId,
    String epsName,
    String epsSort,
    String folder,
    int pages, {
    required bool done,
  }) async {
    await _withAlbumLock(albumId, () async {
      final dir = await baseDir();
      final f = File('${albumDirPath(dir, albumId)}/meta.json');
      final raw = _readJsonFile(f) ?? <String, dynamic>{};
      final meta = (raw.containsKey('chapters')
              ? AlbumMeta.fromMap(raw)
              : null) ??
          AlbumMeta(albumId: albumId, albumName: albumName, chapters: <AlbumChapterMeta>[]);
      final chapters = <AlbumChapterMeta>[...meta.chapters];
      final idx = chapters.indexWhere((AlbumChapterMeta c) => c.id == epsId);
      final entry = AlbumChapterMeta(
        id: epsId,
        name: epsName,
        sort: epsSort,
        folder: folder,
        pages: pages,
        done: done,
      );
      if (idx >= 0) {
        chapters[idx] = entry;
      } else {
        chapters.add(entry);
      }
      final next = AlbumMeta(
        albumId: albumId,
        albumName: albumName.isNotEmpty ? albumName : meta.albumName,
        chapters: chapters,
      );
      await f.writeAsString(jsonEncode(next.toMap()), flush: true);
    });
  }

  /// 读取本地章节图片文件列表（本地离线阅读）。
  ///
  /// - [epsId] 为空：整本漫画按章节顺序连续拼接（本地书架整本阅读）；
  /// - [epsId] 非空：仅该章节的图片（下载任务卡「离线阅读」入口）。
  ///
  /// 兼容顺序：v0.1.5 章节文件夹 → v0.1.4 章节ID前缀平铺 →
  /// v0.1.3 章节子目录 → 平铺（单章节） → documents/commics。
  Future<List<File>> localImages(String albumId, [String? epsId]) async {
    final dir = await baseDir();

    // ---------- 新布局：专辑级 chapters meta ----------
    final meta = await _readAlbumMeta(albumId);
    if (meta != null && meta.chapters.isNotEmpty) {
      final chapters = <AlbumChapterMeta>[...meta.orderedChapters];
      // v0.1.4 数据兼容：多章漫画的第 1 章（epsId == albumId）当时按
      // 平铺保存且不进专辑 meta —— 存在平铺 meta 时补一个合成章节
      // 条目（排最前），保证旧数据整本阅读完整。
      if (!chapters.any((AlbumChapterMeta c) => c.id == albumId)) {
        final flat = _readJsonFile(
            File('${albumDirPath(dir, albumId)}/meta.json'));
        if (flat != null &&
            !flat.containsKey('chapters') &&
            (flat['done'] as bool? ?? false)) {
          final pages = flat['total'] as int? ?? 0;
          if (pages > 0) {
            chapters.insert(
              0,
              AlbumChapterMeta(
                id: albumId,
                name: flat['epsName']?.toString() ?? '第1话',
                sort: '1',
                folder: '',
                pages: pages,
                done: true,
              ),
            );
          }
        }
      }
      final out = <File>[];
      for (final c in chapters) {
        if (epsId != null && epsId.isNotEmpty && c.id != epsId) continue;
        // 命名优先级：v0.1.5 章节子文件夹 → v0.1.4 章节ID 前缀平铺 →
        // 平铺（章节 ID == 漫画 ID 且无文件夹，单章节 / 旧第 1 章）。
        final List<String> names;
        if (c.folder.isNotEmpty) {
          names = <String>[
            for (var i = 0; i < c.pages; i++) '${c.folder}/$i.jpg',
            for (var i = 0; i < c.pages; i++) '${c.id}_$i.jpg',
          ];
        } else if (c.id == albumId) {
          names = <String>[for (var i = 0; i < c.pages; i++) '$i.jpg'];
        } else {
          names = <String>[for (var i = 0; i < c.pages; i++) '${c.id}_$i.jpg'];
        }
        for (final name in names) {
          final f = File('${albumDirPath(dir, albumId)}/$name');
          if (f.existsSync()) out.add(f);
        }
        // 单章请求时，专辑 meta 命中即可返回该章图片。
        if (epsId != null && epsId.isNotEmpty && out.isNotEmpty) return out;
      }
      if (out.isNotEmpty) return out;
    }

    // ---------- 旧布局兼容 ----------
    final legacy = await _readLegacyChapterMeta(albumId, epsId ?? albumId);
    if (legacy != null) {
      final n = legacy['total'] as int? ?? 0;
      final e = epsId ?? legacy['epsId']?.toString() ?? albumId;
      final single = e.isEmpty || e == albumId;
      final epsDirs = <String>[
        if (single) albumDirPath(dir, albumId),
        if (!single) '${albumDirPath(dir, albumId)}/$e',
      ];
      for (final path in epsDirs) {
        final d = Directory(path);
        if (!d.existsSync()) continue;
        final out = <File>[];
        for (var i = 0; i < n; i++) {
          final f = File('${d.path}/$i.jpg');
          if (f.existsSync()) out.add(f);
        }
        if (out.isNotEmpty) return out;
      }
      // 更旧版 documents/commics。
      try {
        final docs = await getApplicationDocumentsDirectory();
        final d = Directory('${docs.path}/commics/$albumId/$e');
        if (d.existsSync()) {
          final out = <File>[];
          for (var i = 0; i < n; i++) {
            final f = File('${d.path}/$i.jpg');
            if (f.existsSync()) out.add(f);
          }
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }

    // 旧版多章节子目录整本扫描（v0.1.3 布局，无专辑 meta 时）。
    return _legacyChapterScan(dir, albumId, epsId);
  }

  /// 旧版 `{albumId}/{epsId}/` 章节子目录布局扫描。
  Future<List<File>> _legacyChapterScan(
    Directory base,
    String albumId,
    String? epsId,
  ) async {
    try {
      final albumDir = Directory(albumDirPath(base, albumId));
      if (!albumDir.existsSync()) return <File>[];
      final out = <File>[];

      int sortKey(Directory d, Map<String, dynamic>? meta) {
        final name = meta?['epsName']?.toString() ??
            d.path.split(Platform.pathSeparator).last;
        final mo = RegExp(r'(\d+)').firstMatch(name);
        return int.tryParse(mo?.group(1) ?? '') ?? 0;
      }

      if (epsId != null && epsId.isNotEmpty && epsId != albumId) {
        // 单章：直接读对应子目录的平铺图片。
        final d = Directory('${albumDir.path}/$epsId');
        if (!d.existsSync()) return <File>[];
        final meta = _readJsonFile(File('${d.path}/meta.json'));
        final n = (meta?['total'] as int?) ?? 0;
        for (var i = 0; i < n; i++) {
          final f = File('${d.path}/$i.jpg');
          if (f.existsSync()) out.add(f);
        }
        return out;
      }

      // 整本：按章节序拼接各子目录。
      final entries =
          <(int, Directory, Map<String, dynamic>)>[];
      for (final e in albumDir.listSync().whereType<Directory>()) {
        final meta = _readJsonFile(File('${e.path}/meta.json'));
        if (meta == null) continue; // 无 meta 的目录不是完整章节
        entries.add((sortKey(e, meta), e, meta));
      }
      entries.sort((a, b) => a.$1.compareTo(b.$1));
      for (final entry in entries) {
        final n = entry.$3['total'] as int? ?? 0;
        for (var i = 0; i < n; i++) {
          final f = File('${entry.$2.path}/$i.jpg');
          if (f.existsSync()) out.add(f);
        }
      }
      return out;
    } catch (_) {
      return <File>[];
    }
  }

  /// 添加整本下载（全部章节，对齐 qt download_all_view）。
  Future<void> addAlbum({
    required String albumId,
    required String albumName,
    required List<SeriesItem> series,
  }) async {
    for (final eps in series) {
      await addEps(
        albumId: albumId,
        albumName: albumName,
        epsId: eps.id,
        epsName: eps.name.isEmpty ? '第${eps.sort}话' : eps.name,
        epsSort: eps.sort,
        // 多章节作品：全部章节（含第 1 章）按 [1]、[2] 子文件夹保存。
        isSeriesChapter: true,
      );
    }
  }

  /// 添加单章下载（对齐 qt download_some_view）。
  ///
  /// 拉取章节图片列表后入队，由调度器按并发数执行。
  /// 首次使用前确保已具备存储权限（未授权时抛出可提示的异常）。
  Future<void> addEps({
    required String albumId,
    required String albumName,
    required String epsId,
    required String epsName,
    String epsSort = '',
    bool isSeriesChapter = false,
  }) async {
    // 存储权限：公共目录写入前提（Android）。
    if (!await StorageService.hasStorage()) {
      final granted = await StorageService.ensureStorage();
      if (!granted) {
        throw Exception('未授予存储权限：请在系统设置中允许"所有文件访问"后重试');
      }
    }
    // 已下载/已在队列则跳过
    if (await isDownloaded(albumId, epsId)) return;
    if (tasks.any((t) => t.albumId == albumId && t.epsId == epsId)) return;

    try {
      final read = await JmApi.instance.getComicRead(epsId);
      var sid = int.tryParse(read.scrambleId) ?? 0;
      if (sid == 0) {
        try {
          sid = await JmApi.instance.getScrambleId(epsId);
        } catch (_) {}
      }
      final urls = read.images.map((e) => e.image).toList();
      if (urls.isEmpty) return;
      final task = DownloadTask(
        albumId: albumId,
        albumName: albumName,
        epsId: epsId,
        epsName: epsName,
        epsSort: epsSort,
        isSeriesChapter: isSeriesChapter,
        imageUrls: urls,
        scrambleId: sid,
      );
      tasks.add(task);
      notifyListeners();
      _schedule();
    } catch (_) {
      rethrow;
    }
  }

  void pause(DownloadTask task) {
    if (task.status == DownloadStatus.running ||
        task.status == DownloadStatus.waiting) {
      task.setStatus(DownloadStatus.paused);
      notifyListeners();
    }
  }

  void resume(DownloadTask task) {
    if (task.status == DownloadStatus.paused ||
        task.status == DownloadStatus.error) {
      task.setStatus(DownloadStatus.waiting);
      notifyListeners();
      _schedule();
    }
  }

  Future<void> remove(DownloadTask task) async {
    task.setStatus(DownloadStatus.paused);
    tasks.remove(task);
    // 删除本地半成品：只清理该章节的文件/文件夹，
    // 避免误删同专辑其他章节的图片。
    await _removeChapterFiles(
      task.albumId,
      task.epsId,
      isSeriesChapter: task.isSeriesChapter,
    );
    notifyListeners();
  }

  /// 删除某章节在专辑目录中的文件与 meta 记录（不动其他章节）。
  Future<void> _removeChapterFiles(
    String albumId,
    String epsId, {
    required bool isSeriesChapter,
  }) async {
    try {
      final dir = await baseDir();
      final albumDir = Directory(albumDirPath(dir, albumId));
      if (albumDir.existsSync()) {
        // 仅无章节漫画的整本任务才整目录删除；多章漫画的第 1 章
        // （epsId == albumId）按章节子文件夹清理，绝不动整本。
        final single = !isSeriesChapter &&
            (epsId.isEmpty || epsId == albumId);
        if (single) {
          albumDir.deleteSync(recursive: true);
          return;
        }
        final meta = await _readAlbumMeta(albumId);
        String? folder;
        for (final c in meta?.chapters ?? const <AlbumChapterMeta>[]) {
          if (c.id == epsId) {
            folder = c.folder;
            break;
          }
        }
        for (final e in albumDir.listSync()) {
          final name = e.path.split(Platform.pathSeparator).last;
          if (e is Directory) {
            // v0.1.5 章节文件夹（[1]、[2]）与旧版章节子目录一并清理。
            if (name == epsId ||
                (folder != null && folder.isNotEmpty && name == folder)) {
              await e.delete(recursive: true);
            }
          } else if (e is File) {
            // v0.1.4 前缀平铺文件清理。
            if (name.startsWith('${epsId}_')) {
              await e.delete();
            }
          }
        }
      }
      // 更新 meta：移除该章节记录。
      await _withAlbumLock(albumId, () async {
        final f = File('${albumDirPath(dir, albumId)}/meta.json');
        if (!f.existsSync()) return;
        final raw = _readJsonFile(f);
        if (raw == null || !raw.containsKey('chapters')) return;
        final meta = AlbumMeta.fromMap(raw);
        if (meta == null) return;
        meta.chapters.removeWhere((AlbumChapterMeta c) => c.id == epsId);
        await f.writeAsString(jsonEncode(meta.toMap()), flush: true);
      });
    } catch (_) {}
  }

  void _schedule() {
    if (_running) return;
    _running = true;
    _pump();
  }

  Future<void> _pump() async {
    while (true) {
      final waiting =
          tasks.where((t) => t.status == DownloadStatus.waiting).toList();
      if (waiting.isEmpty) {
        _running = false;
        return;
      }
      // 并发执行（对齐 qt 多线程下载）
      final batch = waiting.take(concurrent).toList();
      await Future.wait(batch.map(_runTask));
      // 清理已完成任务留在列表（供查看），不自动移除
    }
  }

  Future<void> _runTask(DownloadTask task) async {
    task.setStatus(DownloadStatus.running);
    try {
      final dir = await baseDir();
      final albumDir = Directory(albumDirPath(dir, task.albumId));
      if (!albumDir.existsSync()) albumDir.createSync(recursive: true);
      // 章节目录：单章节平铺于 {albumId}/；多章节入 [1]、[2] 子文件夹
      //（v0.1.5 需求：下载多章时在 JM 号文件夹中按章创建子文件夹）。
      // 判定用入队方声明的 isSeriesChapter：多章漫画第 1 章的
      // epsId == albumId，不能仅凭 ID 相等判定为平铺。
      final single = !task.isSeriesChapter &&
          (task.epsId.isEmpty || task.epsId == task.albumId);
      final epsDir = single
          ? albumDir
          : Directory('${albumDir.path}/${task.folderName}')
            ..createSync(recursive: true);

      // v0.1.5 关键修复（图片割裂）：乱序判定与切片数的计算 ID 用
      // comic_read 请求 ID（章节 ID），官方 2.1.15 同款；旧实现用
      // 漫画 ID，多章节作品切片数算错导致图片横向割裂。
      final descrambleId = int.tryParse(task.epsId) ?? 0;
      final needScramble = Scramble.needScramble(descrambleId, task.scrambleId);

      // 任务内图片并行下载：多个 worker 抢占下一个未完成页码，
      // 文件按页码命名，写入顺序无需保证。
      var next = task.completed;
      var failedMsg = '';

      Future<void> worker() async {
        while (task.status != DownloadStatus.paused) {
          final i = next++;
          if (i >= task.imageUrls.length) return;
          final url = task.imageUrls[i];
          try {
            final raw = await JmApi.instance.downloadImage(url);
            Uint8List bytes = Uint8List.fromList(raw);
            final isGif = url.toLowerCase().endsWith('.gif');
            if (needScramble && !isGif) {
              final name = Scramble.filenameFromUrl(url);
              try {
                bytes = await Scramble.descramble(bytes, task.epsId, name);
              } catch (_) {
                // 还原失败用原图
              }
            }
            final f = File('${epsDir.path}/$i.jpg');
            await f.writeAsBytes(bytes, flush: true);
            task.tick();
          } catch (e) {
            // 单张失败：记录原因继续其余图片，最后标记任务可重试
            failedMsg = e.toString();
          }
        }
      }

      final n = imageConcurrency.clamp(1, 8);
      await Future.wait(
        List<Future<void>>.generate(n, (_) => worker()),
      );
      if (task.status == DownloadStatus.paused) return;

      if (task.completed < task.imageUrls.length) {
        // 存在未完成图片：标记失败并保留进度，可点击"继续"重试
        task.setStatus(
          DownloadStatus.error,
          failedMsg.isEmpty ? '部分图片下载失败，可点击"继续"重试' : failedMsg,
        );
        notifyListeners();
        return;
      }

      // 章节内 meta（旧格式：单章平铺写专辑根；多章写章节文件夹）。
      final chapterMeta = <String, dynamic>{
        'albumId': task.albumId,
        'albumName': task.albumName,
        'epsId': task.epsId,
        'epsName': task.epsName,
        'total': task.imageUrls.length,
        'done': true,
        'time': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      };
      await File('${epsDir.path}/meta.json')
          .writeAsString(jsonEncode(chapterMeta), flush: true);

      if (single) {
        // 单章节：专辑根 meta 即章节 meta（完全向后兼容旧版读取）。
      } else {
        // 多章节：专辑级 chapters meta 记录章节顺序与文件夹名。
        await _writeAlbumChapter(
          task.albumId,
          task.albumName,
          task.epsId,
          task.epsName,
          task.epsSort,
          task.folderName,
          task.imageUrls.length,
          done: true,
        );
      }
      task.setStatus(DownloadStatus.done);
      notifyListeners();
    } catch (e) {
      task.setStatus(DownloadStatus.error, e.toString());
      notifyListeners();
    }
  }
}

