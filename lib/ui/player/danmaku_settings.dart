import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_language.dart';
import '../../catalog_sort.dart';
import '../../playback_preferences.dart';
import '../../playback_session.dart';
import '../widgets/app_switch.dart';
import '../widgets/focus_ring.dart';
import '../widgets/form_text_field.dart';
import '../widgets/hg_settings_ui.dart';
import '../widgets/slider_tile.dart';

/// HGhubX 3.10.4「弹幕」面板：控制 / 搜弹幕 / 样式 三个 tab。
/// 首页「更多 → 弹幕」直接打开这个列表；其他播放页的弹幕抽屉也共用。
class DanmakuSettingsList extends StatefulWidget {
  const DanmakuSettingsList({
    super.key,
    required this.session,
    required this.onFailure,
    this.shrinkWrap = false,
  });

  final PlaybackSession session;
  final VoidCallback onFailure;

  /// true = 外层高度随内容自适应（首页底部弹层用 max-height 限制）；
  /// false = 撑满父级给的高度（播放页侧栏/抽屉里）。
  final bool shrinkWrap;

  @override
  State<DanmakuSettingsList> createState() => _DanmakuSettingsListState();
}

class _DanmakuSettingsListState extends State<DanmakuSettingsList> {
  int _tab = 0;
  final _keyword = TextEditingController();

