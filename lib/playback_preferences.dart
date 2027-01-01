import 'dart:math' as math;
import 'dart:ui' show Size;

import 'app_language.dart';
import 'catalog_sort.dart';
import 'desktop_player_bindings.dart';

// HGhubX 3.10.4 的固定倍速档位：0.5×～5×。旧的自定义/1.1× 值由
// playbackSpeedOptions 自动补进选项，不会丢。
const playbackSpeeds = [.5, .75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0];
const minPlaybackSpeed = 0.5;
const maxPlaybackSpeed = 5.0;
const playbackStepsPerUnit = 20;

double snapPlaybackSpeed(double speed) =>
    (speed * playbackStepsPerUnit).round() / playbackStepsPerUnit;

List<double> playbackSpeedOptions(double current) =>
    playbackSpeeds.contains(current)
    ? playbackSpeeds
    : ([...playbackSpeeds, current]..sort());

const boostSpeeds = [1.5, 2.0, 2.5, 3.0, 4.0];
const danmakuColors = [
  0xFFFFFFFF,
  0xFFFFE066,
  0xFF66E0FF,
  0xFFFF8FB8,
  0xFF8CF08C,
];

enum AndroidPlayerEngine { exoplayer, mpv }

/// HGhubX 的「播放引擎」三档。自动/系统优先仍走现有的 ExoPlayer 主引擎，
/// 兼容模式走 mpv；实际播放内核/回退链路没有改。
enum PlaybackEngineMode {
  auto('自动'),
  system('系统优先'),
  compat('兼容模式');

  const PlaybackEngineMode(this._label);
  final String _label;
  String get label => tr(_label);
}

enum PlaybackLoopMode {
  sequence('顺序连播'),
  single('单集循环'),
  ab('A-B 区间循环');

  const PlaybackLoopMode(this._label);
  final String _label;
  String get label => tr(_label);
}

/// 与 WYKDJ `PlaybackVideoTuning` 对齐：轻量锐化和两档真实 Anime4K。
enum VideoEnhancement {
  off('关闭'),
  sharpen('轻量锐化'),
  fast('Anime4K 快速'),
  standard('Anime4K 标准');

  const VideoEnhancement(this._label);
  final String _label;
  String get label => tr(_label);
}

/// 播放缓冲档位：标准档比旧版（Exo min15s/max35s/32MB、mpv 32MB）
/// 略加大，1080p 高码率时不再被字节上限提前截断缓冲；大缓冲档
/// 适合线路速度忽快忽慢（随机 CDN 节点）时用更长缓冲摊平抖动，
/// 代价是内存占用更高、切集后旧缓冲保留更多。
enum PlaybackBufferMode {
  standard('标准'),
  large('大缓冲');

  const PlaybackBufferMode(this._label);

  final String _label;
  String get label => tr(_label);

  // ExoPlayer DefaultLoadControl 参数（毫秒/字节）。
  int get exoMinBufferMs => this == large ? 30000 : 20000;
  int get exoMaxBufferMs => this == large ? 90000 : 50000;
  // 秒加载：有 200ms 数据就出画，不等缓冲攒够。
  int get exoBufferForPlaybackMs => 200;
  int get exoRebufferMs => this == large ? 1200 : 800;
  int get exoTargetBufferBytes => (this == large ? 96 : 48) * 1024 * 1024;
  int get exoBackBufferMs => this == large ? 15000 : 10000;

  // mpv（media_kit）缓冲参数。
  int get mpvDemuxerMaxBytes => (this == large ? 96 : 48) * 1024 * 1024;
  int get mpvDemuxerMaxBackBytes => (this == large ? 32 : 16) * 1024 * 1024;
  int get mpvCacheSecs => this == large ? 90 : 50;
}

enum TelevisionDecoder { optimized, hardware, software, hardwareDirect }

enum DanmakuCoverage {
  quarter(.25, '顶部四分之一'),
  half(.5, '顶部一半'),
  threeQuarters(.75, '顶部四分之三'),
  full(1, '全部');

