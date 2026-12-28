import 'package:flutter/foundation.dart';

/// 模块安装 / 更新成功的进程内通知。
///
/// 安装流程负责清掉被更新站源的 Native 缓存；这里再通知已经加载的页面，
/// 让正在查看的站源立即重建，其他站源等下次切过去时强制刷新。
class ModuleUpdateEvents extends ChangeNotifier {
  String? _latestSource;

  String? get latestSource => _latestSource;

  void publish(String source) {
    if (source.isEmpty) return;
    _latestSource = source;
    notifyListeners();
  }
}
