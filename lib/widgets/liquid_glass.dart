import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 底栏液态玻璃风格预设（对齐 hobo DockGlassPreset）。
enum DockGlassPreset {
  /// Prism：iOS 式磨砂胶囊（固定磨砂，密集文字上方高对比）。
  prism,

  /// Crystal：清透液态玻璃（磨砂 / 折射强度独立可调）。
  crystal,
}

/// 底栏液态玻璃外观配置。
///
/// - [preset] prism = 标准磨砂；crystal = 清透可调；
/// - [frost] 磨砂 0..1：控制模糊半径（0..24dp）与表面蒙纱不透明度；
/// - [refraction] 折射 0..1：控制边缘亮环宽度与高光强度（shader 折射
///   的无着色器近似：边缘内发光 + 顶部高光随强度增强）。
@immutable
class DockGlassStyle {
  const DockGlassStyle.prism()
      : preset = DockGlassPreset.prism,
        frost = 0,
        refraction = 1;

  const DockGlassStyle.crystal({this.frost = 0.2, this.refraction = 0.85})
      : preset = DockGlassPreset.crystal;

  final DockGlassPreset preset;
  final double frost;
  final double refraction;

  /// 模糊效果总开关关闭时的静态玻璃（无 BackdropFilter，省 GPU）。
  bool get wantsBlur => true;

  /// 实际生效的模糊 sigma（prism 固定 18；crystal 按磨砂 0..24 插值）。
  double get blurSigma {
    if (preset == DockGlassPreset.prism) return 18;
    final f = frost.clamp(0.0, 1.0);
    return 4 + f * 20;
  }

  /// 表面蒙纱不透明度（清透档随磨砂 0.08..0.55 插值）。
  double get veilOpacity {
    if (preset == DockGlassPreset.prism) return 1.0;
    final f = frost.clamp(0.0, 1.0);
    return 0.10 + f * 0.45;
  }

  /// 边缘亮环强度 0..1。
  double get rimStrength => refraction.clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) =>
      other is DockGlassStyle &&
      other.preset == preset &&
      other.frost == frost &&
      other.refraction == refraction;

  @override
  int get hashCode => Object.hash(preset, frost, refraction);
}

/// 底栏目的地。
class DockDestination {
  const DockDestination({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
}

/// iOS 胶囊液态玻璃底栏（借鉴 ashshay/hobo NavigationDock）。
///
/// 结构（自下而上）：
/// 1. BackdropFilter 高斯模糊 + 饱和度提升（液态观感的来源）；
/// 2. 半透明蒙纱渐变（prism 磨砂 / crystal 清透）；
/// 3. 顶部 45° 镜面高光（液态玻璃的"液"感）；
/// 4. 边缘亮环 + 外侧细描边（折射近似）；
/// 5. iOS 式柔和双层投影；
/// 6. 选中项背后的滑动画"透镜"胶囊（弹簧曲线）。
///
/// 所有颜色取自 [Theme]，主题切换时随 MaterialApp 重建自动跟随
/// （修复旧实现深色模式下底栏固定纯白的"不随主题变化"缺陷）。
class LiquidGlassDock extends StatelessWidget {
  const LiquidGlassDock({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.style = const DockGlassStyle.prism(),
    this.blurEnabled = true,
  });

  final List<DockDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// 液态玻璃风格（来自设置页）。
  final DockGlassStyle style;

  /// 模糊效果总开关（关闭时退化为半透明着色胶囊，不跑 saveLayer）。
  final bool blurEnabled;

  /// 胶囊内容高度（不含文字缩放）。
  static const double barHeight = 64;

  /// 屏幕左右留白。
  static const double edgeMargin = 16;

  static double heightOf(BuildContext context) =>
      barHeight + MediaQuery.textScalerOf(context).scale(10) - 10;

  void _tap(BuildContext context, int i) {
    if (i == selectedIndex) return;
    HapticFeedback.selectionClick();
    onSelected(i);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final height = heightOf(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // 旧 GlassBottomBar 的教训：深色模式把底栏固定成纯白（alpha 1.0），
    // 不随主题变化。这里全部颜色从当前 Theme 派生，主题重建即跟随。
    final Color veilTop = dark
        ? Colors.white.withValues(alpha: 0.16 * style.veilOpacity.clamp(0.3, 1.0))
        : Colors.white.withValues(alpha: 0.72 * style.veilOpacity);
    final Color veilBottom = dark
        ? Colors.white.withValues(alpha: 0.05 * style.veilOpacity.clamp(0.3, 1.0))
        : Colors.white.withValues(alpha: 0.42 * style.veilOpacity);
    final Color rim = dark
        ? Colors.white.withValues(alpha: 0.10 + 0.12 * style.rimStrength)
        : Colors.white.withValues(alpha: 0.45 + 0.30 * style.rimStrength);
    final Color rimEdge = dark
        ? Colors.white.withValues(alpha: 0.05 + 0.10 * style.rimStrength)
        : Colors.white.withValues(alpha: 0.22 + 0.28 * style.rimStrength);

    final Widget capsule = _GlassCapsule(
      style: style,
      blurEnabled: blurEnabled,
      veilTop: veilTop,
      veilBottom: veilBottom,
      rim: rim,
      rimEdge: rimEdge,
      shadows: <BoxShadow>[
        // iOS 式柔和下坠投影（对齐 hobo dockShadows）。
        BoxShadow(
          color: cs.shadow.withValues(alpha: dark ? 0.24 : 0.08),
          blurRadius: 24,
          offset: const Offset(0, 8),
        ),
        BoxShadow(
          color: cs.shadow.withValues(alpha: dark ? 0.12 : 0.04),
          blurRadius: 3,
          offset: const Offset(0, 1),
        ),
      ],
      child: _DockContent(
        destinations: destinations,
        selectedIndex: selectedIndex,
        style: style,
        onTap: (int i) => _tap(context, i),
      ),
    );

    // 胶囊宽度（对齐 hobo dockBarWidthFor）：≥5 个目的地撑满可用宽度，
    // 更少时封顶 每项 86dp（含透镜余量），宽屏/平板保持紧凑悬浮胶囊。
    final count = destinations.length;
    final double maxBarWidth =
        count >= 5 ? double.infinity : count * 86 + 16;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        edgeMargin,
        8,
        edgeMargin,
        bottomInset + 12,
      ),
      child: SizedBox(
        height: height,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxBarWidth),
            child: capsule,
          ),
        ),
      ),
    );
  }
}