  PlaybackSession get session => widget.session;

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  Future<void> _apply(Future<void> Function() change) async {
    try {
      await change();
    } catch (_) {
      widget.onFailure();
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggle() async {
    try {
      await session.toggleDanmaku();
    } catch (_) {
      widget.onFailure();
    }
    if (mounted) setState(() {});
  }

  void _addKeyword() {
    final value = _keyword.text.trim();
    if (value.isEmpty) return;
    if (value.length > danmakuWordLength) {
      _toast(tr('单个屏蔽词最多 {0} 个字', [danmakuWordLength]));
      return;
    }
    final current = session.preferences.danmakuWords;
    final normalized = normalizeDanmakuWords([...current, value]);
    if (normalized.length == current.length) {
      _keyword.clear();
      return;
    }
    _keyword.clear();
    _apply(() async {
      if (!session.preferences.danmakuBlockEnabled) {
        await session.setDanmakuBlockEnabled(true);
      }
      await session.setDanmakuWords(normalized);
    });
  }

  void _removeKeyword(String word) {
    _apply(
      () => session.setDanmakuWords([
        for (final item in session.preferences.danmakuWords)
          if (item != word) item,
      ]),
    );
  }

  void _toast(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showServerInfo() async {
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('弹幕管理服务器')),
        content: Text(
          tr(
            '小果影视的弹幕由各站源模块直接提供，不连接单独的弹幕服务器，所以这里没有服务器地址可配置。\n\n弹幕显示、字号、颜色、透明度等请在上面的弹幕设置里调整；不支持弹幕的站源本身就没有弹幕。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.danmaku]),
    builder: (context, _) {
      final p = HgPalette.of(context);
      return Column(
        mainAxisSize: widget.shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: HgSegmented<int>(
              value: _tab,
              itemHeight: 36,
              fontSize: 13.5,
              options: const [
                (value: 0, label: '控制'),
                (value: 1, label: '搜弹幕'),
                (value: 2, label: '样式'),
              ],
              keyFor: (value) => ValueKey(
                'danmaku-tab-${const ['control', 'search', 'style'][value]}',
              ),
              onChanged: (value) => setState(() => _tab = value),
            ),
          ),
          if (widget.shrinkWrap)
            Flexible(
              fit: FlexFit.loose,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: switch (_tab) {
                    1 => _searchTab(p),
                    2 => _styleTab(p),
                    _ => _controlTab(p),
                  },
                ),
              ),
            )
          else
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                children: switch (_tab) {
                  1 => _searchTab(p),
                  2 => _styleTab(p),
                  _ => _controlTab(p),
                },
              ),
            ),
        ],
      );
    },
  );

  Widget _dmSwitchRow({
    required String title,
    String? subtitle,
    required bool value,
    required VoidCallback onTap,
    bool divider = true,
  }) => HgSettingRow(
    title: title,
    subtitle: subtitle,
    titleSize: 13.5,
    minHeight: 48,
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    divider: divider,
    trailing: AppSwitch(value: value, onChanged: (_) => onTap()),
    onTap: onTap,
  );

  List<Widget> _controlTab(HgPalette p) {
    final prefs = session.preferences;
    final offset = prefs.danmakuOffsetMs / 1000;
    final offsetLabel = offset > 0
        ? '+${_trimSeconds(offset)}s'
        : '${_trimSeconds(offset)}s';
    final status = session.danmaku.status;
    return [
      HgSurfaceCard(
        radius: 12,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _dmSwitchRow(
              title: tr('显示弹幕'),
              value: session.danmakuEnabled,
              onTap: () => unawaited(_toggle()),
            ),
            _dmSwitchRow(
              title: tr('本源自动加载弹幕'),
              subtitle: tr('开启后播放本源视频时自动匹配当前服务器'),
              value: prefs.danmakuAutoLoad,
              onTap: () => unawaited(
                _apply(
                  () => session.setDanmakuAutoLoad(!prefs.danmakuAutoLoad),
                ),
              ),
              divider: false,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      HgSurfaceCard(
        radius: 12,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(status, style: TextStyle(fontSize: 12.5, color: p.mut)),
              if (session.danmakuSupported) ...[
                const SizedBox(height: 6),
                Text(
                  '${session.detail.drama.title} · ${session.episode.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: p.on),
                ),
              ],
              const SizedBox(height: 8),
              Container(height: 1, color: p.edge),
              const SizedBox(height: 8),
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: HgButton(
                      label: tr('重新匹配'),
                      icon: Icons.refresh_rounded,
                      onTap: () {
                        session.danmaku.retry();
                        setState(() {});
                      },
                    ),
                  ),
                  Expanded(
                    child: HgButton(
                      label: tr('管理服务器'),
                      onTap: () => unawaited(_showServerInfo()),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(tr('时间偏移'), style: TextStyle(fontSize: 13, color: p.on)),
              Text(offsetLabel, style: TextStyle(fontSize: 13, color: p.mut)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            spacing: 6,
            children: [
              for (final step in const [-5.0, -0.5, 0.0, 0.5, 5.0])
                Expanded(
                  child: HgButton(
                    label: step == 0
                        ? tr('归零')
                        : step > 0
                        ? '+${_trimSeconds(step)}s'
                        : '${_trimSeconds(step)}s',
                    minHeight: 40,
                    onTap: step == 0 && offset == 0
                        ? null
                        : () => unawaited(
                            _apply(
                              () => session.setDanmakuOffsetMs(
                                ((step == 0 ? 0.0 : offset + step) * 1000)
                                    .round(),
                              ),
                            ),
                          ),
                  ),
                ),
            ],
          ),
        ],
      ),
    ];
  }

  List<Widget> _searchTab(HgPalette p) => [
    HgSurfaceCard(
      radius: 12,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              tr('尚未添加弹幕服务器，小果的弹幕由各站源模块直接提供'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, height: 1.4, color: p.mut),
            ),
            const SizedBox(height: 12),
            HgButton(
              label: tr('管理服务器'),
              primary: true,
              onTap: () => unawaited(_showServerInfo()),
            ),
          ],
        ),
      ),
    ),
  ];

  double _nearestSpeed(double value) {
    const options = [0.6, 1.0, 1.35, 1.7];
    var best = options.first;
    for (final option in options) {
      if ((option - value).abs() < (best - value).abs()) best = option;
    }
    return best;
  }

  List<Widget> _styleTab(HgPalette p) {
    final prefs = session.preferences;
    final opacity = prefs.danmakuOpacity.clamp(.2, 1.0).toDouble();
    final fontPx = (16 * prefs.danmakuScale).clamp(14.0, 32.0).toDouble();
    final speed = _nearestSpeed(prefs.danmakuSpeed);
    return [
      _field(
        p,
        label: tr('透明度'),
        value: '${(opacity * 100).round()}%',
        child: HgSlider(
          value: opacity,
          min: .2,
          max: 1,
          divisions: 40,
          onChanged: (value) =>
              unawaited(_apply(() => session.setDanmakuOpacity(value))),
        ),
      ),
      _field(
        p,
        label: tr('字号'),
        value: '${fontPx.round()}px',
        child: HgSlider(
          value: fontPx,
          min: 14,
          max: 32,
          divisions: 18,
          onChanged: (value) =>
              unawaited(_apply(() => session.setDanmakuScale(value / 16))),
        ),
      ),
      _field(
        p,
        label: tr('显示区域'),
        child: HgSegmented<DanmakuCoverage>(
          value: prefs.danmakuCoverage,
          itemHeight: 36,
          options: const [
            (value: DanmakuCoverage.quarter, label: '25%'),
            (value: DanmakuCoverage.half, label: '50%'),
            (value: DanmakuCoverage.threeQuarters, label: '75%'),
            (value: DanmakuCoverage.full, label: '全屏'),
          ],
          onChanged: (value) =>
              unawaited(_apply(() => session.setDanmakuCoverage(value))),
        ),
      ),
      _field(
        p,
        label: tr('滚动速度'),
        child: HgSegmented<double>(
          value: speed,
          itemHeight: 36,
          options: const [
            (value: 0.6, label: '慢'),
            (value: 1.0, label: '中'),
            (value: 1.35, label: '快'),
            (value: 1.7, label: '极快'),
          ],
          onChanged: (value) =>
              unawaited(_apply(() => session.setDanmakuSpeed(value))),
        ),
      ),
      _field(
        p,
        label: tr('同屏上限'),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final value in const [25, 50, 80, 120, 0])
              HgPillButton(
                label: value == 0 ? tr('不限') : '$value',
                active: prefs.danmakuMaxOnScreen == value,
                onTap: () => unawaited(
                  _apply(() => session.setDanmakuMaxOnScreen(value)),
                ),
              ),
          ],
        ),
      ),
      HgSurfaceCard(
        radius: 12,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _dmSwitchRow(
              title: tr('合并重复弹幕'),
              value: prefs.danmakuMerge != DanmakuMerge.off,
              onTap: () => unawaited(
                _apply(
                  () => session.setDanmakuMerge(
                    prefs.danmakuMerge != DanmakuMerge.off
                        ? DanmakuMerge.off
                        : DanmakuMerge.ten,
                  ),
                ),
              ),
            ),
            _dmSwitchRow(
              title: tr('屏蔽顶部弹幕'),
              value: prefs.danmakuBlockTop,
              onTap: () => unawaited(
                _apply(
                  () => session.setDanmakuBlockTop(!prefs.danmakuBlockTop),
                ),
              ),
            ),
            _dmSwitchRow(
              title: tr('屏蔽底部弹幕'),
              value: prefs.danmakuBlockBottom,
              onTap: () => unawaited(
                _apply(
                  () =>
                      session.setDanmakuBlockBottom(!prefs.danmakuBlockBottom),
                ),
              ),
            ),
            _dmSwitchRow(
              title: tr('屏蔽滚动弹幕'),
              value: prefs.danmakuBlockScroll,
              onTap: () => unawaited(
                _apply(
                  () =>
                      session.setDanmakuBlockScroll(!prefs.danmakuBlockScroll),
                ),
              ),
            ),
            _dmSwitchRow(
              title: tr('屏蔽彩色弹幕'),
              value: prefs.danmakuBlockColor,
              onTap: () => unawaited(
                _apply(
                  () => session.setDanmakuBlockColor(!prefs.danmakuBlockColor),
                ),
              ),
              divider: false,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('屏蔽关键词或正则'), style: TextStyle(fontSize: 12, color: p.mut)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _keyword,
                  style: TextStyle(fontSize: 15, color: p.on),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: tr('输入关键词或 /正则/'),
                    hintStyle: TextStyle(fontSize: 13.5, color: p.dim),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 13,
                    ),
                    filled: true,
                    fillColor: p.s2,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: p.edge),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: p.accent, width: 1.4),
                    ),
                  ),
                  onSubmitted: (_) => _addKeyword(),
                ),
              ),
              const SizedBox(width: 8),
              HgButton(label: tr('添加'), onTap: _addKeyword),
            ],
          ),
          if (prefs.danmakuWords.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final word in prefs.danmakuWords)
                    Container(
                      padding: const EdgeInsets.fromLTRB(10, 5, 4, 5),
                      decoration: BoxDecoration(
                        color: p.s2,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: p.edge),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              word,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: p.on),
                            ),
                          ),
                          const SizedBox(width: 2),
                          Semantics(
                            button: true,
                            label: tr('移除'),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: () => _removeKeyword(word),
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 14,
                                  color: p.mut,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    ];
  }

  Widget _field(
    HgPalette p, {
    required String label,
    String? value,
    required Widget child,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: TextStyle(fontSize: 13, color: p.on)),
              if (value != null)
                Text(value, style: TextStyle(fontSize: 13, color: p.mut)),
            ],
          ),
        ),
        child,
      ],
    ),
  );
}