  const DanmakuCoverage(this.fraction, this._label);

  final double fraction;
  final String _label;
  String get label => tr(_label);
}

enum DanmakuMerge {
  off(0, '关闭'),
  ten(10, '10 秒'),
  twenty(20, '20 秒'),
  thirty(30, '30 秒');

  const DanmakuMerge(this.seconds, this._label);

  final int seconds;
  final String _label;
  String get label => tr(_label);
}

enum VideoFit {
  auto('自动'),
  stretch('拉伸'),
  crop('裁切'),
  fitWidth('等宽'),
  fitHeight('等高'),
  original('原始'),
  ratio4x3('4:3'),
  ratio16x9('16:9');

  const VideoFit(this._label);

  final String _label;
  String get label => tr(_label);

  Size size(Size box, Size video, double pixelRatio) {
    final aspect = video.width / video.height;
    double long(double ratio) => aspect < 1 ? 1 / ratio : ratio;
    Size fit(double aspect, double Function(double, double) pick) {
      final height = pick(box.height, box.width / aspect);
      return Size(height * aspect, height);
    }

    return switch (this) {
      auto => fit(aspect, math.min),
      stretch => box,
      crop => fit(aspect, math.max),
      fitWidth => Size(box.width, box.width / aspect),
      fitHeight => Size(box.height * aspect, box.height),
      original => video / pixelRatio,
      ratio4x3 => fit(long(4 / 3), math.min),
      ratio16x9 => fit(long(16 / 9), math.min),
    };
  }
}

const danmakuScaleMin = .6;
const danmakuScaleMax = 2.0;

const danmakuStrokeMin = 0.0;
const danmakuStrokeMax = 6.0;

const danmakuShadowMin = 0.0;
const danmakuShadowMax = 12.0;

const danmakuSpeedMin = .5;
const danmakuSpeedMax = 2.0;

const danmakuWordLength = 40;

class PlaybackPreferences {
  const PlaybackPreferences({
    this.speed = 1,
    this.boostSpeed = 2,
    this.quality = 0,
    this.autoAdvance = true,
    this.danmaku = true,
    this.danmakuScale = 1,
    this.danmakuColor = 0xFFFFFFFF,
    this.danmakuOpacity = 1,
    this.danmakuBold = true,
    this.danmakuStroke = 0,
    this.danmakuShadow = 3,
    this.danmakuCoverage = DanmakuCoverage.half,
    this.danmakuSpeed = 1,
    this.danmakuMerge = DanmakuMerge.ten,
    this.danmakuWords = const [],
    this.danmakuBlockEnabled = true,
    this.danmakuAutoLoad = true,
    this.danmakuMaxOnScreen = 50,
    this.danmakuBlockTop = false,
    this.danmakuBlockBottom = false,
    this.danmakuBlockScroll = false,
    this.danmakuBlockColor = false,
    this.danmakuOffsetMs = 0,
    this.preferHighDefinition = true,
    this.playbackEngineMode = PlaybackEngineMode.auto,
    this.preload = true,
    this.bufferMode = PlaybackBufferMode.standard,
    this.resolveRetry = true,
    this.androidEngine = AndroidPlayerEngine.exoplayer,
    this.televisionDecoder = TelevisionDecoder.optimized,
    this.preopen,
    this.doubleTapSeek = true,
    this.swipeLevels = true,
    this.swipeEpisodes = false,
    this.progressLine = true,
    this.showClock = true,
    this.showNetworkSpeed = true,
    this.autoHideControls = true,
    this.hideSystemBars = true,
    this.portraitStyleForWide = false,
    this.directPlay = false,
    this.autoPictureInPicture = false,
    this.backgroundPlayback = false,
    this.keepPlayingOnExit = false,
    this.backgroundPlaybackSources = const [],
    this.keepPlayingOnExitSources = const [],
    this.videoFit = VideoFit.auto,
    this.loopMode = PlaybackLoopMode.sequence,
    this.videoEnhance = VideoEnhancement.off,
    this.volumeGain200 = false,
    this.rotationQuarter = 0,
    this.horizontalMirror = false,
    this.autoSkip = true,
    this.desktopBindings = const DesktopPlayerBindings(),
  });