/// 玻璃胶囊本体：裁剪 → 模糊 → 蒙纱 → 高光 → 描边 → 投影。
class _GlassCapsule extends StatelessWidget {
  const _GlassCapsule({
    required this.style,
    required this.blurEnabled,
    required this.veilTop,
    required this.veilBottom,
    required this.rim,
    required this.rimEdge,
    required this.shadows,
    required this.child,
  });

  final DockGlassStyle style;
  final bool blurEnabled;
  final Color veilTop;
  final Color veilBottom;
  final Color rim;
  final Color rimEdge;
  final List<BoxShadow> shadows;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(999);
    Widget glass = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: shadows,
        border: Border.all(color: rimEdge, width: 1),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: <Widget>[
            // 1. 背景：模糊 + 饱和度提升。
            if (blurEnabled)
              BackdropFilter(
                filter: ImageFilter.compose(
                  outer: ImageFilter.blur(
                    sigmaX: style.blurSigma,
                    sigmaY: style.blurSigma,
                  ),
                  inner: const ColorFilter.matrix(<double>[
                    1.08, 0, 0, 0, 0, //
                    0, 1.08, 0, 0, 0, //
                    0, 0, 1.08, 0, 0, //
                    0, 0, 0, 1, 0, //
                  ]),
                ),
                child: Container(color: Colors.transparent),
              ),
            // 2. 半透明蒙纱（上亮下暗，玻璃厚度感）。
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[veilTop, veilBottom],
                ),
              ),
            ),
            // 3. 顶部 45° 镜面高光（液态玻璃的"液"感；折射越强越亮）。
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  stops: const <double>[0, 0.42],
                  colors: <Color>[
                    Colors.white.withValues(
                      alpha:
                          (style.rimStrength * 0.30 + 0.08).clamp(0.0, 1.0),
                    ),
                    Colors.white.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
            // 4. 内容。
            Positioned.fill(child: child),
          ],
        ),
      ),
    );
    // 5. 内侧边缘亮环（折射近似）：描边内侧一圈更亮的 rim。
    if (style.rimStrength > 0.05) {
      glass = Stack(
        children: <Widget>[
          glass,
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      rim,
                      Colors.white.withValues(alpha: rim.a * 0.25),
                    ],
                  ),
                  border: Border.all(
                    color: rim.withValues(alpha: rim.a * 0.9),
                    width: 1.4,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return glass;
  }
}

/// 胶囊内容：均分目的地 + 选中透镜滑块（支持拖动切换，对齐 hobo
/// NavigationDock 的可拖透镜交互）。
///
/// - 点击任一目的地：直接切换；
/// - 按住左右拖动：透镜实时跟手，滑过每个目的地时触觉反馈；
/// - 松手：吸附到最近的目的地并切换（与点击同一条 onSelected 链路）。
class _DockContent extends StatefulWidget {
  const _DockContent({
    required this.destinations,
    required this.selectedIndex,
    required this.style,
    required this.onTap,
  });

