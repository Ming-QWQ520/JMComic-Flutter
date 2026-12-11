import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/protocol/jm_api.dart';
import '../../core/protocol/models.dart';
import '../../services/image_store.dart';
import '../../widgets/feedback.dart';

/// 深夜食堂页（对齐官方 2.1.15 / qt GetBlogsReq2 / GetBlogInfoReq2）。
///
/// v0.1.4 修复 Issue#1（深夜食堂里链接不到本子，也没法复制标题搜索）：
/// - 三大分区：深夜食堂（dinner）/ 游戏文库（raiders）/ 西斯话题（sis），
///   对齐官方 blogs.tab_items；
/// - 详情页渲染「相关文章」（related_blogs）与「文章推荐漫画」
///   （related_comics）：点击封面直达漫画详情（链接到本子）；
/// - 正文中的 JM 号 / 漫画链接自动识别为「正文中提到的漫画」快捷入口；
/// - 标题一键复制 / 一键搜索（AppBar 菜单 + 列表长按）；
/// - 正文长按可选择复制任意文字。
class BlogsPage extends StatefulWidget {
  const BlogsPage({super.key});

  @override
  State<BlogsPage> createState() => _BlogsPageState();
}

class _BlogsPageState extends State<BlogsPage> {
  final JmApi _api = JmApi.instance;
  final ScrollController _scroll = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();

  final List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  String _blogType = 'dinner';
  String _searchQuery = '';
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _noMore = false;
  String _error = '';

