import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../pages/explore/category_page.dart';
import '../pages/home/home_page.dart';
import '../pages/search/search_page.dart';
import '../pages/user/profile_page.dart';
import '../services/update_service.dart';
import '../services/widget_bridge.dart';
import '../state/app_state.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/update_dialog.dart';

/// 根导航壳：发现 / 分类 / 搜索 / 我的。
///
/// v0.1.4 底栏重构为 iOS 胶囊液态玻璃风格（借鉴 ashshay/hobo 的
/// NavigationDock）：悬浮胶囊 + 滑动透镜选中动画 + 可调磨砂/折射
/// （设置 > 外观 > 底栏液态玻璃）。所有颜色派生自当前 Theme，
/// 主题（浅色/深色/跟随系统）切换时即时跟随——修复旧实现深色模式
/// 下底栏固定纯白的「不随主题变化」缺陷。
class RootPage extends StatefulWidget {
  const RootPage({super.key});

  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> {
  int _index = 0;
  // 关键修复：此前用 IndexedStack 仅靠点击底栏切换，左右滑动无法切页。
  // 改为 PageView + PageController：左右滑动手势触发 onPageChanged → 同步
  // _index → 底栏高亮跟随。点击底栏 → _pageController.jumpToPage → 滚动
  // 到对应页 + setState 更新 _index。HomePage 的横滑 ListView 与
  // PageView 的横滑手势会进入 gesture arena 竞争：起点在 ListView 上
  // 时由 ListView 赢得（按分区滚动），起点在空白处由 PageView 赢得
  // （切换页面），符合常见 App 直觉。
  late final PageController _pageController =
      PageController(initialPage: _index);

  @override
  void initState() {
    super.initState();
    // 需求：每次进入 APP 自动检测是否有新版本，有则弹窗提示。
    // 延迟 1.6s 执行：避开首帧渲染与首页网络请求的争抢；
    // RootPage 是应用根路由，initState 每次冷启动恰好执行一次。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 1600), _autoCheckUpdate);
    });
  }

  /// 自动检测更新：有新版本时弹出 [UpdateDialog]（失败静默不打扰）。
  Future<void> _autoCheckUpdate() async {
    if (!mounted) return;
    try {
      final update = await UpdateService.checkForUpdate();
      if (update == null || !mounted) return;
      await UpdateDialog.show(context, update);
    } catch (_) {
      // 检测失败静默：关于页仍有手动检测入口。
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _switchTo(int i) {
    if (i == _index) return;
    setState(() => _index = i);
    // v0.1.4：物理仿真动画设置已移除，底栏透镜自带弹簧滑移动画；
    // 页面切换统一 jumpToPage，零多余动画开销。
    _pageController.jumpToPage(i);
  }

  @override
  Widget build(BuildContext context) {
    // 只订阅底栏玻璃相关字段：拖动磨砂/折射滑杆时避免整棵页面树重建。
    final (style: glassStyle, blurEnabled: blurEffects) = context.select<
        AppState,
        ({DockGlassStyle style, bool blurEnabled})>(
      (AppState s) => (style: s.dockGlassStyle, blurEnabled: s.dockBlurEffects),
    );
    return Scaffold(
      body: PageView(
        controller: _pageController,
        onPageChanged: (int i) {
          setState(() => _index = i);
          // 同步给 Android 原生用于双击退出判断：根路由（index 任意
          // 都算根，因为 RootPage 自身就是根；非根路由由 push 进来
          // 的详情/阅读器页面占据）
          WidgetBridge.instance.isAtRoot = true;
        },
        children: const <Widget>[
          HomePage(),
          CategoryPage(),
          SearchPage(),
          ProfilePage(),
        ],
      ),
      // 悬浮胶囊底栏：transparent 容器包裹，胶囊两侧透出背景，
      // 形成「悬浮」于内容之上的 iOS 药丸观感；Scaffold 会自动垫
      // 手势条高度，edge-to-edge 下不被遮挡。
      bottomNavigationBar: LiquidGlassDock(
        destinations: const <DockDestination>[
          DockDestination(
            icon: Icons.rocket_launch_outlined,
            activeIcon: Icons.rocket_launch_rounded,
            label: '发现',
          ),
          DockDestination(
            icon: Icons.grid_view_outlined,
            activeIcon: Icons.grid_view_rounded,
            label: '分类',
          ),
          DockDestination(
            icon: Icons.search_outlined,
            activeIcon: Icons.search_rounded,
            label: '搜索',
          ),
          DockDestination(
            icon: Icons.person_outline_rounded,
            activeIcon: Icons.person_rounded,
            label: '我的',
          ),
        ],
        selectedIndex: _index,
        onSelected: _switchTo,
        style: glassStyle,
        blurEnabled: blurEffects,
      ),
    );
  }
}
