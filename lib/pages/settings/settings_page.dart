import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../core/constants.dart';
import '../../core/protocol/jm_domain.dart';
import '../../services/app_lock_service.dart';
import '../../services/download_manager.dart';
import '../../services/image_store.dart';
import '../../services/storage_service.dart';
import '../../state/app_state.dart';
import '../../widgets/feedback.dart';
import '../../widgets/liquid_glass.dart';
import '../user/about_page.dart';
import 'dock_glass_settings_page.dart';

/// 设置页（v0.1.4 对齐 ashshay/hobo 的分组行卡风格）。
///
/// 结构：外观（主题 / 底栏液态玻璃 / 动效）、阅读、线路选择、DoH、
/// 下载、个性化、安全（仅 Android）、其他。
/// 每组为一张圆角卡片，行 = 图标 + 标题 + 副标题 + 尾部控件/箭头；
/// v0.1.4 移除「物理仿真动画」开关（底栏自带弹簧透镜动画）。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  /// 开关应用锁：开启/关闭均需先通过一次本地认证，防止他人未授权改动。
  Future<void> _toggleAppLock(BuildContext context, bool enable) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    if (enable && !await AppLockService.instance.isDeviceSupported()) {
      messenger.showSnackBar(const SnackBar(
        content: Text('当前设备未设置锁屏密码或生物识别，无法开启应用锁'),
      ));
      return;
    }
    final ok = await AppLockService.instance
        .authenticate(enable ? '验证身份以开启应用锁' : '验证身份以关闭应用锁');
    if (!ok) {
      messenger.showSnackBar(
        const SnackBar(content: Text('认证未通过，应用锁设置未更改')),
      );
      return;
    }
    await state.setAppLockEnabled(enable);
    messenger.showSnackBar(
      SnackBar(content: Text(enable ? '应用锁已开启' : '应用锁已关闭')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: <Widget>[
          // ---------------- 外观 ----------------
          const SectionHeader(title: '外观'),
          SettingsCard(
            children: <Widget>[
              // 主题模式（跟随系统 + 浅/深）。
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text('主题模式', style: tt.titleSmall),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ThemeMode>(
                    style: SegmentedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 10),
                    ),
                    segments: const <ButtonSegment<ThemeMode>>[
                      ButtonSegment<ThemeMode>(
                        value: ThemeMode.system,
                        label: Text('跟随系统'),
                        icon: Icon(Icons.brightness_auto_rounded, size: 17),
                      ),
                      ButtonSegment<ThemeMode>(
                        value: ThemeMode.light,
                        label: Text('浅色'),
                        icon: Icon(Icons.light_mode_outlined, size: 17),
                      ),
                      ButtonSegment<ThemeMode>(
                        value: ThemeMode.dark,
                        label: Text('深色'),
                        icon: Icon(Icons.dark_mode_outlined, size: 17),
                      ),
                    ],
                    selected: <ThemeMode>{state.themeMode},
                    onSelectionChanged: (Set<ThemeMode> s) =>
                        state.setThemeMode(s.first),
                  ),
                ),
              ),
              const SettingsDivider(),
              // 青色双方案预览（明暗由上方模式决定）。
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Text('配色（青色）', style: tt.titleSmall),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: _SchemePreviewTile(
                        title: '浅色·青',
                        bg: SchemeColors.lightTeal.bg,
                        surface: SchemeColors.lightTeal.surface,
                        primary: SchemeColors.lightTeal.primary,
                        active: state.scheme == ThemeScheme.lightTeal,
                        onTap: () => state.setScheme(ThemeScheme.lightTeal),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SchemePreviewTile(
                        title: '深色·青',
                        bg: SchemeColors.darkTeal.bg,
                        surface: SchemeColors.darkTeal.surface,
                        primary: SchemeColors.darkTeal.primary,
                        active: state.scheme == ThemeScheme.darkTeal,
                        onTap: () => state.setScheme(ThemeScheme.darkTeal),
                      ),
                    ),
                  ],
                ),
              ),
              const SettingsDivider(),
              // 底栏液态玻璃入口（v0.1.4 新增，对齐 hobo）。
              SettingsRow(
                icon: Icons.auto_awesome_outlined,
                title: '底栏液态玻璃',
                subtitle: _dockGlassSummary(state),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => const DockGlassSettingsPage()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // ---------------- 动效 ----------------
          const SectionHeader(title: '动效'),
          SettingsCard(
            children: <Widget>[
              SettingsRow.switchRow(
                icon: Icons.animation_rounded,
                title: '页面转场动画',
                subtitle: '页面推入/弹出时的滑动 + 淡入转场',
                value: state.anim.pageTransitions,
                onChanged: (bool v) =>
                    state.setAnimOption(pageTransitions: v),
              ),
              const SettingsDivider(),
              SettingsRow.switchRow(
                icon: Icons.image_outlined,
                title: 'Hero 封面联动',
                subtitle: '封面从列表飞入详情页头图',
                value: state.anim.heroEnabled,
                onChanged: (bool v) => state.setAnimOption(hero: v),
              ),
              const SettingsDivider(),
              SettingsRow.switchRow(
                icon: Icons.threed_rotation_outlined,
                title: '3D 卡片动画',
                subtitle: '封面卡片随触摸位置透视倾斜',
                value: state.anim.card3d,
                onChanged: (bool v) => state.setAnimOption(card3d: v),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // ---------------- 阅读 ----------------
          const SectionHeader(title: '阅读设置'),
          SettingsCard(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Text('翻页方向', style: tt.titleSmall),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ReadDirection>(
                    style: SegmentedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 10),
                    ),
                    segments: const <ButtonSegment<ReadDirection>>[
                      ButtonSegment<ReadDirection>(
                          value: ReadDirection.vertical, label: Text('上下')),
                      ButtonSegment<ReadDirection>(
                          value: ReadDirection.horizontal, label: Text('左右')),
                      ButtonSegment<ReadDirection>(
                          value: ReadDirection.rightToLeft,
                          label: Text('从右至左')),
                    ],
                    selected: <ReadDirection>{state.readDirection},
                    onSelectionChanged: (Set<ReadDirection> s) =>
                        state.setReadDirection(s.first),
                  ),
                ),
              ),
              const SettingsDivider(),
              SettingsRow.switchRow(
                icon: Icons.volume_up_outlined,
                title: '音量键翻页',
                value: state.volumeKeyPaging,
                onChanged: (bool v) => state.setVolumeKeyPaging(v),
              ),
              const SettingsDivider(),
              SettingsRow.switchRow(
                icon: Icons.brightness_high_outlined,
                title: '阅读时屏幕常亮',
                value: state.keepScreenOn,
                onChanged: (bool v) => state.setKeepScreenOn(v),
              ),
              const SettingsDivider(),
              // 预加载页数（对齐 qt PreLoading）。
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.download_for_offline_outlined,
                        size: 20, color: cs.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('预加载页数',
                          style: tt.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600)),
                    ),
                    Text(
                      '${state.preLoad}',
                      style: tt.labelMedium?.copyWith(color: cs.primary),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 16, 10),
                child: Slider(
                  min: 1,
                  max: 10,
                  divisions: 9,
                  value: state.preLoad.toDouble(),
                  onChanged: (double v) => state.setPreLoad(v.round()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // ---------------- 线路 ----------------
          const SectionHeader(title: '线路选择'),
          SettingsCard(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text('API 线路', style: tt.titleSmall),
              ),
              RadioGroup<int>(
                groupValue: state.apiIndex,
                onChanged: (int? v) {
                  if (v != null) state.setApiIndex(v);
                },
                child: Column(
                  children: _apiOptions()
                      .map(
                        (MapEntry<int, String> e) => RadioListTile<int>(
                          value: e.key,
                          title: Text(e.value),
                          subtitle: _speedSubtitle(
                              context, state.speedResults, e.key),
                          dense: true,
                        ),
                      )
                      .toList(),
                ),
              ),
              const SettingsDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                child: Text('图片线路', style: tt.titleSmall),
              ),
              RadioGroup<int>(
                groupValue: state.imgIndex,
                onChanged: (int? v) {
                  if (v != null) state.setImgIndex(v);
                },
                child: Column(
                  children: _imgOptions()
                      .map(
                        (MapEntry<int, String> e) => RadioListTile<int>(
                          value: e.key,
                          title: Text(e.value),
                          subtitle: _speedSubtitle(
                              context, state.imgSpeedResults, e.key),
                          dense: true,
                        ),
                      )
                      .toList(),
                ),
              ),
              const SettingsDivider(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Align(
                  alignment: Alignment.center,
                  child: TextButton.icon(
                    onPressed: state.speedTesting
                        ? null
                        : state.testApiSpeed,
                    icon: state.speedTesting
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child:
                                CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.speed_rounded, size: 18),
                    label: const Text('线路测速（API + 图片）'),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // ---------------- DoH ----------------
          const SectionHeader(title: 'DoH 加密解析'),
          SettingsCard(
            children: <Widget>[
              SettingsRow.switchRow(
                icon: Icons.security_outlined,
                title: '启用 DoH',
                subtitle: '绕过 DNS 污染，网络异常时可尝试开启',
                value: state.enableDoh,
                onChanged: (bool v) => state.setEnableDoh(v),
              ),
              if (state.enableDoh) ...<Widget>[
                const SettingsDivider(),
                RadioGroup<int>(
                  groupValue: state.dohIndex + 1,
                  onChanged: (int? v) {
                    if (v != null) state.setDohIndex(v - 1);
                  },
                  child: Column(
                    children: <Widget>[
                      for (var i = 0;
                          i < JmDomain.dohUrlList.value.length;
                          i++)
                        RadioListTile<int>(
                          value: i + 1,
                          title: Text(Uri.parse(
                                  JmDomain.dohUrlList.value[i])
                              .host),
                          dense: true,
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          // ---------------- 下载 ----------------
          const SectionHeader(title: '下载设置'),
          SettingsCard(
            children: <Widget>[
              SettingsRow(
                icon: Icons.folder_open_rounded,
                title: '下载位置',
                subtitle: state.downloadDir.isEmpty
                    ? DownloadManager.instance.defaultBase
                    : state.downloadDir,
                subtitleMaxLines: 2,
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () => _editDownloadDir(context, state),
              ),
              const SettingsDivider(),
              SettingsRow(
                icon: Icons.folder_special_rounded,
                title: '打开下载文件夹',
                subtitle: '多章节漫画合并保存（不按章节分文件夹）',
                trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                onTap: () => _openDownloadFolder(context),
              ),
            const SettingsDivider(),
              SettingsRow(
                icon: Icons.sd_storage_rounded,
                title: '存储权限',
                subtitle: '下载到公共目录需要"所有文件访问"权限',
                trailing: TextButton(
                  onPressed: () => _ensureStorage(context),
                  child: const Text('检查/授予'),
                ),
                onTap: null,
              ),
            ],
          ),
          const SizedBox(height: 14),
          // ---------------- 个性化 ----------------
          const SectionHeader(title: '个性化'),
          SettingsCard(
            children: <Widget>[
              SettingsRow(
                icon: Icons.wallpaper_rounded,
                title: '自定义背景',
                subtitle: state.hasCustomBackground
                    ? '已设置（应用于除阅读器外的所有页面）'
                    : '未设置，使用默认主题背景',
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () => _pickBackground(context, state),
              ),
              if (state.hasCustomBackground) ...<Widget>[
                const SettingsDivider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.opacity_rounded,
                          size: 20, color: cs.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('背景透明度',
                            style: tt.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      Text(
                        '${(state.backgroundOpacity * 100).round()}%',
                        style: tt.labelMedium
                            ?.copyWith(color: cs.primary),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 16, 4),
                  child: _TunableSlider(
                    value: (state.backgroundOpacity * 100)
                        .round()
                        .toDouble(),
                    min: 0,
                    divisions: 100,
                    onCommit: (double v) =>
                        state.setBackgroundOpacity(v / 100.0),
                  ),
                ),
                const SettingsDivider(),
                SettingsRow(
                  icon: Icons.restart_alt_rounded,
                  title: '恢复默认背景',
                  onTap: () async {
                    await state.setBackground('');
                    // 关键修复：Windows 端"恢复默认背景后再设置会显示
                    // 第一次设置的图片背景"——根因是旧图片文件残留于
                    // 应用文档目录，恢复默认后未删除原文件，下次设置时
                    // 仍是同一路径写入新字节，但 Image.file 缓存命中旧
                    // 解码结果。这里在恢复默认时直接删除残留文件，避免
                    // 下次设置时缓存命中。
                    try {
                      final docs =
                          await getApplicationDocumentsDirectory();
                      final old =
                          File('${docs.path}/custom_background.img');
                      if (old.existsSync()) await old.delete();
                    } catch (_) {}
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已恢复默认背景')));
                  },
                ),
              ],
              const SettingsDivider(),
              // 选项透明度：与背景透明度独立。
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.tune_rounded, size: 20, color: cs.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('选项透明度',
                          style: tt.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600)),
                    ),
                    Text(
                      '${(state.cardOpacity * 100).round()}%',
                      style: tt.labelMedium?.copyWith(color: cs.primary),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
                child: _TunableSlider(
                  value: (state.cardOpacity * 100).round().toDouble(),
                  min: 10,
                  divisions: 90,
                  onCommit: (double v) => state.setCardOpacity(v / 100.0),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // ---------------- 安全 ----------------
          if (Platform.isAndroid) ...<Widget>[
            const SectionHeader(title: '安全'),
            SettingsCard(
              children: <Widget>[
                SettingsRow.switchRow(
                  icon: Icons.lock_outline_rounded,
                  title: '应用锁',
                  subtitle: state.appLockEnabled
                      ? '已开启：进入应用需通过指纹/面容/锁屏密码认证'
                      : '使用手机本地指纹、面容或锁屏密码保护应用',
                  value: state.appLockEnabled,
                  onChanged: (bool v) => _toggleAppLock(context, v),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          // ---------------- 其他 ----------------
          const SectionHeader(title: '其他'),
          SettingsCard(
            children: <Widget>[
              SettingsRow(
                icon: Icons.image_outlined,
                title: '清理图片缓存',
                subtitle: '封面/头像的内存与磁盘缓存',
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => _clearImageCache(context),
              ),
              const SettingsDivider(),
              SettingsRow(
                icon: Icons.cleaning_services_rounded,
                title: '清理下载缓存',
                subtitle: '删除全部已下载漫画（不影响收藏与自定义背景）',
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => _clearDownloads(context),
              ),
              const SettingsDivider(),
              SettingsRow(
                icon: Icons.info_outline_rounded,
                title: '关于',
                subtitle: '项目介绍 / 作者 / 相关链接',
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => const AboutPage()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 底栏玻璃当前配置摘要（入口副标题，动态展示）。
  String _dockGlassSummary(AppState state) {
    if (!state.dockBlurEffects) return '已关闭模糊效果';
    if (state.dockStyle == DockGlassPreset.prism) {
      return 'Prism 磨砂 · 点击调节';
    }
    final frost = (state.dockFrost * 100).round();
    final refract = (state.dockRefraction * 100).round();
    return '清透玻璃 · 磨砂$frost% · 折射$refract%';
  }

  /// 线路测速结果子标题：固定宽度对齐，避免短文本"不可用 / 12 ms"
  /// 切换时位置偏差。[results] 为 API 或图片线路的测速结果表。
  Widget? _speedSubtitle(
    BuildContext context,
    Map<String, int> results,
    int idx,
  ) {
    final v = results[idx.toString()];
    if (v == null) return null;
    final cs = Theme.of(context).colorScheme;
    final String text = v < 0 ? '不可用' : '$v ms';
    final Color color = v < 0 ? cs.error : Colors.green;
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        color: color,
        // 使用等宽字体，避免短/长文本切换时位置漂移。
        fontFamily: 'monospace',
      ),
    );
  }

  /// 选择并保存自定义背景图（应用于除漫画阅读器外的所有页面）。
  Future<void> _pickBackground(BuildContext context, AppState state) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      // Windows/Android 通用：mimeTypes + extensions 双条件，
      // 兼容不同平台文件对话框的过滤实现。
      XFile? picked;
      try {
        picked = await openFile(
          acceptedTypeGroups: <XTypeGroup>[
            const XTypeGroup(
              label: '图片',
              mimeTypes: <String>['image/png', 'image/jpeg', 'image/webp'],
              extensions: <String>['png', 'jpg', 'jpeg', 'webp'],
            ),
          ],
        );
      } catch (_) {
        // 部分平台/版本 openFile 可能不可用：回退到任意文件选择。
        picked = await openFile();
      }
      final XFile? file = picked;
      if (file == null) return;
      // 选择器返回的是临时缓存路径（Android SAF 副本），
      // 复制进应用文档目录确保持久可用。文件名加时间戳避免 Image
      // 缓存命中旧解码（修复 Windows 端"恢复默认背景后再设置显示
      // 第一次背景"bug——同路径不同字节会被 Image.file 缓存命中）。
      final docs = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final target = File('${docs.path}/custom_background_$stamp.img');
      final bytes = await File(file.path).readAsBytes();
      if (bytes.isEmpty) {
        messenger.showSnackBar(
            const SnackBar(content: Text('所选文件为空，请重新选择图片')));
        return;
      }
      await target.writeAsBytes(bytes);
      // 删除所有旧的背景缓存文件，确保只有一个生效。
      try {
        final entities = docs.listSync();
        for (final e in entities) {
          if (e is File &&
              e.path.contains('custom_background') &&
              e.path != target.path) {
            await e.delete();
          }
        }
      } catch (_) {}
      // 先解码验证（Windows 上失败要立刻给出可读原因，而不是
      // 静默落到 errorBuilder 的"设置成功但看不见背景"）。
      if (!context.mounted) return;
      try {
        await precacheImage(
          FileImage(target),
          context,
          onError: (Object e, StackTrace? st) => throw e,
        );
      } catch (e) {
        try {
          target.deleteSync();
        } catch (_) {}
        messenger.showSnackBar(SnackBar(
          content: Text('图片解码失败，请换一张图片（$e）'),
        ));
        return;
      }
      await state.setBackground(target.path);
      messenger.showSnackBar(
          const SnackBar(content: Text('背景已更新，应用于除阅读器外的所有页面')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('设置背景失败：$e')));
    }
  }

  List<MapEntry<int, String>> _apiOptions() {
    final list = JmDomain.apiUrlList.value;
    final out = <MapEntry<int, String>>[];
    for (var i = 0; i < list.length; i++) {
      out.add(MapEntry<int, String>(i + 1, Uri.parse(list[i]).host));
    }
    out.add(const MapEntry<int, String>(5, 'CDN 加速线路'));
    out.add(const MapEntry<int, String>(6, '代理线路'));
    return out;
  }

  List<MapEntry<int, String>> _imgOptions() {
    final list = JmDomain.picUrlList.value;
    final out = <MapEntry<int, String>>[];
    for (var i = 0; i < list.length; i++) {
      out.add(MapEntry<int, String>(i + 1, Uri.parse(list[i]).host));
    }
    out.add(const MapEntry<int, String>(5, 'CDN 加速线路'));
    out.add(const MapEntry<int, String>(6, '代理线路'));
    return out;
  }

  /// 修改下载根目录（Android 默认公共下载目录，桌面端默认文档目录；
  /// 可在设置中修改；留空恢复默认）。
  Future<void> _editDownloadDir(BuildContext context, AppState state) async {
    final ctrl = TextEditingController(
      text: state.downloadDir.isEmpty
          ? DownloadManager.instance.defaultBase
          : state.downloadDir,
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('下载位置'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
                '下载内容将保存到该目录下的 [漫画号] 子文件夹中。\n'
                '多章节漫画的各章节图片合并保存在同一文件夹（不按章节分类），离线阅读时自动按章节顺序连续阅读。'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                labelText: '目录路径',
                hintText: '/storage/emulated/0/Download/JM-Flutter',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            // 系统文件夹选择器（Android SAF / Windows 原生对话框），
            // 选完自动回填路径，免手动输入。
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () async {
                  try {
                    final dir = await getDirectoryPath(
                      confirmButtonText: '选择此文件夹',
                    );
                    if (dir != null && c.mounted) {
                      ctrl.text = dir;
                    }
                  } catch (_) {
                    // 当前平台不支持目录选择时静默（可手动输入）
                  }
                },
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: const Text('选择文件夹…'),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              ctrl.clear();
            },
            child: const Text('恢复默认'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );

    if (saved != true) return;
    // 恢复默认 = 文本框被清空。
    final path = ctrl.text.trim();
    await state.setDownloadDir(path);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(path.isEmpty
          ? '已恢复默认下载位置'
          : '下载位置已保存：$path'),
    ));
  }

  /// 打开下载文件夹（系统文件管理器）。
  ///
  /// 关键修复：打开前绝不做存储权限检查/申请——那会把用户带去系统
  /// 设置页，表现为"点打开没反应/不正常调用"。文件管理器读取公共
  /// 目录靠其自身权限，与 APP 的授权状态无关。
  Future<void> _openDownloadFolder(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final dir = await DownloadManager.instance.baseDir();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final ok = await StorageService.openFolder(dir.path);
      if (!ok) {
        messenger.showSnackBar(SnackBar(
          content: Text('未找到可用的文件管理器，请手动前往：${dir.path}'),
          duration: const Duration(seconds: 4),
        ));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('打开文件夹失败：$e')));
    }
  }

  /// 检查/申请存储权限（Android 11+ 跳转系统设置页）。
  Future<void> _ensureStorage(BuildContext context) async {
    if (!StorageService.isAndroid) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前平台无需存储权限')));
      return;
    }
    final granted = await StorageService.ensureStorage();
    if (!context.mounted) return;
    if (granted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('存储权限已授予')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('已在系统设置中打开授权页，请允许"所有文件访问"后返回'),
        duration: Duration(seconds: 4),
      ));
    }
  }

  Future<void> _clearImageCache(BuildContext context) async {
    await ImageStore.instance.clear();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('图片缓存已清理')));
  }

  /// 清理下载缓存：仅删除每个 [漫画号] 子目录，保留 baseDir 自身。
  Future<void> _clearDownloads(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('清理下载缓存'),
        content: const Text('确定删除全部已下载的漫画吗？\n'
            '（不会影响收藏、登录态与自定义背景）'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final dir = await DownloadManager.instance.baseDir();
      if (dir.existsSync()) {
        // 仅删除子目录（漫画号文件夹），保留 baseDir 自身。
        for (final e in dir.listSync()) {
          if (e is Directory) {
            try {
              await e.delete(recursive: true);
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已清理')));
  }
}

// ===================================================================
// hobo 风格设置组件：分组卡片 + 行（图标 + 标题 + 副标题 + 尾部）。
// ===================================================================

/// 分组卡片容器：圆角 + 主题表面色 + 微投影。
class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
          width: 0.6,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

/// 组内分隔线。
class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      height: 0.5,
      color: cs.outlineVariant.withValues(alpha: 0.5),
    );
  }
}

/// 设置行：左侧圆角图标底 + 标题/副标题 + 尾部控件或箭头。
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.subtitleMaxLines = 1,
    this.trailing,
    this.onTap,
  })  : _switchValue = null,
        _switchOnChanged = null;

  /// 开关行便捷构造。
  const SettingsRow.switchRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required ValueChanged<bool> onChanged,
    required bool value,
  })  : _switchValue = value,
        _switchOnChanged = onChanged,
        subtitleMaxLines = 1,
        trailing = null,
        onTap = null;

  final IconData icon;
  final String title;
  final String? subtitle;
  final int subtitleMaxLines;
  final Widget? trailing;

  /// 点击回调（整行可点）。
  final VoidCallback? onTap;

  /// 开关行状态（仅 switchRow 构造时有效）。
  final bool? _switchValue;
  final ValueChanged<bool>? _switchOnChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final bool? switchValue = _switchValue;
    final hasSwitch = switchValue != null;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: cs.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600)),
                if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: subtitleMaxLines,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
          if (hasSwitch)
            Switch(value: switchValue, onChanged: _switchOnChanged)
          else if (trailing != null)
            DefaultTextStyle(
              style: tt.bodyMedium ?? const TextStyle(),
              child: IconTheme(
                data: IconThemeData(color: cs.onSurfaceVariant, size: 20),
                child: trailing!,
              ),
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

/// 青色方案预览块（点击直接设定对应明暗模式）。
class _SchemePreviewTile extends StatelessWidget {
  const _SchemePreviewTile({
    required this.title,
    required this.bg,
    required this.surface,
    required this.primary,
    required this.active,
    required this.onTap,
  });

  final String title;
  final Color bg;
  final Color surface;
  final Color primary;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? cs.primary : cs.outlineVariant.withValues(alpha: 0.5),
            width: active ? 1.6 : 0.8,
          ),
        ),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.black26, width: 0.5),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? cs.primary : cs.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 可本地预览的滑杆：拖动过程只重建滑杆自身（实时更新位置），松手
/// 后才把最终值提交给全局状态并触发一次主题重建。
///
/// 修复：此前 onChanged 每个刻度都走 AppState.notifyListeners →
/// MaterialApp 主题整体重建，拖动中切换页面/滑动列表时会出现旧
/// 页面短暂闪现与掉帧。
class _TunableSlider extends StatefulWidget {
  const _TunableSlider({
    required this.value,
    required this.min,
    required this.divisions,
    required this.onCommit,
  });

  /// 当前全局值（0~100）。
  final double value;
  final double min;
  final int divisions;
  final ValueChanged<double> onCommit;

  @override
  State<_TunableSlider> createState() => _TunableSliderState();
}

class _TunableSliderState extends State<_TunableSlider> {
  late double _v = widget.value;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    return Slider(
      min: widget.min,
      max: 100,
      divisions: widget.divisions,
      value: (_dragging ? _v : widget.value).clamp(widget.min, 100),
      onChangeStart: (double v) => setState(() {
        _dragging = true;
        _v = v;
      }),
      onChanged: (double v) => setState(() => _v = v),
      onChangeEnd: (double v) {
        setState(() {
          _dragging = false;
          _v = v;
        });
        widget.onCommit(v);
      },
    );
  }
}