  final double speed;
  final int quality;
  final bool autoAdvance;
  final bool danmaku;
  final double danmakuScale;
  final int danmakuColor;
  final double danmakuOpacity;
  final bool danmakuBold;
  final double danmakuStroke;
  final double danmakuShadow;
  final DanmakuCoverage danmakuCoverage;
  final double danmakuSpeed;
  final DanmakuMerge danmakuMerge;
  final double boostSpeed;

  String get boostLabel =>
      tr('{0} 倍速', [boostSpeed % 1 == 0 ? boostSpeed.toInt() : boostSpeed]);
  final List<String> danmakuWords;
  final bool danmakuBlockEnabled;

  /// 「本源自动加载弹幕」。关闭后不自动加载该源的弹幕（可再打开）。
  final bool danmakuAutoLoad;

  /// 同屏上限：25 / 50 / 80 / 120，0 = 不限。
  final int danmakuMaxOnScreen;
  final bool danmakuBlockTop;
  final bool danmakuBlockBottom;
  final bool danmakuBlockScroll;
  final bool danmakuBlockColor;

  /// 弹幕时间偏移（毫秒），正数表示弹幕提前显示。
  final int danmakuOffsetMs;

  /// HGhubX 的「优先高清」开关。小果暂不改播放内核的清晰度策略。
  final bool preferHighDefinition;
  final PlaybackEngineMode playbackEngineMode;
  final bool preload;
  final PlaybackBufferMode bufferMode;
  final bool resolveRetry;
  final AndroidPlayerEngine androidEngine;
  final TelevisionDecoder televisionDecoder;
  final bool? preopen;
  final bool doubleTapSeek;
  final bool swipeLevels;
  final bool swipeEpisodes;
  final bool progressLine;
  final bool showClock;
  final bool showNetworkSpeed;
  final bool autoHideControls;
  final bool hideSystemBars;
  final bool portraitStyleForWide;
  final bool directPlay;
  final bool autoPictureInPicture;
  final bool backgroundPlayback;
  final bool keepPlayingOnExit;
  // 自定义勾选名单：为空表示全部模块都生效；非空时仅名单内模块生效。
  final List<String> backgroundPlaybackSources;
  final List<String> keepPlayingOnExitSources;

  bool backgroundPlaybackFor(String source) =>
      backgroundPlayback &&
      (backgroundPlaybackSources.isEmpty ||
          backgroundPlaybackSources.contains(source));

  bool keepPlayingOnExitFor(String source) =>
      keepPlayingOnExit &&
      (keepPlayingOnExitSources.isEmpty ||
          keepPlayingOnExitSources.contains(source));
  final VideoFit videoFit;
  final PlaybackLoopMode loopMode;
  final VideoEnhancement videoEnhance;
  final bool volumeGain200;
  final int rotationQuarter;
  final bool horizontalMirror;
  final bool autoSkip;
  final DesktopPlayerBindings desktopBindings;

  bool preopens({required bool television}) => preopen ?? !television;

