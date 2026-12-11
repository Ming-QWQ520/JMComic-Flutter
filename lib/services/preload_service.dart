import 'dart:io';

import 'package:flutter/services.dart';

/// 原生图片预加载服务（Android / Kotlin 实现，v0.1.5）。
///
/// 阅读器图片获取链路：Android 上优先走原生（下载 + 解码 + 乱序重拼 +
/// JPEG 编码全部在 Kotlin 后台线程池完成，结果缓存在原生 LruCache），
/// Dart 侧收到的是可直接上屏的字节；任何失败静默回退 Dart 下载路径，
/// 桌面端（Windows）直接走 Dart 路径。
class PreloadService {
  PreloadService._();

  static const MethodChannel _channel = MethodChannel(
    'com.ming.jmcomic/preload',
  );

  /// 原生实现是否可用（仅 Android）。
  static bool get available => Platform.isAndroid;

  /// 后台预取一组图片（翻页/滚动触发，立即返回不阻塞）。
  ///
  /// [descrambleId] = comic_read 请求 ID（章节 ID）；[scrambleId] 为
  /// 该章节的乱序阈值——两者与官方 2.1.15 判定一致。
  static Future<void> preload(
    List<String> urls, {
    required int descrambleId,
    required int scrambleId,
  }) async {
    if (!available || urls.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('preload', <String, Object?>{
        'urls': urls,
        'descrambleId': descrambleId,
        'scrambleId': scrambleId,
      });
    } catch (_) {
      // 原生通道异常静默：阅读器走 Dart 兜底下载
    }
  }

  /// 获取单张图片（已还原的 JPEG 字节）；未命中时原生同步下载处理。
  /// 返回 null 表示不可用（应回退 Dart 路径）。
  static Future<Uint8List?> fetch(
    String url, {
    required int descrambleId,
    required int scrambleId,
  }) async {
    if (!available) return null;
    try {
      final r = await _channel
          .invokeMethod<Uint8List>('fetch', <String, Object?>{
        'url': url,
        'descrambleId': descrambleId,
        'scrambleId': scrambleId,
      });
      if (r == null || r.isEmpty) return null;
      return r;
    } catch (_) {
      return null;
    }
  }

  /// 清空原生缓存（章节切换/退出阅读器时调用，回收内存）。
  static Future<void> clear() async {
    if (!available) return;
    try {
      await _channel.invokeMethod<void>('clear');
    } catch (_) {}
  }
}
