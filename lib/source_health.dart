import 'app_language.dart';
import 'core_bridge.dart';
import 'models.dart';

/// 一次站源连通性测速的结果。时间只统计目录请求的往返耗时。
class SourceCheckResult {
  const SourceCheckResult({
    required this.ok,
    required this.elapsed,
    this.error = '',
  });
  final bool ok;
  final int elapsed;
  final String error;
}

Future<SourceCheckResult> probeSource(
  AppRepository repository,
  SourceSite source,
) async {
  final watch = Stopwatch()..start();
  try {
    // 走测速专用轻量请求；原生实现只刷新分类，不拉整页目录，超时也更宽。
    await repository.probeSource(source.id);
    watch.stop();
    return SourceCheckResult(ok: true, elapsed: watch.elapsedMilliseconds);
  } catch (error) {
    watch.stop();
    return SourceCheckResult(
      ok: false,
      elapsed: watch.elapsedMilliseconds,
      error: '$error',
    );
  }
}

String sourceHealthLabel(SourceCheckResult check) => check.ok
    ? check.elapsed > 1000
          ? tr('连接较慢')
          : tr('连接正常')
    : tr('连接失败');

/// 延迟升序的成功项在前，失败项殿后；同级保持原有顺序。
List<MapEntry<String, SourceCheckResult>> rankSourceChecks(
  Map<String, SourceCheckResult> checks,
) {
  final entries = checks.entries.toList();
  entries.sort((a, b) {
    if (a.value.ok != b.value.ok) return a.value.ok ? -1 : 1;
    return a.value.elapsed.compareTo(b.value.elapsed);
  });
  return entries;
}