  PlaybackPreferences copyWith({
    double? speed,
    int? quality,
    bool? autoAdvance,
    bool? danmaku,
    double? danmakuScale,
    int? danmakuColor,
    double? danmakuOpacity,
    bool? danmakuBold,
    double? danmakuStroke,
    double? danmakuShadow,
    DanmakuCoverage? danmakuCoverage,
    double? danmakuSpeed,
    DanmakuMerge? danmakuMerge,
    double? boostSpeed,
    List<String>? danmakuWords,
    bool? danmakuBlockEnabled,
    bool? danmakuAutoLoad,
    int? danmakuMaxOnScreen,
    bool? danmakuBlockTop,
    bool? danmakuBlockBottom,
    bool? danmakuBlockScroll,
    bool? danmakuBlockColor,
    int? danmakuOffsetMs,
    bool? preferHighDefinition,
    PlaybackEngineMode? playbackEngineMode,
    bool? preload,
    PlaybackBufferMode? bufferMode,
    bool? resolveRetry,
    AndroidPlayerEngine? androidEngine,
    TelevisionDecoder? televisionDecoder,
    bool? preopen,
    bool? doubleTapSeek,
    bool? swipeLevels,
    bool? swipeEpisodes,
    bool? progressLine,
    bool? showClock,
    bool? showNetworkSpeed,
    bool? autoHideControls,
    bool? hideSystemBars,
    bool? portraitStyleForWide,
    bool? directPlay,
    bool? autoPictureInPicture,
    bool? backgroundPlayback,
    bool? keepPlayingOnExit,
    List<String>? backgroundPlaybackSources,
    List<String>? keepPlayingOnExitSources,
    VideoFit? videoFit,
    PlaybackLoopMode? loopMode,
    VideoEnhancement? videoEnhance,
    bool? volumeGain200,
    int? rotationQuarter,
    bool? horizontalMirror,
    bool? autoSkip,
    DesktopPlayerBindings? desktopBindings,
  }) => PlaybackPreferences(
    speed: speed ?? this.speed,
    quality: quality ?? this.quality,
    autoAdvance: autoAdvance ?? this.autoAdvance,
    danmaku: danmaku ?? this.danmaku,
    danmakuScale: danmakuScale ?? this.danmakuScale,
    danmakuColor: danmakuColor ?? this.danmakuColor,
    danmakuOpacity: danmakuOpacity ?? this.danmakuOpacity,
    danmakuBold: danmakuBold ?? this.danmakuBold,
    danmakuStroke: danmakuStroke ?? this.danmakuStroke,
    danmakuShadow: danmakuShadow ?? this.danmakuShadow,
    danmakuCoverage: danmakuCoverage ?? this.danmakuCoverage,
    danmakuSpeed: danmakuSpeed ?? this.danmakuSpeed,
    danmakuMerge: danmakuMerge ?? this.danmakuMerge,
    boostSpeed: boostSpeed ?? this.boostSpeed,
    danmakuWords: danmakuWords ?? this.danmakuWords,
    danmakuBlockEnabled: danmakuBlockEnabled ?? this.danmakuBlockEnabled,
    danmakuAutoLoad: danmakuAutoLoad ?? this.danmakuAutoLoad,
    danmakuMaxOnScreen: danmakuMaxOnScreen ?? this.danmakuMaxOnScreen,
    danmakuBlockTop: danmakuBlockTop ?? this.danmakuBlockTop,
    danmakuBlockBottom: danmakuBlockBottom ?? this.danmakuBlockBottom,
    danmakuBlockScroll: danmakuBlockScroll ?? this.danmakuBlockScroll,
    danmakuBlockColor: danmakuBlockColor ?? this.danmakuBlockColor,
    danmakuOffsetMs: danmakuOffsetMs ?? this.danmakuOffsetMs,
    preferHighDefinition: preferHighDefinition ?? this.preferHighDefinition,
    playbackEngineMode: playbackEngineMode ?? this.playbackEngineMode,
    preload: preload ?? this.preload,
    bufferMode: bufferMode ?? this.bufferMode,
    resolveRetry: resolveRetry ?? this.resolveRetry,
    androidEngine: androidEngine ?? this.androidEngine,
    televisionDecoder: televisionDecoder ?? this.televisionDecoder,
    preopen: preopen ?? this.preopen,
    doubleTapSeek: doubleTapSeek ?? this.doubleTapSeek,
    swipeLevels: swipeLevels ?? this.swipeLevels,
    swipeEpisodes: swipeEpisodes ?? this.swipeEpisodes,
    progressLine: progressLine ?? this.progressLine,
    showClock: showClock ?? this.showClock,
    showNetworkSpeed: showNetworkSpeed ?? this.showNetworkSpeed,
    autoHideControls: autoHideControls ?? this.autoHideControls,
    hideSystemBars: hideSystemBars ?? this.hideSystemBars,
    portraitStyleForWide: portraitStyleForWide ?? this.portraitStyleForWide,
    directPlay: directPlay ?? this.directPlay,
    autoPictureInPicture: autoPictureInPicture ?? this.autoPictureInPicture,
    backgroundPlayback: backgroundPlayback ?? this.backgroundPlayback,
    keepPlayingOnExit: keepPlayingOnExit ?? this.keepPlayingOnExit,
    backgroundPlaybackSources:
        backgroundPlaybackSources ?? this.backgroundPlaybackSources,
    keepPlayingOnExitSources:
        keepPlayingOnExitSources ?? this.keepPlayingOnExitSources,
    videoFit: videoFit ?? this.videoFit,
    loopMode: loopMode ?? this.loopMode,
    videoEnhance: videoEnhance ?? this.videoEnhance,
    volumeGain200: volumeGain200 ?? this.volumeGain200,
    rotationQuarter: rotationQuarter ?? this.rotationQuarter,
    horizontalMirror: horizontalMirror ?? this.horizontalMirror,
    autoSkip: autoSkip ?? this.autoSkip,
    desktopBindings: desktopBindings ?? this.desktopBindings,
  );

