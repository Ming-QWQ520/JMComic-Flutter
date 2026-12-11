import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../state/app_state.dart';
import '../../widgets/liquid_glass.dart';

/// 底栏液态玻璃调节页（对齐 ashshay/hobo 的 dock_glass_settings_page）。
///
/// 上方为可滚动的高对比预览流 + 真实可交互底栏；下方为风格切换与
/// 磨砂 / 折射双滑杆控制区。拖动滑杆实时预览，松手统一落盘。
class DockGlassSettingsPage extends StatefulWidget {
  const DockGlassSettingsPage({super.key});

  @override
  State<DockGlassSettingsPage> createState() => _DockGlassSettingsPageState();
}

class _DockGlassSettingsPageState extends State<DockGlassSettingsPage> {
  int _previewTab = 0;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isCrystal = state.dockStyle == DockGlassPreset.crystal;
    final frostPct = (state.dockFrost * 100).round();
    final refractPct = (state.dockRefraction * 100).round();
    final modified = state.dockBlurEffects == false ||
        state.dockStyle != DockGlassPreset.prism ||
        (state.dockFrost - 0.2).abs() >= 0.005 ||
        (state.dockRefraction - 0.85).abs() >= 0.005;

    return Scaffold(
      appBar: AppBar(
        title: const Text('底栏液态玻璃'),
        actions: <Widget>[
          if (modified)
            TextButton(
              onPressed: () {
                HapticFeedback.selectionClick();
                state.resetDockGlass();
              },
              child: const Text('恢复默认'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: <Widget>[
          // ---------- 预览区：滚动内容 + 真实底栏 ----------
          Expanded(
            child: ClipRect(
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: ListView(
                      key: const ValueKey('dock-glass-preview-list'),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 128),
                      children: <Widget>[
                        Text(
                          '实时预览 · 上下滚动卡片，点击下方底栏切换透镜',
                          style: tt.labelSmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 10),
                        _PreviewCard(
                          title: '如何在高通透液态玻璃与清晰阅读之间取得平衡？',
                          body: '将磨砂设为 0% 时，底栏如同纯透明水晶镜片，背后每一行正文与配图都会清晰透出并在边缘产生曲率弯折；'
                          '若经常在纯文字时间线浏览，可将磨砂轻拉到 15%-30% 获得更柔和的对比度。',
                          footer: '浏览 1.2 万 · 收藏 386 · 刚刚',
                        ),
                        const SizedBox(height: 12),
                        _GradientPreviewCard(),
                        const SizedBox(height: 12),
                        _PreviewCard(
                          title: '密集文字穿透测试 · 0123456789',
                          body: '可以随时拖动下方「磨砂效果」与「玻璃折射」滑块，对比 0% 纯透水晶质感与 20%-55% '
                              '轻雾质感在文字密集页面上的阅读舒适度。',
                          footer: null,
                        ),
                        const SizedBox(height: 12),
                        _ColorRibbonCard(),
                        const SizedBox(height: 12),
                        _PreviewCard(
                          title: '长列表滚动时，边缘折射比纯半透明更有层次',
                          body: '当彩色卡片和文字滚入底栏下缘时，光线沿圆角胶囊边缘发生曲率弯折，让悬浮底栏自然从内容上方“浮”出来，而不是生硬地盖在内容上面。',
                          footer: 'JMComic-Flutter · 深色主题 · 10 分钟前',
                        ),
                      ],
                    ),
                  ),
                  // 真实底栏预览（可点击切换透镜）。
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LiquidGlassDock(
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
                      selectedIndex: _previewTab,
                      onSelected: (int i) =>
                          setState(() => _previewTab = i),
                      style: state.dockGlassStyle,
                      blurEnabled: state.dockBlurEffects,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // ---------- 控制区 ----------
          SafeArea(
            top: false,
            child: Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.9),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(22),
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: cs.shadow.withValues(
                        alpha: Theme.of(context).brightness == Brightness.dark
                            ? 0.36
                            : 0.08),
                    blurRadius: 18,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // 模糊总开关：关闭时提示一键开启。
                  if (!state.dockBlurEffects)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: cs.primary.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                '模糊效果总开关已关闭，开启后底栏液态玻璃实时生效',
                                style: tt.bodySmall
                                    ?.copyWith(color: cs.onSurface),
                              ),
                            ),
                            Switch(
                              value: state.dockBlurEffects,
                              onChanged: (bool v) =>
                                  state.setDockBlurEffects(v),
                            ),
                          ],
                        ),
                      ),
                    ),
                  // 风格切换胶囊。
                  SegmentedButton<DockGlassPreset>(
                    style: SegmentedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 10),
                    ),
                    segments: const <ButtonSegment<DockGlassPreset>>[
                      ButtonSegment<DockGlassPreset>(
                        value: DockGlassPreset.prism,
                        label: Text('Prism 磨砂'),
                        icon: Icon(Icons.blur_on_rounded, size: 17),
                      ),
                      ButtonSegment<DockGlassPreset>(
                        value: DockGlassPreset.crystal,
                        label: Text('清透液态玻璃'),
                        icon: Icon(Icons.water_drop_outlined, size: 17),
                      ),
                    ],
                    selected: <DockGlassPreset>{state.dockStyle},
                    onSelectionChanged: (Set<DockGlassPreset> s) {
                      HapticFeedback.selectionClick();
                      state.setDockStyle(s.first);
                    },
                  ),
                  const SizedBox(height: 14),
                  if (!isCrystal) ...<Widget>[
                    Text(
                      '当前使用 Prism 默认磨砂胶囊，在密集文字上方保持高对比度。'
                      '切换到「清透液态玻璃」后可分别调节磨砂程度与边缘折射强度。',
                      style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          height: 1.45),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.tonal(
                      onPressed: () => state
                          .setDockStyle(DockGlassPreset.crystal),
                      child: const Text('切换为清透液态玻璃'),
                    ),
                  ] else ...<Widget>[
                    Row(
                      children: <Widget>[
                        _PresetChip(
                          label: '纯透强折射',
                          active: frostPct == 0 && refractPct == 100,
                          onTap: () => _applyPreset(state, 0.0, 1.0),
                        ),
                        const SizedBox(width: 8),
                        _PresetChip(
                          label: '轻雾清透',
                          active: frostPct == 20 && refractPct == 85,
                          onTap: () => _applyPreset(state, 0.20, 0.85),
                        ),
                        const SizedBox(width: 8),
                        _PresetChip(
                          label: '柔雾玻璃',
                          active: frostPct == 55 && refractPct == 60,
                          onTap: () => _applyPreset(state, 0.55, 0.60),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _SliderRow(
                      title: '磨砂效果',
                      value: state.dockFrost,
                      valueText: '$frostPct%',
                      leftLabel: '透明',
                      rightLabel: '磨砂',
                      onChanged: (double v) => state.setDockFrost(v),
                    ),
                    const SizedBox(height: 8),
                    _SliderRow(
                      title: '玻璃折射',
                      value: state.dockRefraction,
                      valueText: '$refractPct%',
                      leftLabel: '无折射',
                      rightLabel: '强折射',
                      onChanged: (double v) => state.setDockRefraction(v),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _applyPreset(AppState state, double frost, double refraction) {
    HapticFeedback.selectionClick();
    state
      ..setDockStyle(DockGlassPreset.crystal)
      ..setDockFrost(frost)
      ..setDockRefraction(refraction);
  }
}

/// 预设胶囊（对齐 hobo _PresetChip）。
class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Material(
        color: active
            ? cs.primary.withValues(alpha: 0.16)
            : cs.onSurface.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(100),
        child: InkWell(
          borderRadius: BorderRadius.circular(100),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 滑杆行：名称 + 数值 + 左右端标签（对齐 hobo _GlassSliderRow）。
class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.title,
    required this.value,
    required this.valueText,
    required this.leftLabel,
    required this.rightLabel,
    required this.onChanged,
  });

  final String title;
  final double value;
  final String valueText;
  final String leftLabel;
  final String rightLabel;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              title,
              style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            Text(
              valueText,
              style: tt.labelMedium?.copyWith(
                  color: cs.primary, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        Row(
          children: <Widget>[
            SizedBox(
              width: 48,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  leftLabel,
                  maxLines: 1,
                  softWrap: false,
                  style: tt.labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ),
            Expanded(
              child: Slider(
                value: value.clamp(0.0, 1.0),
                onChanged: onChanged,
              label: valueText,
              ),
            ),
            SizedBox(
              width: 48,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  rightLabel,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  softWrap: false,
                  style: tt.labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 文本预览卡（对齐 hobo _TextContrastPreviewCard）。
class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.title,
    required this.body,
    this.footer,
  });

  final String title;
  final String body;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: tt.titleSmall
                ?.copyWith(fontWeight: FontWeight.w800, height: 1.35),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: tt.bodySmall?.copyWith(height: 1.6, fontSize: 13.5),
          ),
          if (footer != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              footer!,
              style: tt.labelSmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// 彩色渐变预览卡：滚到底栏背后观察玻璃透感（对齐 hobo _SpectrumPreviewCard）。
class _GradientPreviewCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 118,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const <Color>[
              Color(0xFF0A4D8C),
              Color(0xFF1A7F7A),
              Color(0xFFD96B27),
            ]
            : const <Color>[
                Color(0xFF1D74F5),
                Color(0xFF12B886),
                Color(0xFFFF7A45),
              ],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Row(
            children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.24),
                borderRadius: BorderRadius.circular(100),
              ),
              child: const Text(
                'LIQUID GLASS',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            const Spacer(),
            Text(
              '01 · 02 · 03',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.9),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            ],
          ),
          Text(
            '把这张彩色卡片滑到底栏背后，观察胶囊边缘的光线弯折与高光',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.95),
              fontSize: 14.5,
              height: 1.35,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 六色色带预览卡（对齐 hobo _ColorRibbonPreviewCard）。
class _ColorRibbonCard extends StatelessWidget {
  static const List<Color> _swatches = <Color>[
    Color(0xFF2563EB),
    Color(0xFF06B6D4),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEF4444),
    Color(0xFFA855F7),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          height: 56,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: _swatches,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '高对比色带对照：滑到底栏背后观察磨砂与折射的平衡',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }
}
