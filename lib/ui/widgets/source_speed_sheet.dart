import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../models.dart';
import '../../source_health.dart';

/// 站源测速排行：打开后真实探测传入的站源，每批完成后回调最新结果。
/// 完成后成功项按延迟升序排列，失败项殿后；名称左列、延迟右列互不覆盖。
Future<void> showSourceSpeedRanking(
  BuildContext context, {
  required List<SourceSite> sources,
  required AppRepository repository,
  Map<String, SourceCheckResult> initial = const {},
  ValueChanged<Map<String, SourceCheckResult>>? onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _SourceSpeedRanking(
    sources: sources,
    repository: repository,
    initial: initial,
    onChanged: onChanged,
  ),
);

class _SourceSpeedRanking extends StatefulWidget {
  const _SourceSpeedRanking({
    required this.sources,
    required this.repository,
    required this.initial,
    this.onChanged,
  });
  final List<SourceSite> sources;
  final AppRepository repository;
  final Map<String, SourceCheckResult> initial;
  final ValueChanged<Map<String, SourceCheckResult>>? onChanged;

  @override
  State<_SourceSpeedRanking> createState() => _SourceSpeedRankingState();
}

class _SourceSpeedRankingState extends State<_SourceSpeedRanking> {
  late final Map<String, SourceCheckResult> _checks = {...widget.initial};
  var _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (_started) return;
    _started = true;
    final pending = [
      for (final source in widget.sources)
        if (!_checks.containsKey(source.id)) source,
    ];
    // 最多八路并发，每个源一返回就立刻上屏并排序；
    // 不再等同批最慢的那个，慢源不会拖住其它站的延迟显示。
    var next = 0;
    Future<void> worker() async {
      while (next < pending.length) {
        final source = pending[next++];
        final result = await probeSource(widget.repository, source);
        if (!mounted) return;
        setState(() => _checks[source.id] = result);
        widget.onChanged?.call(Map.unmodifiable(_checks));
      }
    }

    await Future.wait([
      for (var i = 0; i < pending.length && i < 8; i++) worker(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final completed = rankSourceChecks(_checks);
    final names = {for (final source in widget.sources) source.id: source.name};
    final pending = [
      for (final source in widget.sources)
        if (!_checks.containsKey(source.id)) source,
    ];
    final total = completed.length + pending.length;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('站源测速排行'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (pending.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  IconButton(
                    key: const ValueKey('speed-rank-close'),
                    tooltip: tr('关闭'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
              child: Text(
                pending.isNotEmpty
                    ? tr('正在测速 {0} 个站源，完成后按延迟从低到高排列', [total])
                    : tr('已测速 {0} 个站源 · 按延迟从低到高排列', [total]),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 20),
                itemCount: total,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  indent: 24,
                  endIndent: 24,
                  color: colors.outlineVariant.withValues(alpha: 0.55),
                ),
                itemBuilder: (context, index) {
                  if (index < completed.length) {
                    final entry = completed[index];
                    return _SpeedRow(
                      id: entry.key,
                      name: names[entry.key] ?? SourceSite.byId(entry.key).name,
                      result: entry.value,
                    );
                  }
                  final site = pending[index - completed.length];
                  return _SpeedRow(id: site.id, name: site.name, result: null);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpeedRow extends StatelessWidget {
  const _SpeedRow({required this.id, required this.name, this.result});
  final String id;
  final String name;
  final SourceCheckResult? result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final check = result;
    final color = check == null
        ? colors.outline
        : check.ok
        ? (check.elapsed > 1000 ? Colors.orange : Colors.green)
        : colors.error;
    return Padding(
      key: ValueKey('speed-row-$id'),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              key: ValueKey('speed-name-$id'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 16),
          if (check == null)
            SizedBox.square(
              dimension: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.outlineVariant,
                ),
              ),
            )
          else ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
            const SizedBox(width: 6),
            Text(
              check.ok ? '${check.elapsed} ms' : tr('连接失败'),
              key: ValueKey('speed-latency-$id'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: check.ok ? colors.onSurfaceVariant : colors.error,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