String _trimSeconds(double value) {
  final text = value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  return text.replaceFirst(RegExp(r'\.$'), '');
}

class DanmakuSettings extends StatelessWidget {
  const DanmakuSettings({
    super.key,
    this.session,
    this.preferences,
    this.save,
    this.onFailure,
    this.dense = false,
  }) : assert(
         session != null || (preferences != null && save != null),
         '需要 session，或者 preferences 与 save',
       );

  final PlaybackSession? session;
  final PlaybackPreferences? preferences;
  final ValueChanged<PlaybackPreferences>? save;
  final VoidCallback? onFailure;

  final bool dense;

  PlaybackPreferences get _preferences =>
      preferences ?? session?.preferences ?? const PlaybackPreferences();

  Future<void> _apply(Future<void> Function() change) async {
    try {
      await change();
    } catch (_) {
      onFailure?.call();
    }
  }

  void _save(PlaybackPreferences next) => save?.call(next);

  double get _scale => _preferences.danmakuScale;
  double get _opacity => _preferences.danmakuOpacity;

  Widget _scaleTile() => SliderTile(
    title: tr('字号'),
    value: _scale,
    min: danmakuScaleMin,
    max: danmakuScaleMax,
    divisions: 14,
    label: (value) => '${(value * 100).round()}%',
    onChanged: (value) => _apply(
      () => session?.setDanmakuScale(value) ?? _asyncSave(scale: value),
    ),
  );

