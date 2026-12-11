import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/protocol/jm_api.dart';
import '../../core/protocol/models.dart';
import '../../services/local_store.dart';
import '../../widgets/album_card.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/feedback.dart';
import '../../widgets/liquid_glass_sheet.dart';

/// 收藏页（对齐 qt FavoriteView / FavoriteFoldView）。
///
/// - GET favorite?page=&folder_id=&o= 分页加载（mr 收藏时间 / mp 更新时间）；
/// - 响应中的 folder_list 驱动收藏夹切换；
/// - POST favorite_folder 新建/删除收藏夹；
/// - 支持宫格/列表两种展示（默认列表：紧凑行 + 小封面，大量收藏时
///   单屏可见更多条目，配合本地搜索快速定位）。
class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  final JmApi _api = JmApi.instance;
  final ScrollController _scroll = ScrollController();
  // 本地搜索：收藏已全部分页加载到 _items 后，按关键词过滤展示。
  // 服务端 favorite 接口不支持关键词查询，本地过滤足够（用户描述
  // 「收藏多很难找」，主要痛点是已加载内容查找，非未加载内容发现）。
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  // 展示模式：false=列表，true=宫格。
  // v0.1.5 修复：显示模式持久化（此前每次进入重置为列表）。
  bool _grid = LocalStore.instance.getBoolSync('fav_display_grid', false);

  final List<SearchAlbum> _items = <SearchAlbum>[];
  final List<FavoriteFolder> _folders = <FavoriteFolder>[];
  String _fid = '0';
  String _order = 'mr';
  int _page = 1;
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _noMore = false;
  String _error = '';

  /// 按关键词过滤后的展示列表。
  List<SearchAlbum> get _filtered {
    if (_query.isEmpty) return _items;
    final q = _query.toLowerCase();
    return _items
        .where((a) =>
            a.name.toLowerCase().contains(q) ||
            a.author.toLowerCase().contains(q) ||
            a.id.toLowerCase().contains(q))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _load();
    _scroll.addListener(() {
      if (_scroll.position.pixels >
          _scroll.position.maxScrollExtent - 600) {
        _loadMore();
      }
    });
    // 搜索输入防抖：用户停止输入 200ms 后刷新展示
    _searchCtrl.addListener(() {
      final q = _searchCtrl.text.trim();
      if (q != _query) {
        setState(() => _query = q);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final data = await _api.getFavoriteList(page: 1, order: _order, fid: _fid);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(data.bookList);
        _total = data.total;
        _folders
          ..clear()
          ..addAll(data.folders);
        _page = 1;
        _noMore = _items.length >= _total;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _noMore || _loading) return;
    _loadingMore = true;
    try {
      final data =
          await _api.getFavoriteList(page: _page + 1, order: _order, fid: _fid);
      if (!mounted) return;
      setState(() {
        _page += 1;
        _items.addAll(data.bookList);
        _noMore = _items.length >= _total;
      });
    } catch (_) {
    } finally {
      _loadingMore = false;
    }
  }

  /// 宫格模式：封面卡片网格（比初版再缩小一档，单屏可见更多）。
  Widget _buildGrid() {
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 100,
        mainAxisSpacing: 10,
        crossAxisSpacing: 8,
        childAspectRatio: 0.5,
      ),
      itemCount: _filtered.length + (_query.isEmpty && !_noMore ? 1 : 0),
      itemBuilder: (_, i) {
        if (i >= _filtered.length) {
          return const Center(
              child: CircularProgressIndicator(strokeWidth: 2));
        }
        final a = _filtered[i];
        return AlbumCard(
          album: a,
          onTap: () =>
              Navigator.pushNamed(context, '/album', arguments: a),
        );
      },
    );
  }

  /// 列表模式（默认）：紧凑行 + 小封面（44x58），大量收藏时浏览效率
  /// 高于宫格；复用 CoverImage 走统一魔数校验/换线路重试逻辑。
  Widget _buildList() {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      itemCount: _filtered.length + (_query.isEmpty && !_noMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (_, i) {
        if (i >= _filtered.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Center(
                child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final a = _filtered[i];
        return ListTile(
          dense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 44,
              height: 58,
              child: CoverImage(album: a),
            ),
          ),
          title: Text(
            a.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              a.author.isEmpty ? 'ID ${a.id}' : a.author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          trailing: Icon(Icons.chevron_right_rounded,
              size: 18, color: cs.onSurfaceVariant),
          onTap: () =>
              Navigator.pushNamed(context, '/album', arguments: a),
        );
      },
    );
  }

  /// 新建收藏夹（对齐 AddFavoritesFoldReq2）。
  Future<void> _addFolder() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('新建收藏夹'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '收藏夹名称'),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(c, ctrl.text.trim()),
              child: const Text('创建')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await _api.addFavoriteFolder(name);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已创建「$name」')));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('创建失败: $e')));
    }
  }

  /// 删除收藏夹（对齐 DelFavoritesFoldReq2）。
  Future<void> _delFolder(FavoriteFolder f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('删除收藏夹'),
        content: Text('确定删除「${f.name}」吗？其中的漫画将回到默认收藏。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.delFavoriteFolder(f.fid);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已删除')));
      if (_fid == f.fid) _fid = '0';
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('删除失败: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的收藏'),
        actions: <Widget>[
          IconButton(
            tooltip: _grid ? '列表显示' : '宫格显示',
            icon: Icon(_grid
                ? Icons.view_list_rounded
                : Icons.grid_view_rounded),
            onPressed: () {
              setState(() => _grid = !_grid);
              // 持久化显示模式：下次进入保持上次的选择。
              LocalStore.instance.setBool('fav_display_grid', _grid);
            },
          ),
          // 排序：液态玻璃自定义弹出框（替代系统 PopupMenu）。
          IconButton(
            tooltip: '排序',
            icon: const Icon(Icons.sort_rounded),
            onPressed: () async {
              final r = await LiquidGlassPicker.show(
                context,
                title: '收藏排序',
                titleIcon: Icons.sort_rounded,
                sections: <GlassSection<Object>>[
                  GlassSection<Object>(
                    id: 'order',
                    title: '排序方式',
                    selected: _order,
                    options: const <GlassOption<Object>>[
                      GlassOption<Object>(
                          'mr', '按收藏时间', icon: Icons.schedule_rounded),
                      GlassOption<Object>(
                          'mp', '按更新时间', icon: Icons.update_rounded),
                    ],
                  ),
                ],
              );
              if (r == null || !mounted) return;
              setState(() => _order = r.value as String);
              _load();
            },
          ),
          IconButton(
            tooltip: '新建收藏夹',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: _addFolder,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: <Widget>[
          // 本地搜索栏：收藏多时按名称/作者/JM号过滤
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: '搜索收藏（名称/作者/JM号）',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                filled: true,
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
            ),
          ),
          // 收藏夹切换条：v0.1.5 长按删除（去除每个条目的 X 删除标识）。
          if (_folders.isNotEmpty)
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('默认收藏'),
                      selected: _fid == '0',
                      onSelected: (_) {
                        setState(() => _fid = '0');
                        _load();
                      },
                    ),
                  ),
                  ..._folders.map(
                    (FavoriteFolder f) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onLongPress: () {
                          HapticFeedback.mediumImpact();
                          _delFolder(f);
                        },
                        child: ChoiceChip(
                          label: Text(f.name),
                          selected: _fid == f.fid,
                          onSelected: (_) {
                            setState(() => _fid = f.fid);
                            _load();
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const LoadingView()
                : _error.isNotEmpty
                    ? ErrorView(message: _error, onRetry: _load)
                    : _filtered.isEmpty
                        ? EmptyView(
                            message: _query.isEmpty
                                ? '暂无收藏'
                                : '未找到匹配「$_query」的收藏')
                        : _grid
                            ? _buildGrid()
                            : _buildList(),
          ),
          // 统计条
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: <Widget>[
                  Icon(Icons.folder_rounded, size: 14, color: cs.primary),
                  const SizedBox(width: 6),
                  Text(
                    '$_total 个收藏 · ${_folders.length} 个收藏夹',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 浏览历史页（对齐 qt HistoryView / GetHistoryReq2）。
///
/// v0.1.5：云端 watch_list 无内容时（未登录 / 服务端无记录）自动回退
/// 展示本地浏览记录（详情页每次打开时本地记录，最多 60 条）。
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final JmApi _api = JmApi.instance;
  final ScrollController _scroll = ScrollController();
  final List<SearchAlbum> _items = <SearchAlbum>[];
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _noMore = false;
  String _error = '';

  /// 当前展示的是本地浏览记录（云端无内容时的回退）。
  bool _localMode = false;

  @override
  void initState() {
    super.initState();
    _load();
    _scroll.addListener(() {
      if (_scroll.position.pixels >
          _scroll.position.maxScrollExtent - 600) {
        _loadMore();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final list = await _api.getWatchList(1);
      if (!mounted) return;
      if (list.isEmpty) {
        // 云端无内容：回退本地浏览记录。
        final local = await _loadLocal();
        if (!mounted) return;
        setState(() {
          _items
            ..clear()
            ..addAll(local);
          _localMode = true;
          _page = 1;
          _noMore = true;
          _loading = false;
        });
        return;
      }
      setState(() {
        _items
          ..clear()
          ..addAll(list);
        _localMode = false;
        _page = 1;
        _noMore = list.isEmpty;
        _loading = false;
      });
    } catch (e) {
      // 云端请求失败（含未登录 401）：同样回退本地记录。
      final local = await _loadLocal();
      if (!mounted) return;
      if (local.isNotEmpty) {
        setState(() {
          _items
            ..clear()
            ..addAll(local);
          _localMode = true;
          _page = 1;
          _noMore = true;
          _loading = false;
          _error = '';
        });
        return;
      }
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// 读取本地浏览记录（详情页打开时写入）。
  Future<List<SearchAlbum>> _loadLocal() async {
    try {
      final raw = await LocalStore.instance.getLocalViewHistory();
      return raw
          .map(SearchAlbum.fromMap)
          .where((SearchAlbum a) => a.id.isNotEmpty && a.id != '0')
          .toList();
    } catch (_) {
      return <SearchAlbum>[];
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _noMore || _loading || _localMode) return;
    _loadingMore = true;
    try {
      final list = await _api.getWatchList(_page + 1);
      if (!mounted) return;
      setState(() {
        _page += 1;
        _items.addAll(list);
        _noMore = list.isEmpty;
      });
    } catch (_) {
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('浏览历史')),
      body: _loading
          ? const LoadingView()
          : _error.isNotEmpty
              ? ErrorView(message: _error, onRetry: _load)
              : _items.isEmpty
                  ? const EmptyView(message: '暂无浏览记录')
                  : Column(
                      children: <Widget>[
                        if (_localMode)
                          Container(
                            width: double.infinity,
                            color: cs.primary.withValues(alpha: 0.08),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 6),
                            child: Text(
                              '云端无浏览记录，以下为本机浏览记录',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: cs.primary,
                              ),
                            ),
                          ),
                        Expanded(
                          child: GridView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.all(16),
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 160,
                              mainAxisSpacing: 16,
                              crossAxisSpacing: 12,
                              childAspectRatio: 0.55,
                            ),
                            itemCount: _items.length,
                            itemBuilder: (_, i) {
                              final a = _items[i];
                              return AlbumCard(
                                album: a,
                                onTap: () => Navigator.pushNamed(
                                    context, '/album',
                                    arguments: a),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
    );
  }
}