  final List<DockDestination> destinations;
  final int selectedIndex;
  final DockGlassStyle style;
  final ValueChanged<int> onTap;

  @override
  State<_DockContent> createState() => _DockContentState();
}

class _DockContentState extends State<_DockContent> {
  /// 拖动中的透镜位置（0..count-1 的连续值）；null = 未在拖动。
  double? _dragPos;

  /// 拖动中已经触发过触觉反馈的目的地（避免重复震动）。
  int _lastHapticIndex = -1;

  void _onDragUpdate(DragUpdateDetails d, double w, int count) {
    final pos = ((_dragPos ?? widget.selectedIndex.toDouble()) +
            d.delta.dx / w * count)
        .clamp(0.0, count - 1.0);
    setState(() => _dragPos = pos);
    // 滑入新目的地区间时轻触觉反馈（对齐 hobo 透镜拖动体验）。
    final idx = (pos + 0.5).floor().clamp(0, count - 1);
    if (idx != _lastHapticIndex) {
      _lastHapticIndex = idx;
      HapticFeedback.selectionClick();
    }
  }

  void _onDragEnd(DragEndDetails _, int count) {
    final pos = _dragPos;
    setState(() {
      _dragPos = null;
      _lastHapticIndex = -1;
    });
    if (pos == null) return;
    final idx = (pos + 0.5).floor().clamp(0, count - 1);
    widget.onTap(idx);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final count = widget.destinations.length;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final w = constraints.maxWidth;
        final pitch = w / count;
        // 透镜：选中项背后的小胶囊（hobo lens 的等宽简化版）。
        final lensW = (pitch - 10).clamp(56.0, 96.0);
        // 拖动中透镜实时跟手；松手后回落到吸附的选中项（弹簧动画）。
        final double lensCenter =
            _dragPos ?? widget.selectedIndex.toDouble();
        final lensLeft = lensCenter * pitch + (pitch - lensW) / 2;
        final Color lensColor = dark
            ? Colors.white.withValues(alpha: 0.12 + 0.10 * widget.style.rimStrength)
            : cs.primary.withValues(alpha: 0.14 + 0.08 * widget.style.rimStrength);
        // 拖动中：跟随手指的目的地高亮（透镜所压住的那个）。
        final int activeIndex = _dragPos == null
            ? widget.selectedIndex
            : (lensCenter + 0.5).floor().clamp(0, count - 1);
        return GestureDetector(
          // 拖动切换：横滑移动透镜，松手吸附最近目的地。
          behavior: HitTestBehavior.deferToChild,
          onHorizontalDragUpdate: (DragUpdateDetails d) =>
              _onDragUpdate(d, w, count),
          onHorizontalDragEnd: (DragEndDetails d) => _onDragEnd(d, count),
          onHorizontalDragCancel: () => setState(() {
            _dragPos = null;
            _lastHapticIndex = -1;
          }),
          child: Stack(
            children: <Widget>[
              // 选中透镜：滑移动画（easeOutBack 轻微过冲 ≈ 弹簧仿真）。
              AnimatedPositioned(
                duration: _dragPos == null
                    ? const Duration(milliseconds: 420)
                    : Duration.zero,
                curve: Curves.easeOutBack,
                left: lensLeft,
                top: 6,
                bottom: 6,
                width: lensW,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: lensColor,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: dark
                          ? Colors.white.withValues(alpha: 0.10)
                          : Colors.white.withValues(alpha: 0.5),
                      width: 1,
                    ),
                  ),
                ),
              ),
              Row(
                children: <Widget>[
                  for (var i = 0; i < count; i++)
                    Expanded(child: _DockItem(
                      destination: widget.destinations[i],
                      selected: i == activeIndex,
                      onTap: () => widget.onTap(i),
                    )),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 单个目的地：图标 + 标签，选中态着色。
class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final DockDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // 选中色：浅色主题用深青（保证在白玻璃上的对比度），
    // 深色主题用主题青；未选中用弱化前景色。
    final Color active = dark ? cs.primary : const Color(0xFF00897B);
    final Color inactive = dark
        ? Colors.white.withValues(alpha: 0.62)
        : Colors.black.withValues(alpha: 0.55);
    return InkWell(
      onTap: onTap,
      customBorder: const StadiumBorder(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (Widget child, Animation<double> a) =>
                  ScaleTransition(scale: a, child: child),
              child: Icon(
                selected ? destination.activeIcon : destination.icon,
                key: ValueKey<String>(
                    'dock-icon-$selected-${destination.label}'),
                size: 24,
                color: selected ? active : inactive,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.0,
                letterSpacing: 0.2,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? active : inactive,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