  /// 对齐官方 blogs.tab_items（官方 i18n：紳夜食堂/遊戲文庫/西斯話題）。
  static const Map<String, String> _blogTypes = <String, String>{
    'dinner': '深夜食堂',
    'raiders': '游戏文库',
    'sis': '西斯话题',
  };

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
    _searchCtrl.dispose();
    super.dispose();
  }

  dynamic _listOf(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      for (final k in const <String>['list', 'content', 'blogs', 'data']) {
        if (data[k] is List) return data[k];
      }
    }
    return const <dynamic>[];
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final data = await _api.getBlogs(
        blogType: _blogType,
        searchQuery: _searchQuery,
      );
      if (!mounted) return;
      final list = _listOf(data);
      setState(() {
        _items
          ..clear()
          ..addAll(_normalize(list));
        _page = 1;
        _noMore = list.isEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _noMore || _loading) return;
    _loadingMore = true;
    try {
      final data = await _api.getBlogs(
        blogType: _blogType,
        searchQuery: _searchQuery,
        page: _page + 1,
      );
      if (!mounted) return;
      final list = _listOf(data);
      setState(() {
        _page += 1;
        _items.addAll(_normalize(list));
        _noMore = list.isEmpty;
      });
    } catch (_) {
    } finally {
      _loadingMore = false;
    }
  }

  List<Map<String, dynamic>> _normalize(dynamic list) {
    final out = <Map<String, dynamic>>[];
    if (list is List) {
      for (final v in list) {
        if (v is Map<String, dynamic>) out.add(v);
      }
    }
    return out;
  }

  String _titleOf(Map<String, dynamic> m) =>
      (m['title'] ?? m['name'] ?? m['blog_title'] ?? '无标题').toString();

  String _idOf(Map<String, dynamic> m) =>
      (m['id'] ?? m['blog_id'] ?? m['BID'] ?? '').toString();

  String _subOf(Map<String, dynamic> m) =>
      (m['description'] ?? m['sub_title'] ?? m['addtime'] ?? '').toString();

  /// Issue#1 修复：标题可复制 / 可搜索（长按条目弹出快捷菜单）。
  Future<void> _showTitleActions(String title) async {
    HapticFeedback.mediumImpact();
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(c).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('复制标题'),
              onTap: () => Navigator.pop(c, 'copy'),
            ),
            ListTile(
              leading: const Icon(Icons.search_rounded),
              title: const Text('搜索该标题'),
              onTap: () => Navigator.pop(c, 'search'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: title));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('标题已复制')));
    } else if (action == 'search') {
      Navigator.pushNamed(context, '/search', arguments: title);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_blogTypes[_blogType] ?? '深夜食堂'),
        actions: <Widget>[
          PopupMenuButton<String>(
            tooltip: '分类',
            icon: const Icon(Icons.category_outlined),
            onSelected: (String v) {
              setState(() => _blogType = v);
              _load();
            },
            itemBuilder: (_) => _blogTypes.entries
                .map((MapEntry<String, String> e) => PopupMenuItem<String>(
                      value: e.key,
                      child: Text(e.value),
                    ))
                .toList(),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: <Widget>[
          // 搜索栏
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: TextField(
              controller: _searchCtrl,
              textInputAction: TextInputAction.search,
              onSubmitted: (String v) {
                _searchQuery = v.trim();
                _load();
              },
              decoration: InputDecoration(
                hintText: '搜索${_blogTypes[_blogType] ?? '深夜食堂'}…',
                prefixIcon:
                    Icon(Icons.search_rounded, color: cs.onSurfaceVariant),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(100),
                  borderSide: BorderSide.none,
                ),
                filled: true,
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const LoadingView()
                : _error.isNotEmpty
                    ? ErrorView(message: _error, onRetry: _load)
                    : _items.isEmpty
                        ? const EmptyView(message: '暂无内容')
                        : ListView.separated(
                            controller: _scroll,
                            padding: const EdgeInsets.all(14),
                            itemCount: _items.length + (_noMore ? 0 : 1),
                            separatorBuilder: (_, _) => const SizedBox(height: 8),
                            itemBuilder: (_, i) {
                              if (i >= _items.length) {
                                return const TailLoader();
                              }
                              final m = _items[i];
                              return Card(
                                child: ListTile(
                                  title: GestureDetector(
                                    onLongPress: () =>
                                        _showTitleActions(_titleOf(m)),
                                    child: Text(
                                      _titleOf(m),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tt.titleSmall
                                          ?.copyWith(fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      _subOf(m).isEmpty
                                          ? '点击查看全文'
                                          : _subOf(m),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: tt.bodySmall?.copyWith(
                                          color: cs.onSurfaceVariant),
                                    ),
                                  ),
                                  trailing: Icon(Icons.chevron_right_rounded,
                                      color: cs.onSurfaceVariant),
                                  onTap: () =>
                                      _openDetail(_idOf(m), _blogType, m),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }

  /// 博客详情（对齐 qt GetBlogInfoReq2）。
  ///
  /// 修复：详情接口存在、列表也正常，但点击进入后看不到正文 ——
  /// 服务端 /blog 响应 data 形如 `{"info": {...}}`，正文嵌套在 info
  /// 字段下，旧实现直接从顶层读 title/content 永远为空。现把整个
  /// 列表项一并传给详情页作兜底数据源（列表项本身已含完整 content）。
  Future<void> _openDetail(
      String id, String blogType, Map<String, dynamic> fallback) async {
    if (id.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _BlogDetailPage(
          api: _api,
          blogId: id,
          blogType: blogType,
          fallback: fallback,
        ),
      ),
    );
  }
}

/// 博客详情页。
///
/// 关键修复（「深夜食堂可显示标题但点击进入无法查看内容」）：
/// 服务端 /blog?id= 响应 data 为 `{"info": {...}}`，标题/正文嵌套在
/// info 字段下；旧实现从顶层读取 title/content 永远为空，页面只有
/// 一个「详情」标题。现按优先级解包：data.info > data 本身 >
/// 列表页传入的条目兜底（列表项自身已含完整 content）。
///
/// Issue#1 修复（对齐官方 2.1.15 博客详情）：
/// - 「文章推荐漫画」related_comics：横向封面流，点击直达漫画详情
///   （官方同款交互）；
/// - 「相关文章」related_blogs：点击进入对应博客详情；
/// - AppBar 一键复制标题 / 搜索标题；
/// - 正文长按可选择复制（SelectionArea）；正文里的 JM 号 / album
///   链接自动识别为「正文中提到的漫画」快捷跳转区。
class _BlogDetailPage extends StatefulWidget {
  const _BlogDetailPage({
    required this.api,
    required this.blogId,
    this.blogType = 'dinner',
    this.fallback = const <String, dynamic>{},
  });

  final JmApi api;
  final String blogId;
  final String blogType;

  /// 列表页条目（含完整 content），详情接口失败/缺字段时兜底。
  final Map<String, dynamic> fallback;

  @override
  State<_BlogDetailPage> createState() => _BlogDetailPageState();
}

class _BlogDetailPageState extends State<_BlogDetailPage> {
  Map<String, dynamic> _detail = <String, dynamic>{};
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final data = await widget.api.getBlogInfo(widget.blogId);
      if (!mounted) return;
      setState(() {
        _detail = _unwrap(data);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      // 详情接口失败不白屏：列表项里已有完整 content，直接兜底展示。
      if (widget.fallback.isNotEmpty &&
          _extractContent(widget.fallback).trim().isNotEmpty) {
        setState(() {
          _detail = widget.fallback;
          _loading = false;
        });
        return;
      }
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  /// 解包响应：`{"info": {...}}` → info；否则原样返回 Map。
  ///
  /// related_comics / related_blogs 与 info 同层，一并合并保留
  /// （官方详情页的数据形态）。
  Map<String, dynamic> _unwrap(dynamic data) {
    if (data is Map<String, dynamic>) {
      final info = data['info'];
      if (info is Map<String, dynamic> &&
          (info['content'] != null || info['title'] != null)) {
        return <String, dynamic>{...info}
          ..['related_comics'] = data['related_comics']
          ..['related_blogs'] = data['related_blogs'];
      }
      return data;
    }
    return widget.fallback;
  }

  static String _extractContent(Map<String, dynamic> m) =>
      (m['content'] ?? m['description'] ?? m['blog_content'] ?? '').toString();

  /// 把服务端 HTML 正文拆成 (文本 | 图片URL) 有序段落。
  List<_BlogBlock> _parseBlocks(String html) {
    final blocks = <_BlogBlock>[];
    if (html.trim().isEmpty) return blocks;
    final imgRe = RegExp(
      "<img[^>]*src\\s*=\\s*[\"']([^\"']+)[\"']",
      caseSensitive: false,
    );
    var last = 0;
    for (final m in imgRe.allMatches(html)) {
      final text = html.substring(last, m.start);
      if (text.trim().isNotEmpty) {
        blocks.add(_BlogBlock.text(stripHtmlTags(text)));
      }
      final src = m.group(1)?.trim() ?? '';
      if (src.isNotEmpty) blocks.add(_BlogBlock.image(src));
      last = m.end;
    }
    final tail = html.substring(last);
    if (tail.trim().isNotEmpty) {
      blocks.add(_BlogBlock.text(stripHtmlTags(tail)));
    }
    return blocks;
  }

  // ---------- Issue#1：标题复制 / 搜索 ----------

  String get _title =>
      (_detail['title'] ?? _detail['name'] ?? '详情').toString();

  Future<void> _copyTitle() async {
    await Clipboard.setData(ClipboardData(text: _title));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('标题已复制，可去搜索页粘贴搜索')));
  }

  void _searchTitle() {
    Navigator.pushNamed(context, '/search', arguments: _title);
  }

  // ---------- 相关内容（对齐官方 related_blogs/related_comics） ----------

  List<Map<String, dynamic>> _relatedOf(String key) {
    final v = _detail[key];
    if (v is List) {
      return v.whereType<Map<String, dynamic>>().toList();
    }
    return const <Map<String, dynamic>>[];
  }

  /// 正文里提到的漫画：JM123456 / 独立 6-8 位数字 / album 链接。
  /// （related_comics 是官方结构化数据；这里补充纯文本正则兜底，
  /// 双保险覆盖「链接不到本子」的场景。）
  List<String> _albumRefsInText(String text) {
    final ids = <String>[];
    final re = RegExp(
      r'JM(\d{5,})'
      r'|https?://[^\s/]+/(?:album|photo)/(\d{5,})'
      r'|(?<![\dA-Za-z])(\d{6,8})(?![\dA-Za-z])',
    );
    for (final m in re.allMatches(text)) {
      final id = m.group(1) ?? m.group(2) ?? m.group(3);
      if (id != null && id.isNotEmpty && !ids.contains(id)) {
        ids.add(id);
      }
    }
    return ids;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final m = _detail;
    final rawContent = _extractContent(m);
    final blocks = _parseBlocks(rawContent);
    final date = (m['date'] ?? m['addtime'] ?? '').toString();
    final author = (m['username'] ?? '').toString();
    final tags = _parseTags(m['tags']);
    final relatedComics = _relatedOf('related_comics');
    final relatedBlogs = _relatedOf('related_blogs');
    // 正文提到的漫画（排除官方推荐位重复）。
    final officialIds = relatedComics
        .map((Map<String, dynamic> c) =>
            (c['id'] ?? c['album_id'] ?? '').toString())
        .toSet();
    final textRefs = _albumRefsInText(stripHtmlTags(rawContent))
        .where((String id) => !officialIds.contains(id))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1),
        actions: <Widget>[
          // Issue#1：一键复制标题。
          IconButton(
            tooltip: '复制标题',
            icon: const Icon(Icons.copy_rounded, size: 20),
            onPressed: _copyTitle,
          ),
          // Issue#1：一键用标题搜索。
          IconButton(
            tooltip: '搜索该标题',
            icon: const Icon(Icons.search_rounded, size: 20),
            onPressed: _searchTitle,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: _loading
          ? const LoadingView()
          : _error.isNotEmpty
              ? ErrorView(message: _error, onRetry: _load)
              : blocks.isEmpty && relatedComics.isEmpty
                  ? const EmptyView(message: '正文内容为空')
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: <Widget>[
                        _buildHeader(tt, cs, tags, author, date),
                        for (final b in blocks)
                          b.isImage
                              ? _buildImageBlock(b.imageUrl!, cs)
                              : _buildTextBlock(b.text, tt),
                        // 正文中提到的漫画（JM 号自动识别）。
                        if (textRefs.isNotEmpty)
                          _buildTextRefs(textRefs, cs, tt),
                        // 相关文章（官方 blogs.related_articles）。
                        if (relatedBlogs.isNotEmpty)
                          _buildRelatedBlogs(relatedBlogs, cs, tt),
                        // 文章推荐漫画（官方 blogs.recommended_comics）。
                        if (relatedComics.isNotEmpty)
                          _buildRelatedComics(relatedComics, cs, tt),
                        Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: Text(
                            '— 深夜食堂 —',
                            textAlign: TextAlign.center,
                            style: tt.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
    );
  }

  /// 头部：标题（可长按选择复制）+ 标签 + 作者/日期。
  Widget _buildHeader(
    TextTheme tt,
    ColorScheme cs,
    List<String> tags,
    String author,
    String date,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(_title,
                    style: tt.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800, height: 1.3)),
                if (tags.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final t in tags)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            t,
                            style:
                                tt.labelSmall?.copyWith(color: cs.primary),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (author.isNotEmpty || date.isNotEmpty)
            Text(
              <String>[
                if (author.isNotEmpty) '作者：$author',
                if (date.isNotEmpty) date,
              ].join(' · '),
              style:
                  tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          const Divider(height: 20),
        ],
      ),
    );
  }

  /// 文本段：长按可选择复制（SelectionArea）。
  Widget _buildTextBlock(String text, TextTheme tt) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SelectionArea(
        child: Text(
          text,
          style: tt.bodyMedium?.copyWith(height: 1.7),
        ),
      ),
    );
  }

  /// 标签解析：服务端为 `"tag1,tag2"` 逗号串或列表。
  List<String> _parseTags(dynamic tags) {
    if (tags is List) {
      return tags
          .map((dynamic e) => e.toString())
          .where((String t) => t.trim().isNotEmpty && t != '0')
          .toList();
    }
    if (tags is String && tags.trim().isNotEmpty && tags != '0') {
      return tags
          .split(',')
          .map((String t) => t.trim())
          .where((String t) => t.isNotEmpty)
          .toList();
    }
    return const <String>[];
  }

  /// 正文中提到的漫画：快捷跳转按钮区（JM 号 / 链接自动识别）。
  Widget _buildTextRefs(List<String> ids, ColorScheme cs, TextTheme tt) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('正文中提到的漫画',
              style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final id in ids)
                ActionChip(
                  avatar: Icon(Icons.menu_book_outlined,
                      size: 16, color: cs.primary),
                  label: Text('JM$id'),
                  onPressed: () =>
                      Navigator.pushNamed(context, '/album', arguments: id),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 图片段。
  Widget _buildImageBlock(String url, ColorScheme cs) {
    // 相对路径补图片域名；绝对 URL 直接使用
    // （ImageStore 内部会按当前线路替换 host）。
    final resolved = url.startsWith('http')
        ? url
        : JmApi.instance.coverUrl('').isNotEmpty
            ? '${_imgHost()}/$url'
            : url;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: GestureDetector(
          onTap:
              resolved.isEmpty ? null : () => _showImage(context, resolved),
          child: StoreImage(
            url: resolved,
            fit: BoxFit.fitWidth,
            placeholder: (BuildContext c) => Container(
              height: 180,
              color: cs.surfaceContainerHighest,
              child: const Center(
                  child:
                      CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (BuildContext c) => Container(
              height: 120,
              color: cs.surfaceContainerHighest,
              alignment: Alignment.center,
              child:
                  Icon(Icons.broken_image_outlined, color: cs.outline),
            ),
          ),
        ),
      ),
    );
  }

  /// 相关文章（官方 blogs.related_articles）。
  Widget _buildRelatedBlogs(
      List<Map<String, dynamic>> list, ColorScheme cs, TextTheme tt) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('相关文章',
              style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (final b in list)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                dense: true,
                title: Text(
                  (b['title'] ?? b['name'] ?? '无标题').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  (b['username'] ?? b['addtime'] ?? '').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Icon(Icons.chevron_right_rounded,
                    color: cs.onSurfaceVariant),
                onTap: () {
                  final id = (b['id'] ?? b['blog_id'] ?? '').toString();
                  if (id.isEmpty) return;
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => _BlogDetailPage(
                        api: widget.api,
                        blogId: id,
                        blogType: widget.blogType,
                        fallback: b,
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

  /// 文章推荐漫画（官方 blogs.recommended_comics）：
  /// 横向封面流，点击直达漫画详情 —— Issue#1「链接不到本子」的核心修复。
  Widget _buildRelatedComics(
      List<Map<String, dynamic>> list, ColorScheme cs, TextTheme tt) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('文章推荐漫画',
              style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
            '点击封面直接打开对应本子',
            style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 178,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final comic = list[i];
                final id =
                    (comic['id'] ?? comic['album_id'] ?? '').toString();
                return _RelatedComicCover(
                  albumId: id,
                  onTap: () =>
                      Navigator.pushNamed(context, '/album', arguments: id),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _imgHost() {
    final host = JmApi.instance.coverUrl('0');
    // coverUrl 返回 {img}/media/albums/0_3x4.jpg；截取到域名即可
    final idx = host.indexOf('/media/');
    return idx > 0 ? host.substring(0, idx) : '';
  }

  void _showImage(BuildContext context, String url) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        pageBuilder: (_, _, _) => _BlogImageViewer(url: url),
        transitionsBuilder: (_, Animation<double> a, _, Widget child) =>
            FadeTransition(opacity: a, child: child),
      ),
    );
  }
}

/// 推荐漫画封面（点击直达漫画详情）。
class _RelatedComicCover extends StatelessWidget {
  const _RelatedComicCover({required this.albumId, required this.onTap});

  final String albumId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: albumId.isEmpty ? null : onTap,
      child: SizedBox(
        width: 104,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    StoreImage(
                      url:
                          albumId.isEmpty ? '' : JmApi.instance.coverUrl(albumId),
                      fit: BoxFit.cover,
                      placeholder: (BuildContext c) => Container(
                        color: cs.surfaceContainerHighest,
                        child: const Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2),
                          ),
                        ),
                      ),
                      error: (BuildContext c) => Container(
                        color: cs.surfaceContainerHighest,
                        alignment: Alignment.center,
                        child: Icon(Icons.menu_book_outlined,
                            size: 26, color: cs.outline),
                      ),
                    ),
                    Positioned(
                      right: 4,
                      bottom: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'JM$albumId',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'JM$albumId',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelSmall?.copyWith(color: cs.primary),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlogBlock {
  const _BlogBlock.text(this.text)
      : isImage = false,
        imageUrl = null;

  const _BlogBlock.image(this.imageUrl)
      : isImage = true,
        text = '';

  final bool isImage;
  final String? imageUrl;
  final String text;
}

/// 博客配图全屏查看器（点击图片放大，点击背景关闭）。
class _BlogImageViewer extends StatelessWidget {
  const _BlogImageViewer({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.pop(context),
      child: Container(
        color: Colors.black87,
        alignment: Alignment.center,
        child: InteractiveViewer(
          maxScale: 4,
          child: StoreImage(url: url, fit: BoxFit.contain),
        ),
      ),
    );
  }
}