  Widget _opacityTile() => SliderTile(
    title: tr('透明度'),
    value: _opacity,
    min: .1,
    max: 1,
    divisions: 18,
    label: (value) => '${(value * 100).round()}%',
    onChanged: (value) => _apply(
      () => session?.setDanmakuOpacity(value) ?? _asyncSave(opacity: value),
    ),
  );

  Widget _speedTile() => SliderTile(
    title: tr('滚动速度'),
    value: _preferences.danmakuSpeed,
    min: danmakuSpeedMin,
    max: danmakuSpeedMax,
    divisions: 15,
    label: (value) => '${value.toStringAsFixed(1)}x',
    onChanged: (value) => _apply(
      () => session?.setDanmakuSpeed(value) ?? _asyncSave(speed: value),
    ),
  );

  Future<void> _asyncSave({
    double? scale,
    int? color,
    double? opacity,
    double? stroke,
    double? shadow,
    bool? bold,
    DanmakuCoverage? coverage,
    double? speed,
    DanmakuMerge? merge,
    List<String>? words,
    bool? blockEnabled,
  }) async {
    _save(
      _preferences.copyWith(
        danmakuScale: scale,
        danmakuColor: color,
        danmakuOpacity: opacity,
        danmakuStroke: stroke,
        danmakuShadow: shadow,
        danmakuBold: bold,
        danmakuCoverage: coverage,
        danmakuSpeed: speed,
        danmakuMerge: merge,
        danmakuWords: words,
        danmakuBlockEnabled: blockEnabled,
      ),
    );
  }

