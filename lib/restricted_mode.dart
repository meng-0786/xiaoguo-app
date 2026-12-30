import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 限制级内容：用户 2026-12-30 要求去掉开关、一直保持打开。
/// 保留 ValueNotifier 让原监听它的页面照常刷新，但值永远为 true。
final restrictedEnabled = ValueNotifier<bool>(true);

Future<void> saveRestrictedEnabled(bool v) async {
  restrictedEnabled.value = v;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('restrictedEnabled', v);
  } catch (_) {}
}
