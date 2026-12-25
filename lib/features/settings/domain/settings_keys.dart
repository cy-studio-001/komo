/// 所有持久化键及其默认值，按前缀分组。
abstract final class SettingsKeys {
  // theme
  static const String toneMode = 'theme.tone';
  static const String autoStartMinute = 'theme.auto.startMinute';
  static const String autoEndMinute = 'theme.auto.endMinute';
  static const String paperId = 'theme.paper';
  static const String followBrand = 'theme.followBrand';
  static const String windowBounds = 'theme.windowBounds';

  // app
  static const String startupPage = 'app.startupPage';
  static const String shelfLayout = 'app.shelf.layout';
  static const String shelfCoverSize = 'app.shelf.coverSize';
  static const String shelfSort = 'app.shelf.sort';
  static const String shelfSortDesc = 'app.shelf.sort.desc';
  static const String language = 'app.language';
  static const String logLevel = 'app.logLevel';
  static const String confirmDelete = 'app.confirmDelete';
  static const String showTocNumbers = 'app.toc.showNumbers';

  // library
  static const String lastLibraryId = 'library.last';
  static const String defaultLibraryId = 'library.default';
  static const String scanRecursive = 'library.scan.recursive';
  static const String scanExtensions = 'library.scan.extensions';

  // reader · typography
  static const String fontSize = 'reader.font.size';
  static const String fontWeight = 'reader.font.weight';
  static const String letterSpacing = 'reader.font.letterSpacing';
  static const String lineHeight = 'reader.font.lineHeight';
  static const String paragraphSpacing = 'reader.font.paragraphSpacing';
  static const String firstLineIndent = 'reader.font.indent';
  static const String align = 'reader.font.align';
  static const String fontFamily = 'reader.font.family';
  static const String marginTop = 'reader.margin.top';
  static const String marginBottom = 'reader.margin.bottom';
  static const String marginLeft = 'reader.margin.left';
  static const String marginRight = 'reader.margin.right';

  // reader · paging & interaction
  static const String readerMode = 'reader.mode';
  static const String pageAnimation = 'reader.page.animation';
  static const String clickMap = 'reader.clickMap';
  static const String volumeKeys = 'reader.volumeKeys';
  static const String autoScrollSpeed = 'reader.autoScroll.speed';
  static const String sleepTimerMinutes = 'reader.sleepTimer';
  static const String keepScreenOn = 'reader.keepScreenOn';
  static const String immersive = 'reader.immersive';
  static const String menuAutoHideSeconds = 'reader.menu.autoHide';

  // reader · display
  static const String brightness = 'reader.brightness';
  static const String eyeCare = 'reader.eyeCare';
  static const String eyeCareWarmth = 'reader.eyeCare.warmth';
  static const String inlineImages = 'reader.images.inline';

  // reader · chapters
  static const String autoLoadNext = 'reader.chapter.autoLoadNext';
  static const String preloadChapters = 'reader.chapter.preload';
  static const String showChapterTitle = 'reader.chapter.showTitle';
  static const String showVolumeTitle = 'reader.chapter.showVolume';
  static const String skipEmptyChapters = 'reader.chapter.skipEmpty';

  // reader · misc
  static const String resignConfirm = 'reader.exitConfirm';
  static const String progressDisplay = 'reader.progress.display';
  static const String jumpDirectly = 'reader.continue.direct';

  // resource
  static const String cacheStrategy = 'resource.cache.strategy';
  static const String cacheLimitMb = 'resource.cache.limitMb';
  static const String networkTimeout = 'resource.network.timeout';
  static const String retryCount = 'resource.network.retry';
  static const String concurrency = 'resource.network.concurrency';
  static const String requestInterval = 'resource.network.interval';
  static const String imageEnabled = 'resource.image.enabled';
  static const String imageTimeout = 'resource.image.timeout';
  static const String searchTimeout = 'resource.search.timeout';
  static const String preloadEnabled = 'resource.preload.enabled';
}