  Map<String, dynamic> toJson() => {
    'speed': speed,
    'quality': quality,
    'autoAdvance': autoAdvance,
    'danmaku': danmaku,
    'danmakuScale': danmakuScale,
    'danmakuColor': danmakuColor,
    'danmakuOpacity': danmakuOpacity,
    'danmakuBold': danmakuBold,
    'danmakuStroke': danmakuStroke,
    'danmakuShadow': danmakuShadow,
    'danmakuCoverage': danmakuCoverage.name,
    'danmakuSpeed': danmakuSpeed,
    'danmakuMerge': danmakuMerge.name,
    'boostSpeed': boostSpeed,
    'danmakuWords': danmakuWords,
    'danmakuBlockEnabled': danmakuBlockEnabled,
    if (!danmakuAutoLoad) 'danmakuAutoLoad': danmakuAutoLoad,
    if (danmakuMaxOnScreen != 50) 'danmakuMaxOnScreen': danmakuMaxOnScreen,
    if (danmakuBlockTop) 'danmakuBlockTop': danmakuBlockTop,
    if (danmakuBlockBottom) 'danmakuBlockBottom': danmakuBlockBottom,
    if (danmakuBlockScroll) 'danmakuBlockScroll': danmakuBlockScroll,
    if (danmakuBlockColor) 'danmakuBlockColor': danmakuBlockColor,
    if (danmakuOffsetMs != 0) 'danmakuOffsetMs': danmakuOffsetMs,
    if (!preferHighDefinition) 'preferHighDefinition': preferHighDefinition,
    if (playbackEngineMode != PlaybackEngineMode.auto)
      'playbackEngineMode': playbackEngineMode.name,
    'preload': preload,
    if (bufferMode != PlaybackBufferMode.standard)
      'bufferMode': bufferMode.name,
    if (!resolveRetry) 'resolveRetry': resolveRetry,
    if (androidEngine != AndroidPlayerEngine.exoplayer)
      'androidEngine': androidEngine.name,
    'televisionDecoder': televisionDecoder.name,
    if (preopen != null) 'preopen': preopen,
    'doubleTapSeek': doubleTapSeek,
    'swipeLevels': swipeLevels,
    'swipeEpisodes': swipeEpisodes,
    'progressLine': progressLine,
    'showClock': showClock,
    'showNetworkSpeed': showNetworkSpeed,
    'autoHideControls': autoHideControls,
    'hideSystemBars': hideSystemBars,
    'portraitStyleForWide': portraitStyleForWide,
    'directPlay': directPlay,
    'autoPictureInPicture': autoPictureInPicture,
    'backgroundPlayback': backgroundPlayback,
    if (keepPlayingOnExit) 'keepPlayingOnExit': keepPlayingOnExit,
    if (backgroundPlaybackSources.isNotEmpty)
      'backgroundPlaybackSources': backgroundPlaybackSources,
    if (keepPlayingOnExitSources.isNotEmpty)
      'keepPlayingOnExitSources': keepPlayingOnExitSources,
    'videoFit': videoFit.name,
    'loopMode': loopMode.name,
    'videoEnhance': videoEnhance.name,
    'volumeGain200': volumeGain200,
    'rotationQuarter': rotationQuarter,
    'horizontalMirror': horizontalMirror,
    'autoSkip': autoSkip,
    if (!desktopBindings.isDefault) 'desktopBindings': desktopBindings.toJson(),
  };

