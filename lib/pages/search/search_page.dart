import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/protocol/jm_api.dart';
import '../../core/protocol/models.dart';
import '../../state/app_state.dart';
import '../../widgets/album_grid.dart';
import '../../widgets/feedback.dart';
import '../../widgets/liquid_glass_sheet.dart';

/// 搜索页（v0.1.5 搜索机制对齐官方 2.1.15）。
///
/// - 搜索机制：提交后先请求 search 接口，响应含 redirect_aid 时直接
///   跳转对应漫画详情（官方 search thunk 同款流程），编号搜索与关键
///   词搜索走同一条链路，不再前端单独请求 album 详情；
/// - 编号搜索同样记录进搜索历史；
/// - 落地页：热门搜索（官方 hot_tags 接口，原「热门标签」更名）+
///   搜索历史（列表样式，不再用胶囊）；
/// - 排序与搜索类型收纳在右上角液态玻璃弹出框。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initialQuery = ''});

  final String initialQuery;

  /// 测试钩子：单元测试环境下置为 false 可禁用热门标签自动拉取
  /// （避免 widget 测试 FakeAsync 环境产生悬挂网络请求与 pending Timer）。
  @visibleForTesting
  static bool hotTagsFetchEnabled = true;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  AlbumGrid? _grid;
  String _keyword = '';
  String _order = 'mr';

  /// 热门搜索（官方 hot_tags 接口，失败时静默隐藏该区）。
  List<String> _serverHotTags = <String>[];

  /// 最近一次搜索的结果总数（服务端 total 字段）。
  String _total = '';

  /// 搜索类型（对齐官方 search thunk search_type）。
  String _searchType = '';

  /// 搜索中（redirect 判定期间禁重复提交）。
  bool _searching = false;

  static const Map<String, String> _searchTypes = <String, String>{
    '': '全部',
    'tag': '标签',
    'author': '作者',
    'work': '作品',
    'character': '角色',
  };

  static const Map<String, String> _orders = <String, String>{
    'mr': '最新',
    'mv': '最多点击',
    'mp': '最多图片',
    // JM 服务端搜索排序值 tf（total favorites）：收藏/爱心最多
    'tf': '收藏最多',
  };

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _ctrl.text = widget.initialQuery;
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
    // 静默拉取热门搜索（对齐官方 2.1.12+ FETCH_HOT_TAGS_THUNK，
    // 官方落地页将 hot_tags 作为「熱門成人主題/热门搜索」快捷入口）。
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadHotTags());
  }

  /// 拉取热门搜索（hot_tags），失败时静默隐藏。
  Future<void> _loadHotTags() async {
    if (!SearchPage.hotTagsFetchEnabled) return;
    try {
      final data = await JmApi.instance.getHotTags();
      if (!mounted) return;
      final tags = _extractTagNames(data);
      if (tags.isEmpty) return;
      setState(() => _serverHotTags = tags);
    } catch (_) {
      // 静默失败：热门搜索区整体隐藏
    }
  }

  /// 从 hot_tags 响应中宽松提取标签名列表。
  ///
  /// 兼容形态：[{id,name}] / {list:[{name}]} / {data:[{tag_name}]} /
  /// ["标签",...] / {list:["标签",...]}。
  static List<String> _extractTagNames(dynamic data) {
    List<dynamic> raw = const <dynamic>[];
    if (data is List) {
      raw = data;
    } else if (data is Map) {
      for (final key in const <String>['list', 'data', 'tags', 'hot_tags']) {
        final v = data[key];
        if (v is List) {
          raw = v;
          break;
        }
      }
    }
    final out = <String>[];
    for (final e in raw) {
      if (e is String && e.trim().isNotEmpty) {
        out.add(e.trim());
      } else if (e is Map) {
        final name = e['name'] ?? e['tag'] ?? e['tag_name'] ?? e['title'];
        if (name != null && name.toString().trim().isNotEmpty) {
          out.add(name.toString().trim());
        }
      }
      if (out.length >= 24) break; // 最多展示 24 个
    }
    return out;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 搜索（对齐官方 2.1.15 机制）：
  /// 1. 先请求 search 接口第 1 页；
  /// 2. 响应含 redirect_aid → 直接进入对应漫画详情（编号直达，
  ///    官方 search thunk 的 redirect 分支）；
  /// 3. 否则展示结果网格（注入首屏数据，网格从第 2 页续拉）；
  /// 4. 无论编号还是关键词搜索都记录进搜索历史。
  Future<void> _search([String? kw]) async {
    if (_searching) return;
    final k = (kw ?? _ctrl.text).trim();
    if (k.isEmpty) return;
    _focus.unfocus();
    setState(() => _searching = true);
    try {
      final r = await JmApi.instance.searchComic(
        k,
        1,
        order: _order,
        searchType: _searchType,
      );
      if (!mounted) return;
      // 官方机制：redirect_aid 直接跳详情。
      if (r.redirectAid.isNotEmpty) {
        await context.read<AppState>().addSearchHistory(k);
        if (!mounted) return;
        Navigator.pushNamed(context, '/album', arguments: r.redirectAid);
        return;
      }
      if (mounted) {
        setState(() {
          _keyword = k;
          _ctrl.text = k;
          _total = r.total;
          _grid = AlbumGrid(
            key: ValueKey<String>('search-$k-$_order-$_searchType'),
            fetchPage: _fetch,
            initialItems: r.content,
          );
        });
      }
      await context.read<AppState>().addSearchHistory(k);
    } catch (_) {
      // 首屏失败也要进入网格视图：网格自带的错误视图与重试能力
      // 比落地页提示更完整。
      if (!mounted) return;
      setState(() {
        _keyword = k;
        _ctrl.text = k;
        _total = '';
        _grid = AlbumGrid(
          key: ValueKey<String>('search-$k-$_order-$_searchType'),
          fetchPage: _fetch,
        );
      });
      await context.read<AppState>().addSearchHistory(k);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<List<SearchAlbum>?> _fetch(int page) async {
    // 异常直接抛给 AlbumGrid，展示真实错误详情。
    // （首屏第 1 页已在 _search 中预取并注入 initialItems；带注入的
    // 网格从第 2 页开始续拉，本方法不会收到 page 1。）
    final r = await JmApi.instance.searchComic(
      _keyword,
      page,
      order: _order,
      searchType: _searchType,
    );
    return r.content;
  }

  void _clear() {
    _focus.unfocus();
    setState(() {
      _ctrl.clear();
      _keyword = '';
      _total = '';
      _grid = null;
    });
  }

  /// 液态玻璃弹出框：排序 + 搜索类型（替代系统 PopupMenu）。
  /// 点击任一选项立即应用并关闭；正在搜索时重新发起搜索。
  Future<void> _showFilterPicker() async {
    final r = await LiquidGlassPicker.show(
      context,
      title: '排序与类型',
      titleIcon: Icons.tune_rounded,
      sections: <GlassSection<Object>>[
        GlassSection<Object>(
          id: 'order',
          title: '排序方式',
          selected: _order,
          options: <GlassOption<Object>>[
            for (final e in _orders.entries)
              GlassOption<Object>(e.key, e.value,
                  icon: e.key == 'mr'
                      ? Icons.schedule_rounded
                      : e.key == 'mv'
                          ? Icons.visibility_outlined
                          : e.key == 'mp'
                              ? Icons.image_outlined
                              : Icons.favorite_rounded),
          ],
        ),
        GlassSection<Object>(
          id: 'type',
          title: '搜索类型',
          selected: _searchType,
          options: <GlassOption<Object>>[
            for (final e in _searchTypes.entries)
              GlassOption<Object>(e.key, e.value,
                  icon: e.key.isEmpty ? Icons.apps_rounded : Icons.label_outline_rounded),
          ],
        ),
      ],
    );
    if (r == null || !mounted) return;
    if (r.sectionId == 'order') {
      setState(() => _order = r.value as String);
    } else if (r.sectionId == 'type') {
      setState(() => _searchType = r.value as String);
    } else {
      return;
    }
    if (_keyword.isNotEmpty) _search(_keyword);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final state = context.watch<AppState>();

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        title: _SearchField(
          controller: _ctrl,
          focusNode: _focus,
          onSubmitted: _search,
          onClear: _clear,
          searching: _searching,
        ),
        actions: [
          // 排序 + 搜索类型收纳进同一个液态玻璃弹出框（自定义样式，
          // 替代系统 PopupMenu：透明 + 毛玻璃 + 圆角高光）。
          IconButton(
            tooltip: '排序与类型',
            icon: const Icon(Icons.tune_rounded),
            onPressed: _showFilterPicker,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _grid != null
          ? Column(
              children: [
                if (_total.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Row(
                      children: [
                        // Flexible + ellipsis：长关键词不再把 Row 撑出溢出条纹。
                        Flexible(
                          child: Text(
                            '「$_keyword」',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.labelMedium?.copyWith(
                              color: cs.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '共 $_total 个结果',
                          style: tt.labelMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(child: _grid!),
              ],
            )
          : _buildLanding(state, cs, tt),
    );
  }

  /// 落地页：热门搜索（官方 hot_tags）+ 搜索历史（列表样式）。
  Widget _buildLanding(AppState state, ColorScheme cs, TextTheme tt) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_serverHotTags.isNotEmpty) ...<Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: SectionHeader(title: '热门搜索')),
              Icon(Icons.local_fire_department_rounded,
                  size: 16, color: cs.primary),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _serverHotTags
                .map(
                  (String h) => ActionChip(
                    label: Text(h),
                    labelStyle: const TextStyle(fontSize: 12.5),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _ctrl.text = h;
                      _search(h);
                    },
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 20),
        ],
        if (state.searchHistory.isNotEmpty) ...<Widget>[
          Row(
            children: [
              Expanded(child: SectionHeader(title: '搜索历史')),
              IconButton(
                tooltip: '清空历史',
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: cs.onSurfaceVariant,
                ),
                onPressed: () => context.read<AppState>().clearSearchHistory(),
              ),
            ],
          ),
          // 搜索历史：列表样式（每行一个关键词，右侧删除，点击即搜）。
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: <Widget>[
                for (var i = 0; i < state.searchHistory.length; i++)
                  _historyRow(context, i, state.searchHistory[i], cs),
              ],
            ),
          ),
        ],
        if (state.searchHistory.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(
              '输入名称 / 作者 / 标签搜索；输入漫画编号（纯数字）可直接打开详情页',
              style: tt.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.6,
              ),
            ),
          ),
      ],
    );
  }

  /// 历史列表行：点击搜索、右侧删除按钮单条移除。
  Widget _historyRow(BuildContext context, int index, String h, ColorScheme cs) {
    final app = context.read<AppState>();
    return Column(
      children: <Widget>[
        if (index > 0)
          Divider(
            height: 1,
            indent: 44,
            endIndent: 12,
            color: cs.outlineVariant.withValues(alpha: 0.35),
          ),
        ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
          leading: Icon(Icons.history_rounded,
              size: 20, color: cs.onSurfaceVariant),
          title: Text(
            h,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5),
          ),
          trailing: IconButton(
            tooltip: '删除该条',
            icon: Icon(Icons.close_rounded,
                size: 17, color: cs.onSurfaceVariant),
            onPressed: () async {
              await app.removeSearchHistory(h);
            },
          ),
          onTap: () {
            _ctrl.text = h;
            _search(h);
          },
        ),
      ],
    );
  }
}

/// 搜索输入框（圆角填充样式）。
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.onSubmitted,
    required this.onClear,
    this.searching = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      textInputAction: TextInputAction.search,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        hintText: '搜索名称 / 作者 / 编号',
        prefixIcon: Icon(Icons.search_rounded, color: cs.onSurfaceVariant),
        suffixIcon: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (searching)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: Padding(
                    padding: EdgeInsets.all(2),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              if (controller.text.isNotEmpty)
                IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                  onPressed: onClear,
                ),
            ],
          ),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(100),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(100),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(100),
          borderSide: BorderSide(color: cs.primary, width: 1.2),
        ),
        filled: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      ),
    );
  }
}
