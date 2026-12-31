import 'package:flutter/material.dart';

import '../../app_language.dart';

/// 2026-12-30 外观改版：直接采用 HGhubX（zxsos/HGhubX）的 iOS 主题 token 与控件参数。
/// 取自上游 src/styles/ios.css（浅色/深色变量）、.ios-filter-pill、.ios-surface、
/// .ios-subpage-header / .ios-subpage-bar。
class HubPalette {
  const HubPalette({
    required this.bg,
    required this.s1,
    required this.s2,
    required this.s3,
    required this.s4,
    required this.on,
    required this.mut,
    required this.dim,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.pc,
    required this.onPc,
    required this.edge,
    required this.danger,
    required this.success,
    required this.dark,
  });

  final Color bg;
  final Color s1;
  final Color s2;
  final Color s3;
  final Color s4;
  final Color on;
  final Color mut;
  final Color dim;
  final Color primary;
  final Color onPrimary;
  final Color accent;
  final Color pc;
  final Color onPc;
  final Color edge;
  final Color danger;
  final Color success;
  final bool dark;

  static const light = HubPalette(
    bg: Color(0xFFF3F5F8),
    s1: Color(0xFFFFFFFF),
    s2: Color(0xFFF6F8FB),
    s3: Color(0xFFE7EBF1),
    s4: Color(0xFFD0D7E2),
    on: Color(0xFF141821),
    mut: Color(0xFF505868),
    dim: Color(0xFF616A7C),
    primary: Color(0xFF141821),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFFC9332B),
    pc: Color(0xFFFDEBE9),
    onPc: Color(0xFF8E231C),
    edge: Color(0x17121826),
    danger: Color(0xFFA82A24),
    success: Color(0xFF1B5E36),
    dark: false,
  );

  static const darkPalette = HubPalette(
    bg: Color(0xFF0C0E12),
    s1: Color(0xFF14171F),
    s2: Color(0xFF1B1F29),
    s3: Color(0xFF242936),
    s4: Color(0xFF353C4D),
    on: Color(0xFFF4F6FA),
    mut: Color(0xFFA9B2C3),
    dim: Color(0xFF8A94A8),
    primary: Color(0xFFF4F6FA),
    onPrimary: Color(0xFF0C0E12),
    accent: Color(0xFFFF6E66),
    pc: Color(0xFF2B1A1D),
    onPc: Color(0xFFFFD8D4),
    edge: Color(0x17E0EAFC),
    danger: Color(0xFFFF8680),
    success: Color(0xFF7FD49C),
    dark: true,
  );

  static HubPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? darkPalette : light;
}

class HubHeader extends StatelessWidget {
  const HubHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.showBack = true,
    this.icon,
  });
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final bool showBack;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: p.s1,
        border: Border(bottom: BorderSide(color: p.edge)),
      ),
      padding: const EdgeInsets.fromLTRB(6, 6, 10, 8),
      child: Row(
        children: [
          if (showBack)
            IconButton(
              tooltip: tr('返回'),
              iconSize: 20,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              icon: Icon(Icons.arrow_back_ios_new_rounded, color: p.on),
              onPressed: () => Navigator.of(context).maybePop(),
            )
          else
            const SizedBox(width: 12),
          if (icon != null) ...[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: p.pc,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 18, color: p.onPc),
            ),
            const SizedBox(width: 10),
          ] else
            const SizedBox(width: 4),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                    color: p.on,
                  ),
                ),
                if (subtitle != null && subtitle!.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.2,
                        color: p.mut,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// 对应 X 的 .ios-surface：bg-s1 + 22 圆角 + p-4 + 极轻阴影，无硬描边。
class HubCard extends StatelessWidget {
  const HubCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: p.s1,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: p.dark ? 0.28 : 0.05),
            blurRadius: p.dark ? 10 : 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// 对应 X 的 .ios-filter-pill：min-height 36、padding 7x14、圆角 999、
/// 背景 p-s3、文字 p-mut、字号 13 / 600。选中态按 X 的 .is-active 用 p-primary。
class HubPill extends StatelessWidget {
  const HubPill({
    super.key,
    required this.label,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.icon,
    this.trailing,
    this.fontSize = 13,
  });
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final IconData? icon;
  final Widget? trailing;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    // HGhubX .ios-filter-pill：粉色选中态 + 淡描边（不是黑底白字）。
    final fg = selected ? p.onPc : p.mut;
    final border = selected
        ? Color.alphaBlend(p.accent.withValues(alpha: 0.44), p.edge)
        : p.edge;
    return Material(
      color: selected ? p.pc : p.s3,
      shape: StadiumBorder(side: BorderSide(color: border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 15, color: selected ? p.onPc : p.mut),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: fontSize,
                      height: 1.35,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: fg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 4), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 筛选输入框：采用 X 的 p-s1 表面 + 999 圆角 + ios-edge 细边，字号 14。
class HubFilterField extends StatelessWidget {
  const HubFilterField({
    super.key,
    required this.hint,
    this.controller,
    this.onChanged,
    this.autofocus = false,
    this.onSubmitted,
  });
  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    return TextField(
      controller: controller,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      autofocus: autofocus,
      textInputAction: TextInputAction.search,
      style: TextStyle(fontSize: 14, color: p.on),
      cursorColor: p.accent,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontSize: 14, color: p.mut),
        isDense: true,
        filled: true,
        fillColor: p.s1,
        prefixIcon: Icon(Icons.search_rounded, size: 19, color: p.dim),
        contentPadding: const EdgeInsets.symmetric(vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: p.edge),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: p.edge),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(999),
          borderSide: BorderSide(color: p.accent, width: 1.5),
        ),
      ),
    );
  }
}

/// 卡片区标题：对应 X 的 text-[14.5px] font-bold text-on；右侧计数 text-[12px] text-dim。
class HubSectionTitle extends StatelessWidget {
  const HubSectionTitle({
    super.key,
    required this.title,
    this.trailing,
    this.icon,
  });
  final String title;
  final Widget? trailing;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 15, color: p.primary),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: p.on,
            ),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// X 的 40x40 圆形导航按钮（返回/刷新等）。
class HubNavButton extends StatelessWidget {
  const HubNavButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = HubPalette.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: 20,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      icon: Icon(icon, color: p.on),
    );
  }
}
