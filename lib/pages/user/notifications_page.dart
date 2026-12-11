import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/protocol/jm_api.dart';
import '../../state/app_state.dart';
import '../../widgets/feedback.dart';

/// 消息通知页（v0.1.5 对齐官方 2.1.15 三个真实且独立的 API）：
///
/// ① notifications —— 通知列表（专辑更新 / 评论提醒，POST + type/page）；
/// ② notifications/unreadCount —— 未读数量（独立 GET，无参数）；
/// ③ album_tracking —— 订阅追踪列表（独立 POST {page}，已追蹤的连载），
///    追蹤开关 album_sertracking {id}（GET 查询 / POST 设置）。
///
/// 点击通知/追蹤条目直达对应漫画详情页（不再使用占位页）。
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage>
    with SingleTickerProviderStateMixin {
  final JmApi _api = JmApi.instance;

  static const Map<String, String> _types = <String, String>{
    '': '全部',
    'album': '专辑更新',
    'comment': '评论',
  };

  /// 未读数量（API ②）。
  int _unread = 0;

  String _type = '';
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  String _error = '';

  /// 当前页签：0 = 通知列表（API ①），1 = 订阅追踪（API ③）。
  int _tab = 0;

  final List<dynamic> _items = <dynamic>[];
  final List<dynamic> _tracked = <dynamic>[];

  late final TabController _tabCtrl;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      if (_tabCtrl.index != _tab) {
        setState(() => _tab = _tabCtrl.index);
        if (_tab == 1 && _tracked.isEmpty) {
          _loadTracked();
        }
      }
    });
    _reload();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final app = context.read<AppState>();
    if (!app.isLogged) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '请先登录后查看通知';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    // API ② 未读数量与 API ① 通知列表并行拉取（两个独立端点）。
    _loadUnread();
    try {
      final data = await _api.getNotifications(type: _type, page: 1);
      if (!mounted) return;
      final list = _extractList(data);
      setState(() {
        _items
          ..clear()
          ..addAll(list);
        _page = 1;
        _hasMore = list.length >= 20;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  /// API ②：未读通知数量（独立端点，静默失败）。
  Future<void> _loadUnread() async {
    try {
      final data = await _api.getNotificationsUnread();
      if (!mounted) return;
      int v = 0;
      if (data is int) {
        v = data;
      } else if (data is Map) {
        v = int.tryParse(
                (data['count'] ?? data['unread'] ?? data['total'] ?? '')
                    .toString()) ??
            0;
      } else if (data is String) {
        v = int.tryParse(data) ?? 0;
      }
      if (v > 0) setState(() => _unread = v);
    } catch (_) {}
  }

  /// API ③：订阅追踪列表（album_tracking，独立 POST 端点）。
  Future<void> _loadTracked() async {
    try {
      final data = await _api.getTrackedAlbums(page: 1);
      if (!mounted) return;
      setState(() {
        _tracked
          ..clear()
          ..addAll(_extractList(data));
      });
    } catch (_) {}
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _tab != 0) return;
    setState(() => _loadingMore = true);
    try {
      final data = await _api.getNotifications(type: _type, page: _page + 1);
      if (!mounted) return;
      final list = _extractList(data);
      setState(() {
        _items.addAll(list);
        _page++;
        _hasMore = list.length >= 20;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  /// 从响应中宽松提取通知数组（data.list / data / 裸数组）。
  static List<dynamic> _extractList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final l = data['list'] ?? data['data'] ?? data['list_data'];
      if (l is List) return l;
    }
    return <dynamic>[];
  }

  /// 追蹤开关（album_sertracking POST {id}），用于取消追蹤。
  Future<void> _untrack(Map<String, dynamic> item) async {
    final aid = (item['aid'] ?? item['album_id'] ?? item['id'] ?? '')
        .toString();
    if (aid.isEmpty || aid == '0') return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('取消追蹤'),
        content: const Text('确定不再追蹤该漫画的更新吗？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true), child: const Text('确定')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.setAlbumSertrack(aid);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已取消追蹤')));
      _loadTracked();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('操作失败，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_unread > 0 ? '消息通知 ($_unread 未读)' : '消息通知'),
        bottom: TabBar(
          controller: _tabCtrl,
          tabs: const <Widget>[
            Tab(text: '通知'),
            Tab(text: '订阅追踪'),
          ],
        ),
      ),
      body: _loading
          ? const LoadingView()
          : _error.isNotEmpty
              ? ErrorView(message: _error, onRetry: _reload)
              : TabBarView(
                  controller: _tabCtrl,
                  children: <Widget>[
                    _buildNoticeTab(cs, tt),
                    _buildTrackTab(cs, tt),
                  ],
                ),
    );
  }

  /// 页签 1：通知列表（API ① notifications）+ 类型筛选。
  Widget _buildNoticeTab(ColorScheme cs, TextTheme tt) {
    return Column(
      children: <Widget>[
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: _types.entries
                .map(
                  (e) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(e.value),
                      visualDensity: VisualDensity.compact,
                      selected: _type == e.key,
                      onSelected: (_) {
                        setState(() => _type = e.key);
                        _reload();
                      },
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        Expanded(
          child: _items.isEmpty
              ? const Center(child: Text('暂无通知'))
              : NotificationListener<ScrollNotification>(
                  onNotification: (s) {
                    if (s.metrics.pixels >= s.metrics.maxScrollExtent - 200) {
                      _loadMore();
                    }
                    return false;
                  },
                  child: ListView.separated(
                    itemCount: _items.length + (_hasMore ? 1 : 0),
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (BuildContext c, int i) {
                      if (i >= _items.length) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        );
                      }
                      final m = _items[i];
                      if (m is! Map) return const SizedBox.shrink();
                      final title = '${m['title'] ?? m['content'] ?? ''}';
                      final time = '${m['addtime'] ?? m['created_at'] ?? ''}';
                      final aid = '${m['aid'] ?? m['album_id'] ?? ''}';
                      final hasAlbum =
                          aid.isNotEmpty && aid != 'null' && aid != '0';
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          _type == 'comment'
                              ? Icons.comment_rounded
                              : Icons.update_rounded,
                          color: cs.primary,
                        ),
                        title: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodyMedium,
                        ),
                        subtitle: time.isEmpty
                            ? null
                            : Text(
                                time,
                                style: tt.labelSmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                        trailing: hasAlbum
                            ? const Icon(Icons.chevron_right_rounded, size: 20)
                            : null,
                        onTap: hasAlbum
                            ? () => Navigator.pushNamed(context, '/album',
                                arguments: aid)
                            : null,
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  /// 页签 2：订阅追踪列表（API ③ album_tracking），长按取消追蹤。
  Widget _buildTrackTab(ColorScheme cs, TextTheme tt) {
    if (_tracked.isEmpty) {
      return const Center(
        child: Text('还没有追蹤的连载\n在漫画详情页点「追蹤」后更新会显示在这里',
            textAlign: TextAlign.center),
      );
    }
    return ListView.separated(
      itemCount: _tracked.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (BuildContext c, int i) {
        final m = _tracked[i];
        if (m is! Map) return const SizedBox.shrink();
        final title = '${m['name'] ?? m['title'] ?? ''}';
        final time = '${m['addtime'] ?? m['update_at'] ?? ''}';
        final aid = '${m['aid'] ?? m['album_id'] ?? m['id'] ?? ''}';
        return ListTile(
          dense: true,
          leading: Icon(Icons.notifications_active_outlined,
              color: cs.primary),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          subtitle: time.isEmpty
              ? null
              : Text(
                  time,
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
          trailing: const Icon(Icons.chevron_right_rounded, size: 20),
          onLongPress: () => _untrack(Map<String, dynamic>.from(m)),
          onTap: aid.isNotEmpty && aid != '0'
              ? () =>
                  Navigator.pushNamed(context, '/album', arguments: aid)
              : null,
        );
      },
    );
  }
}
