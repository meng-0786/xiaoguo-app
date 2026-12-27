import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'focus_ring.dart';

/// 选项胶囊半透明度：透出自定义背景，字仍看得清。
const double capsuleAlpha = .55;

class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.children});
  final List<Widget> children;

  // 一个选项一个独立半透明胶囊，选项之间留空隙、不连在一起。
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTileTheme.merge(
      titleTextStyle: Theme.of(context).textTheme.titleSmall,
      child: Column(
        spacing: 8,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final child in children)
            Material(
              color: colors.surfaceContainer.withValues(alpha: capsuleAlpha),
              shape: smoothShape(
                18,
                side: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: .35),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
        ],
      ),
    );
  }
}

class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconBackground,
    this.iconForeground,
    this.value,
    this.trailing,
    this.onTap,
    this.enabled = true,
    this.compact = false,
  });
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconBackground;
  final Color? iconForeground;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact = this.compact || (ListTileTheme.of(context).dense ?? false);
    return TileFocus(
      builder: (focusNode) => ListTile(
        focusNode: focusNode,
        minTileHeight: compact
            ? (subtitle == null ? 46 : 56)
            : (subtitle == null ? 56 : 68),
        contentPadding: compact
            ? const EdgeInsets.fromLTRB(14, 1, 10, 1)
            : const EdgeInsets.fromLTRB(16, 4, 12, 4),
        horizontalTitleGap: compact ? 12 : 14,
        leading: icon == null
            ? null
            : Container(
                width: compact ? 34 : 38,
                height: compact ? 34 : 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: iconBackground,
                  borderRadius: BorderRadius.circular(compact ? 11 : 12),
                ),
                child: Icon(
                  icon,
                  size: compact ? 20 : 22,
                  color: iconForeground ?? colors.onSurfaceVariant,
                ),
              ),
        titleTextStyle: compact
            ? Theme.of(context).textTheme.titleSmall?.copyWith(
                fontSize: 13.5,
                height: 1.2,
                fontWeight: FontWeight.w600,
              )
            : ListTileTheme.of(context).titleTextStyle ??
                  Theme.of(context).textTheme.titleSmall,
        title: Text(title),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle!,
                style: compact
                    ? Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        height: 1.25,
                        color: colors.onSurfaceVariant,
                      )
                    : null,
              ),
        trailing:
            trailing ??
            (value == null && onTap == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      if (value case final value?)
                        Text(
                          value,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      if (onTap != null)
                        Icon(
                          Icons.chevron_right_rounded,
                          size: compact ? 20 : null,
                          color: colors.onSurfaceVariant,
                        ),
                    ],
                  )),
        onTap: onTap,
        enabled: enabled,
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.action,
    this.onAction,
    this.padding = const EdgeInsets.fromLTRB(20, 12, 8, 0),
  });
  final String title;
  final String? action;
  final VoidCallback? onAction;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: SizedBox(
      height: 40,
      child: Row(
        children: [
          Container(
            width: 3,
            height: 16,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
          ),
          if (action != null)
            FocusRing(
              radius: 999,
              child: TextButton(onPressed: onAction, child: Text(action!)),
            ),
        ],
      ),
    ),
  );
}