  factory PlaybackPreferences.fromJson(Map<String, dynamic> value) {
    final speed = (value['speed'] as num? ?? 1).toDouble();
    final quality = value['quality'] as int? ?? 0;
    final boostSpeed = (value['boostSpeed'] as num? ?? 2).toDouble();
    final autoAdvance = value['autoAdvance'] as bool? ?? true;
    final danmaku = value['danmaku'] as bool? ?? true;
    final preload = value['preload'] as bool? ?? true;
    final danmakuScale = (value['danmakuScale'] as num? ?? 1).toDouble();
    final danmakuColor = value['danmakuColor'] as int? ?? 0xFFFFFFFF;
    if (!speed.isFinite ||
        speed < minPlaybackSpeed ||
        speed > maxPlaybackSpeed ||
        speed != snapPlaybackSpeed(speed) ||
        quality < 0 ||
        quality > 4320) {
      throw FormatException(tr('播放偏好无效'));
    }
    return PlaybackPreferences(
      speed: speed,
      boostSpeed: boostSpeeds.contains(boostSpeed) ? boostSpeed : 2,
      quality: quality,
      autoAdvance: autoAdvance,
      danmaku: danmaku,
      danmakuScale: danmakuScale.clamp(danmakuScaleMin, danmakuScaleMax),
      danmakuColor: danmakuColors.contains(danmakuColor)
          ? danmakuColor
          : 0xFFFFFFFF,
      danmakuOpacity: (value['danmakuOpacity'] as num? ?? 1).toDouble().clamp(
        0.1,
        1.0,
      ),
      danmakuBold: value['danmakuBold'] as bool? ?? true,
      danmakuStroke: (value['danmakuStroke'] as num? ?? 0).toDouble().clamp(
        danmakuStrokeMin,
        danmakuStrokeMax,
      ),
      danmakuShadow: (value['danmakuShadow'] as num? ?? 3).toDouble().clamp(
        danmakuShadowMin,
        danmakuShadowMax,
      ),
      danmakuCoverage:
          DanmakuCoverage.values.asNameMap()[value['danmakuCoverage']] ??
          DanmakuCoverage.half,
      danmakuSpeed: (value['danmakuSpeed'] as num? ?? 1).toDouble().clamp(
        danmakuSpeedMin,
        danmakuSpeedMax,
      ),
      danmakuMerge:
          DanmakuMerge.values.asNameMap()[value['danmakuMerge']] ??
          DanmakuMerge.ten,
      danmakuWords: normalizeDanmakuWords(value['danmakuWords']),
      danmakuBlockEnabled: value['danmakuBlockEnabled'] as bool? ?? true,
      danmakuAutoLoad: value['danmakuAutoLoad'] as bool? ?? true,
      danmakuMaxOnScreen:
          const {25, 50, 80, 120, 0}.contains(value['danmakuMaxOnScreen'])
          ? value['danmakuMaxOnScreen'] as int
          : 50,
      danmakuBlockTop: value['danmakuBlockTop'] as bool? ?? false,
      danmakuBlockBottom: value['danmakuBlockBottom'] as bool? ?? false,
      danmakuBlockScroll: value['danmakuBlockScroll'] as bool? ?? false,
      danmakuBlockColor: value['danmakuBlockColor'] as bool? ?? false,
      danmakuOffsetMs: ((value['danmakuOffsetMs'] as num? ?? 0).toInt()).clamp(
        -600000,
        600000,
      ),
      preferHighDefinition: value['preferHighDefinition'] as bool? ?? true,
      playbackEngineMode:
          PlaybackEngineMode.values.asNameMap()[value['playbackEngineMode']] ??
          PlaybackEngineMode.auto,
      preload: preload,
      bufferMode:
          PlaybackBufferMode.values.asNameMap()[value['bufferMode']] ??
          PlaybackBufferMode.standard,
      resolveRetry: value['resolveRetry'] as bool? ?? true,
      androidEngine:
          AndroidPlayerEngine.values.asNameMap()[value['androidEngine']] ??
          AndroidPlayerEngine.exoplayer,
      televisionDecoder:
          TelevisionDecoder.values.asNameMap()[value['televisionDecoder']] ??
          TelevisionDecoder.optimized,
      preopen: value['preopen'] as bool?,
      doubleTapSeek: value['doubleTapSeek'] as bool? ?? true,
      swipeLevels: value['swipeLevels'] as bool? ?? true,
      swipeEpisodes: value['swipeEpisodes'] as bool? ?? false,
      progressLine: value['progressLine'] as bool? ?? true,
      showClock: value['showClock'] as bool? ?? true,
      showNetworkSpeed: value['showNetworkSpeed'] as bool? ?? true,
      autoHideControls: value['autoHideControls'] as bool? ?? true,
      hideSystemBars: value['hideSystemBars'] as bool? ?? true,
      portraitStyleForWide: value['portraitStyleForWide'] as bool? ?? false,
      directPlay: value['directPlay'] as bool? ?? false,
      autoPictureInPicture: value['autoPictureInPicture'] as bool? ?? false,
      backgroundPlayback: value['backgroundPlayback'] as bool? ?? false,
      keepPlayingOnExit: value['keepPlayingOnExit'] as bool? ?? false,
      backgroundPlaybackSources: _stringList(
        value['backgroundPlaybackSources'],
      ),
      keepPlayingOnExitSources: _stringList(value['keepPlayingOnExitSources']),
      videoFit: VideoFit.values.asNameMap()[value['videoFit']] ?? VideoFit.auto,
      loopMode:
          PlaybackLoopMode.values.asNameMap()[value['loopMode']] ??
          PlaybackLoopMode.sequence,
      videoEnhance: switch (value['videoEnhance']) {
        // +394 旧版自定义档位“增强”迁移到真正的 Anime4K 标准。
        'strong' => VideoEnhancement.standard,
        final name =>
          VideoEnhancement.values.asNameMap()[name] ?? VideoEnhancement.off,
      },
      volumeGain200: value['volumeGain200'] as bool? ?? false,
      rotationQuarter: ((value['rotationQuarter'] as int? ?? 0) % 4 + 4) % 4,
      horizontalMirror: value['horizontalMirror'] as bool? ?? false,
      autoSkip: value['autoSkip'] as bool? ?? true,
      desktopBindings: DesktopPlayerBindings.fromJson(value['desktopBindings']),
    );
  }
}

List<String> normalizeDanmakuWords(Object? value) {
  if (value is! List) return const [];
  final words = <String>[];
  final keys = <String>{};
  for (final entry in value) {
    if (entry is! String) continue;
    final word = entry.trim();
    if (word.length > danmakuWordLength) continue;
    final key = normalizedSearchText(word);
    if (key.isEmpty || !keys.add(key)) continue;
    words.add(word);
  }
  return List.unmodifiable(words);
}

List<String> _stringList(Object? value) => value is List
    ? List.unmodifiable(value.whereType<String>().where((e) => e.isNotEmpty))
    : const [];
