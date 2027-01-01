import 'package:flutter/material.dart';

/// HGhubX 3.10.4 设置/播放设置/弹幕搜索面板的固定配色。
///
/// 这些页面的对照目标是 HGhubX 的浅色主题（--p-s1 白卡、--p-primary 墨色、
/// --p-accent 红）和深色主题（--p-s1 #14171f、--p-primary 白、--p-accent
/// #ff6e66）。不跟随小果的种子色，避免主题色把开关/选中态染成蓝色。
class HgPalette {
  const HgPalette(this.dark);

  final bool dark;

  factory HgPalette.of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const HgPalette(true)
      : const HgPalette(false);

  Color get surface => dark ? const Color(0xFF14171F) : const Color(0xFFFFFFFF);
  Color get s2 => dark ? const Color(0xFF1B1F29) : const Color(0xFFF6F8FB);
  Color get s3 => dark ? const Color(0xFF242936) : const Color(0xFFEBEEF3);
  Color get on => dark ? const Color(0xFFF4F6FA) : const Color(0xFF141821);
  Color get mut => dark ? const Color(0xFFA9B2C3) : const Color(0xFF505868);
  Color get dim => dark ? const Color(0xFF8A94A8) : const Color(0xFF616A7C);
  Color get primary => dark ? const Color(0xFFF4F6FA) : const Color(0xFF141821);
  Color get onPrimary =>
      dark ? const Color(0xFF0C0E12) : const Color(0xFFFFFFFF);
  Color get accent => dark ? const Color(0xFFFF6E66) : const Color(0xFFC9332B);
  Color get pc => dark ? const Color(0xFF2B1A1D) : const Color(0xFFFDEBE9);
  Color get onPc => dark ? const Color(0xFFFFD8D4) : const Color(0xFF8E231C);
  Color get edge => dark ? const Color(0x17E0EAFC) : const Color(0x17121826);
  Color get subheadBg =>
      dark ? const Color(0x07FFFFFF) : const Color(0x070F1726);
  Color get switchOn => accent;
  Color get switchOff =>
      dark ? const Color(0xFF353C4D) : const Color(0xFFD0D7E2);
  Color get switchKnob => const Color(0xFFFFFFFF);
  Color get playbackIconBg => dark
      ? Color.alphaBlend(
          const Color(0xFF34D399).withValues(alpha: 0.17),
          surface,
        )
      : const Color(0xFFD1FAE5);
  Color get playbackIconFg =>
      dark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);
}

/// 标记“正在设置首页的展开内容里”。展开时 HGhubX 的内容直接放在同一张
/// 组卡片中，不允许多套一层白卡；HgSurfaceCard / SettingsCard 读到后会
/// 自动去掉自己的圆角外框，只保留内容与分隔线。
class HgEmbeddedScope extends InheritedWidget {
  const HgEmbeddedScope({
    super.key,
    required this.embedded,
    required super.child,
  });

  final bool embedded;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HgEmbeddedScope>()?.embedded ??
      false;

  @override
  bool updateShouldNotify(HgEmbeddedScope oldWidget) =>
      oldWidget.embedded != embedded;
}

/// HGhubX `.ios-setting-group`：圆角 20，白底（深色 #14171f），细边。
class HgSurfaceCard extends StatelessWidget {
  const HgSurfaceCard({
    super.key,
    required this.child,
    this.radius = 20,
    this.color,
    this.showBorder = true,
  });

  final Widget child;
  final double radius;
  final Color? color;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    if (HgEmbeddedScope.of(context)) return child;
    final p = HgPalette.of(context);
    return Material(
      color: color ?? p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: showBorder
            ? BorderSide(color: p.edge, width: 1)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// HGhubX `.ios-setting-icon`：36 圆形图标（标题/分段小标题可自定义尺寸与圆角）。
class HgSettingIcon extends StatelessWidget {
  const HgSettingIcon({
    super.key,
    required this.icon,
    this.size = 36,
    this.iconSize = 16,
    this.background,
    this.foreground,
    this.radius,
  });

  final IconData icon;
  final double size;
  final double iconSize;
  final Color? background;
  final Color? foreground;

  /// null = 正圆；分段小标题传 7。
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final oval = radius == null || radius == size / 2;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background ?? p.playbackIconBg,
        shape: oval ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: oval ? null : BorderRadius.circular(radius!),
      ),
      child: Icon(icon, size: iconSize, color: foreground ?? p.playbackIconFg),
    );
  }
}