/// 每个键的默认值；缺失视为缺陷。
const Map<String, Object> kSettingsDefaults = <String, Object>{
  SettingsKeys.toneMode: 'system',
  SettingsKeys.autoStartMinute: 7 * 60,
  SettingsKeys.autoEndMinute: 19 * 60,
  SettingsKeys.paperId: 'rice',
  SettingsKeys.followBrand: true,
  SettingsKeys.windowBounds: '',
  SettingsKeys.startupPage: 'shelf',
  SettingsKeys.shelfLayout: 'grid',
  SettingsKeys.shelfCoverSize: 112.0,
  SettingsKeys.shelfSort: 'recent',
  SettingsKeys.shelfSortDesc: false,
  SettingsKeys.language: 'zh',
  SettingsKeys.logLevel: 'info',
  SettingsKeys.confirmDelete: true,
  SettingsKeys.showTocNumbers: true,
  SettingsKeys.lastLibraryId: '',
  SettingsKeys.defaultLibraryId: '',
  SettingsKeys.scanRecursive: true,
  SettingsKeys.scanExtensions: '.txt,.epub',
  SettingsKeys.fontSize: 18.0,
  SettingsKeys.fontWeight: 400,
  SettingsKeys.letterSpacing: 0.4,
  SettingsKeys.lineHeight: 1.75,
  SettingsKeys.paragraphSpacing: 10.0,
  SettingsKeys.firstLineIndent: 2.0,
  SettingsKeys.align: 'left',
  SettingsKeys.fontFamily: 'system',
  SettingsKeys.marginTop: 32.0,
  SettingsKeys.marginBottom: 28.0,
  SettingsKeys.marginLeft: 24.0,
  SettingsKeys.marginRight: 24.0,
  SettingsKeys.readerMode: 'scroll',
  SettingsKeys.pageAnimation: 'slide',
  SettingsKeys.clickMap: 'normal',
  SettingsKeys.volumeKeys: false,
  SettingsKeys.autoScrollSpeed: 30.0,
  SettingsKeys.sleepTimerMinutes: 0,
  SettingsKeys.keepScreenOn: true,
  SettingsKeys.immersive: false,
  SettingsKeys.menuAutoHideSeconds: 3,
  SettingsKeys.brightness: 1.0,
  SettingsKeys.eyeCare: false,
  SettingsKeys.eyeCareWarmth: 0.35,
  SettingsKeys.inlineImages: false,
  SettingsKeys.autoLoadNext: true,
  SettingsKeys.preloadChapters: 2,
  SettingsKeys.showChapterTitle: true,
  SettingsKeys.showVolumeTitle: true,
  SettingsKeys.skipEmptyChapters: true,
  SettingsKeys.resignConfirm: false,
  SettingsKeys.progressDisplay: 'percent',
  SettingsKeys.jumpDirectly: false,
  SettingsKeys.cacheStrategy: 'around',
  SettingsKeys.cacheLimitMb: 128,
  SettingsKeys.networkTimeout: 15,
  SettingsKeys.retryCount: 1,
  SettingsKeys.concurrency: 1,
  SettingsKeys.requestInterval: 300,
  SettingsKeys.imageEnabled: true,
  SettingsKeys.imageTimeout: 15,
  SettingsKeys.searchTimeout: 15,
  SettingsKeys.preloadEnabled: true,
};

/// 「恢复默认」使用的分区前缀。
abstract final class SettingsSections {
  static const String reader = 'reader.';
  static const String resource = 'resource.';
  static const String app = 'app.';
  static const String theme = 'theme.';
  static const String library = 'library.';
}

/// 阅读字体选项（仅系统字体）。
abstract final class ReaderFonts {
  static const String system = 'system';
  static const String serif = 'serif';

  static const Map<String, String> labels = <String, String>{
    system: '系统黑体',
    serif: '系统宋体',
  };

  static List<String>? fallbackFor(String id) => id == serif
      ? const <String>[
          'Source Han Serif SC',
          'Noto Serif CJK SC',
          'Songti SC',
          'SimSun',
          'STSong',
        ]
      : null;
}

/// 正文对齐方式。
abstract final class ReaderAlign {
  static const String left = 'left';
  static const String justify = 'justify';
}

/// 阅读模式。
abstract final class ReaderModes {
  static const String scroll = 'scroll';
  static const String page = 'page';
}

/// 翻页动画。
abstract final class PageAnimations {
  static const String none = 'none';
  static const String slide = 'slide';
  static const String cover = 'cover';
  static const String simulation = 'simulation';

  static const Map<String, String> labels = <String, String>{
    none: '无',
    slide: '平移',
    cover: '覆盖',
    simulation: '仿真',
  };
}