  Future<void> _editWords(BuildContext context) async {
    final words = await showDialog<List<String>>(
      context: context,
      builder: (_) => _WordsDialog(initial: _preferences.danmakuWords),
    );
    if (words == null) return;
    await _apply(
      () => session?.setDanmakuWords(words) ?? _asyncSave(words: words),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preferences = _preferences;
    final colors = Theme.of(context).colorScheme;
    final label = TextStyle(fontSize: 14, color: colors.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(context, tr('弹幕屏蔽')),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('屏蔽弹幕')),
          subtitle: Text(tr('隐藏含屏蔽词的弹幕，关闭后保留屏蔽词')),
          value: preferences.danmakuBlockEnabled,
          onChanged: (value) => _apply(
            () =>
                session?.setDanmakuBlockEnabled(value) ??
                _asyncSave(blockEnabled: value),
          ),
        ),
        Text(
          preferences.danmakuWords.isEmpty
              ? tr('添加屏蔽词后，含有这些词的弹幕将不再显示。')
              : tr('已设置 {0} 个屏蔽词', [preferences.danmakuWords.length]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, height: 1.4, color: label.color),
        ),
        if (session != null && preferences.danmakuWords.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              tr('当前已加载的弹幕中，屏蔽了 {0} 条', [session!.danmaku.blockedCount]),
              style: TextStyle(fontSize: 13, color: label.color),
            ),
          ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FocusRing(
            radius: 20,
            child: OutlinedButton.icon(
              onPressed: () => _editWords(context),
              icon: const Icon(Icons.filter_alt_outlined, size: 18),
              label: Text(tr('管理屏蔽词')),
            ),
          ),
        ),
        _section(context, tr('外观')),
        _scaleTile(),
        _opacityTile(),
        _section(context, tr('滚动')),
        _speedTile(),
        _section(context, tr('合并重复')),
        Text(
          preferences.danmakuMerge == DanmakuMerge.off
              ? tr('每条弹幕单独滚动')
              : tr('相近时间的相同弹幕合为一条并计数'),
          style: TextStyle(fontSize: 13, height: 1.4, color: label.color),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final merge in DanmakuMerge.values)
                ChoiceChip(
                  label: Text(merge.label),
                  selected: preferences.danmakuMerge == merge,
                  showCheckmark: false,
                  shape: const StadiumBorder(),
                  onSelected: (_) => _apply(
                    () =>
                        session?.setDanmakuMerge(merge) ??
                        _asyncSave(merge: merge),
                  ),
                ),
            ],
          ),
        ),
        _section(context, tr('显示区域')),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final coverage in DanmakuCoverage.values)
                ChoiceChip(
                  label: Text(coverage.label),
                  selected: preferences.danmakuCoverage == coverage,
                  showCheckmark: false,
                  shape: const StadiumBorder(),
                  onSelected: (_) => _apply(
                    () =>
                        session?.setDanmakuCoverage(coverage) ??
                        _asyncSave(coverage: coverage),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _section(BuildContext context, String title) => Padding(
    padding: EdgeInsets.fromLTRB(0, dense ? 18 : 24, 0, 8),
    child: Text(
      title,
      style: Theme.of(
        context,
      ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
}

class _WordsDialog extends StatefulWidget {
  const _WordsDialog({required this.initial});
  final List<String> initial;

  @override
  State<_WordsDialog> createState() => _WordsDialogState();
}

class _WordsDialogState extends State<_WordsDialog> {
  late final _controller = TextEditingController();
  late List<String> _words = [...widget.initial];
  String? _error;
  final _wordsScrollController = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _wordsScrollController.dispose();
    super.dispose();
  }

  void _add() {
    final word = _controller.text.trim();
    if (word.isEmpty) return;
    if (word.length > danmakuWordLength) {
      setState(() => _error = tr('单个屏蔽词最多 {0} 个字', [danmakuWordLength]));
      return;
    }
    final key = normalizedSearchText(word);
    if (key.isEmpty) {
      setState(() => _error = tr('只有标点或空格的词无法匹配弹幕'));
      return;
    }
    if (_words.any((entry) => normalizedSearchText(entry) == key)) {
      setState(() => _error = tr('这个词已经在列表里了'));
      return;
    }
    setState(() {
      _words = [..._words, word];
      _error = null;
    });
    _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tr('弹幕屏蔽词')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: FormTextField(
                      controller: _controller,
                      maxLength: danmakuWordLength,
                      decoration: InputDecoration(
                        hintText: tr('输入要屏蔽的词'),
                        counterText: '',
                      ),
                      onSubmitted: (_) => _add(),
                    ),
                  ),
                  FilledButton(onPressed: _add, child: Text(tr('添加'))),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                tr('屏蔽词 {0} 条', [_words.length]),
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    error,
                    style: TextStyle(fontSize: 13, color: colors.error),
                  ),
                ),
              if (_words.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    tr('还没有屏蔽词'),
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                )
              else
                SizedBox(
                  height: (_words.length * 48).clamp(48, 288).toDouble(),
                  child: Container(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Scrollbar(
                      controller: _wordsScrollController,
                      thumbVisibility: true,
                      child: ListView.builder(
                        controller: _wordsScrollController,
                        primary: false,
                        itemCount: _words.length,
                        itemExtent: 48,
                        itemBuilder: (context, index) {
                          final word = _words[index];
                          return Padding(
                            padding: const EdgeInsets.only(left: 12, right: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Tooltip(
                                    message: word,
                                    child: Text(
                                      word,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: tr('删除屏蔽词'),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 20,
                                  ),
                                  onPressed: () => setState(
                                    () => _words = [
                                      for (final entry in _words)
                                        if (entry != word) entry,
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        FocusRing(
          radius: 20,
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
        ),
        FocusRing(
          radius: 20,
          child: FilledButton(
            onPressed: () => Navigator.pop(context, _words),
            child: Text(tr('保存')),
          ),
        ),
      ],
    );
  }
}