/// HGhubX `.ios-settings-fields > .ios-settings-subhead`：
/// 12.5/650 灰字、40 高、2.8% 底色、底部细线、24×24 圆角 7 图标。
class HgSubhead extends StatelessWidget {
  const HgSubhead({super.key, required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: p.subheadBg,
        border: Border(bottom: BorderSide(color: p.edge, width: 1)),
      ),
      child: Row(
        children: [
          HgSettingIcon(icon: icon, size: 24, iconSize: 13, radius: 7),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                letterSpacing: 0.25,
                fontWeight: FontWeight.w600,
                color: p.mut,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// HGhubX `.ios-settings-row`：左 36 图标 + 标题 14/600 + 说明 12 灰 + 右侧控件。
class HgSettingRow extends StatelessWidget {
  const HgSettingRow({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.trailingExpanded = false,
    this.below,
    this.onTap,
    this.iconSize = 36,
    this.iconIconSize = 16,
    this.iconRadius,
    this.iconBackground,
    this.iconForeground,
    this.minHeight = 66,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 12),
    this.gap = 12,
    this.titleSize = 14,
    this.divider = true,
    this.enabled = true,
  });

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool trailingExpanded;
  final Widget? below;
  final VoidCallback? onTap;
  final double iconSize;
  final double iconIconSize;
  final double? iconRadius;
  final Color? iconBackground;
  final Color? iconForeground;
  final double minHeight;
  final EdgeInsets padding;
  final double gap;
  final double titleSize;
  final bool divider;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final lead =
        leading ??
        (icon == null
            ? null
            : HgSettingIcon(
                icon: icon!,
                size: iconSize,
                iconSize: iconIconSize,
                radius: iconRadius,
                background: iconBackground,
                foreground: iconForeground,
              ));
    final copy = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: titleSize,
            height: 1.35,
            fontWeight: FontWeight.w600,
            color: p.on,
          ),
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              subtitle!,
              style: TextStyle(fontSize: 12, height: 1.35, color: p.mut),
            ),
          ),
      ],
    );

    Widget body = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: padding,
        child: Opacity(
          opacity: enabled ? 1 : .45,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (lead != null) ...[lead, SizedBox(width: gap)],
                  if (trailing != null && trailingExpanded) ...[
                    // HGhubX 的「自动连播 / 画面尺寸」：标题不被压缩，
                    // 右侧内联分段控件吃掉剩余宽度。
                    copy,
                    const SizedBox(width: 8),
                    Expanded(child: trailing!),
                  ] else ...[
                    Expanded(child: copy),
                    if (trailing != null) ...[
                      const SizedBox(width: 8),
                      trailing!,
                    ],
                  ],
                ],
              ),
              if (below != null)
                Padding(padding: const EdgeInsets.only(top: 10), child: below!),
            ],
          ),
        ),
      ),
    );
    if (onTap != null && enabled) {
      body = InkWell(onTap: onTap, child: body);
    }
    if (!divider) return body;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.edge, width: 1)),
      ),
      child: body,
    );
  }
}

typedef HgSegment<T> = ({T value, String label});

/// HGhubX `.ios-segmented`：999 胶囊灰底、选中墨底白字（深色反色）。
class HgSegmented<T> extends StatelessWidget {
  const HgSegmented({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.enabled = true,
    this.itemHeight = 36,
    this.fontSize = 13,
    this.itemPadding = const EdgeInsets.symmetric(horizontal: 4),
    this.keyFor,
  });

