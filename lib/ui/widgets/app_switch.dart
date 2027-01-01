import 'package:flutter/material.dart';

import '../../switch_style.dart';

/// 全 App 统一开关：统一使用 Material 的普通滑动开关。
/// 2027-01-01：用户要求去掉之前自绘的太阳/月亮样式，对齐 HGhubX 的简洁开关。
/// 保留 styleOverride 参数只为兼容旧的调用点；不再按样式绘制。
class AppSwitch extends StatelessWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.styleOverride,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// 兼容参数，已不生效。
  final SwitchStyle? styleOverride;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 52,
      height: 44,
      child: Center(
        child: Transform.scale(
          scale: 0.85,
          child: Switch(
            value: value,
            onChanged: onChanged,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ),
    );
  }
}
