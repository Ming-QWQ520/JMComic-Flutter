import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 本地持久化存储（SharedPreferences 封装）。
///
/// 统一管理：设置项、登录态、搜索历史。
class LocalStore {
  LocalStore._();
  static final LocalStore instance = LocalStore._();

  SharedPreferences? _prefs;

  Future<SharedPreferences> get _db async =>
      _prefs ??= await SharedPreferences.getInstance();

  /// 启动时预热：在 runApp 之前加载 SharedPreferences 实例，
  /// 使下方的 *Sync 同步读取在首帧前即可命中缓存。
  /// （配合 AppState 构造函数的同步预载，避免"先默认主题、
  /// 首帧后跳变成保存样式"的闪变。）
  Future<void> warmUp() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  // ---------- 同步读取（需先 warmUp，未命中时返回默认值） ----------

  String getStringSync(String key, [String def = '']) =>
      _prefs?.getString(key) ?? def;

  bool getBoolSync(String key, [bool def = false]) =>
      _prefs?.getBool(key) ?? def;

  int getIntSync(String key, [int def = 0]) => _prefs?.getInt(key) ?? def;

  // ---------- 基础类型 ----------

  Future<String> getString(String key, [String def = '']) async {
    final p = await _db;
    return p.getString(key) ?? def;
  }

  Future<void> setString(String key, String value) async {
    final p = await _db;
    await p.setString(key, value);
  }

  Future<bool> getBool(String key, [bool def = false]) async {
    final p = await _db;
    return p.getBool(key) ?? def;
  }

  Future<void> setBool(String key, bool value) async {
    final p = await _db;
    await p.setBool(key, value);
  }

  Future<int> getInt(String key, [int def = 0]) async {
    final p = await _db;
    return p.getInt(key) ?? def;
  }

  Future<void> setInt(String key, int value) async {
    final p = await _db;
    await p.setInt(key, value);
  }

  Future<void> remove(String key) async {
    final p = await _db;
    await p.remove(key);
  }

  // ---------- 结构化对象 ----------

  Future<Map<String, dynamic>> getJson(String key) async {
    final s = await getString(key);
    if (s.isEmpty) return <String, dynamic>{};
    try {
      final v = json.decode(s);
      if (v is Map<String, dynamic>) return v;
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> setJson(String key, Map<String, dynamic> value) =>
      setString(key, json.encode(value));

  // ---------- 搜索历史 ----------

  static const String _kSearchHistory = 'search_history';

  Future<List<String>> getSearchHistory() async {
    final s = await getString(_kSearchHistory);
    if (s.isEmpty) return <String>[];
    try {
      final v = json.decode(s);
      if (v is List) return v.whereType<String>().toList();
    } catch (_) {}
    return <String>[];
  }

  /// 新增一条搜索历史（去重、最新在前、最多 12 条）。
  Future<List<String>> pushSearchHistory(String keyword) async {
    final k = keyword.trim();
    if (k.isEmpty) return getSearchHistory();
    final list = await getSearchHistory()
      ..removeWhere((String e) => e == k)
      ..insert(0, k);
    final trimmed = list.length > 12 ? list.sublist(0, 12) : list;
    await setString(_kSearchHistory, json.encode(trimmed));
    return trimmed;
  }

  Future<List<String>> clearSearchHistory() async {
    await remove(_kSearchHistory);
    return <String>[];
  }

  /// 删除单条搜索历史（按值移除）。
  Future<List<String>> removeSearchHistory(String keyword) async {
    final list = await getSearchHistory()..remove(keyword);
    await setString(_kSearchHistory, json.encode(list));
    return list;
  }

  // ---------- 本地浏览历史（云端 watch_list 为空时的兜底展示） ----------

  static const String _kViewHistory = 'local_view_history';

  /// 读取本地浏览历史（最新在前）。
  Future<List<Map<String, dynamic>>> getLocalViewHistory() async {
    final s = await getString(_kViewHistory);
    if (s.isEmpty) return <Map<String, dynamic>>[];
    try {
      final v = json.decode(s);
      if (v is List) {
        return v.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }

  /// 记录一次浏览（按 id 去重、最新在前、最多 60 条）。
  ///
  /// [entry] 至少包含 id；建议含 name/author/image 以便历史页展示。
  Future<void> pushLocalViewHistory(Map<String, dynamic> entry) async {
    final id = entry['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final list = await getLocalViewHistory()
      ..removeWhere((Map<String, dynamic> e) =>
          (e['id'] ?? '').toString() == id)
      ..insert(0, entry);
    final trimmed = list.length > 60 ? list.sublist(0, 60) : list;
    await setString(_kViewHistory, json.encode(trimmed));
  }

  Future<void> clearLocalViewHistory() => remove(_kViewHistory);
}
