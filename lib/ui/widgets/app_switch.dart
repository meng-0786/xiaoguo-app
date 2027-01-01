import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../switch_style.dart';
import 'hg_settings_ui.dart';

/// 全 App 统一开关。
///
/// 2027-01-01 用户确认：不保留太阳/月亮等自定义开关样式；所有开关统一按
/// HGhubX 3.10.4 的普通红/灰 52×28 胶囊：开=红（浅色 #c9332b / 深色
/// #ff6e66）、关=灰（#d0d7e2）、白色 22 圆钮。点击区域仍是 52×44。
///
/// `styleOverride` / `SwitchStyle` 只为旧调用和旧设置兼容保留，不再改变外观。
class AppSwitch extends StatefulWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.styleOverride,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// 旧版样式列表兼容字段；现在所有开关外观都是 HGhubX 红/灰。
  final SwitchStyle? styleOverride;

  @override
  State<AppSwitch> createState() => _AppSwitchState();
}

class _AppSwitchState extends State<AppSwitch> {
  bool _pressed = false;

  void _toggle() {
    if (widget.onChanged == null) return;
    HapticFeedback.selectionClick();
    widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final p = HgPalette.of(context);
    return ValueListenableBuilder<SwitchStyle>(
      valueListenable: switchStyle,
      builder: (context, _, _) => Semantics(
        toggled: widget.value,
        enabled: enabled,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? _toggle : null,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          child: SizedBox(
            width: 52,
            height: 44,
            child: Center(
              child: Opacity(
                opacity: enabled ? 1 : .5,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  width: 52,
                  height: 28,
                  decoration: BoxDecoration(
                    color: widget.value ? p.switchOn : p.switchOff,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        left: widget.value ? 27 : 3,
                        top: 3,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: p.switchKnob,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: _pressed ? .24 : .18,
                                ),
                                blurRadius: _pressed ? 4 : 3,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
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