  final T value;
  final List<HgSegment<T>> options;
  final ValueChanged<T>? onChanged;
  final bool enabled;
  final double itemHeight;
  final double fontSize;
  final EdgeInsetsGeometry itemPadding;
  final Key Function(T value)? keyFor;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final active = onChanged != null && enabled;
    return Opacity(
      opacity: active ? 1 : .45,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: p.s3,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: p.edge, width: 1),
        ),
        child: Row(
          spacing: 2,
          children: [
            for (final option in options)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final selected = option.value == value;
                    return Semantics(
                      button: true,
                      selected: selected,
                      child: GestureDetector(
                        key: keyFor?.call(option.value),
                        behavior: HitTestBehavior.opaque,
                        onTap: active ? () => onChanged!(option.value) : null,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOut,
                          height: itemHeight,
                          alignment: Alignment.center,
                          padding: itemPadding,
                          decoration: BoxDecoration(
                            color: selected ? p.primary : Colors.transparent,
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: selected
                                ? const [
                                    BoxShadow(
                                      color: Color(0x1F000000),
                                      blurRadius: 4,
                                      offset: Offset(0, 1),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Text(
                            option.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: fontSize,
                              height: 1.2,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: selected ? p.onPrimary : p.mut,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// HGhubX `.ios-filter-pill`：小号圆角胶囊按钮。
class HgPillButton extends StatelessWidget {
  const HgPillButton({
    super.key,
    required this.label,
    this.active = false,
    this.onTap,
    this.enabled = true,
    this.minHeight = 36,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;
  final bool enabled;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final tappable = onTap != null && enabled;
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: Material(
        color: active ? p.primary : p.s2,
        shape: StadiumBorder(side: BorderSide(color: p.edge, width: 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tappable ? onTap : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: active ? p.onPrimary : p.on,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// HGhubX `.ios-select-control`：白底/浅灰底小圆角下拉 + chevron。
class HgSelect<T> extends StatelessWidget {
  const HgSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.maxWidth = 168,
  });

  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final enabled = onChanged != null;
    final label = options[value] ?? '$value';
    return PopupMenuButton<T>(
      enabled: enabled,
      tooltip: '',
      position: PopupMenuPosition.under,
      color: p.surface,
      onSelected: onChanged,
      itemBuilder: (context) => [
        for (final entry in options.entries)
          PopupMenuItem<T>(
            value: entry.key,
            height: 40,
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: entry.key == value
                      ? Icon(Icons.check_rounded, size: 16, color: p.accent)
                      : null,
                ),
                Expanded(
                  child: Text(
                    entry.value,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: entry.key == value ? p.accent : p.on,
                      fontWeight: entry.key == value
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, minHeight: 36),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 0, 6, 0),
          decoration: BoxDecoration(
            color: p.s2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.edge, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.on,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 17, color: p.mut),
            ],
          ),
        ),
      ),
    );
  }
}

/// HGhubX 设置里的普通按钮（主按钮 = 墨色底 / 深色反色）。
class HgButton extends StatelessWidget {
  const HgButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.primary = false,
    this.minHeight = 44,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool primary;
  final double minHeight;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    final enabled = onTap != null;
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 15, color: primary ? p.onPrimary : p.on),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: primary ? p.onPrimary : p.on,
            ),
          ),
        ),
      ],
    );
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: Material(
        color: primary ? p.primary : p.s2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: primary ? Colors.transparent : p.edge),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: expand ? content : Center(widthFactor: 1, child: content),
            ),
          ),
        ),
      ),
    );
  }
}

/// 小号 HG 风格滑块（透明度/字号等）。
class HgSlider extends StatelessWidget {
  const HgSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = HgPalette.of(context);
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 6,
        activeTrackColor: p.accent,
        inactiveTrackColor: p.s3,
        thumbColor: p.surface,
        overlayColor: p.accent.withValues(alpha: .12),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
        trackShape: const RoundedRectSliderTrackShape(),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        showValueIndicator: ShowValueIndicator.never,
      ),
      child: SizedBox(
        height: 36,
        child: Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ),
    );
  }
}
