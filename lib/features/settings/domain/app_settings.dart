import '../../../../core/theme/app_theme.dart';
import 'settings_keys.dart';

/// 设置表的不可变、类型化视图；修改只通过 SettingsNotifier。
class AppSettings {
  const AppSettings(this.raw);

  factory AppSettings.defaults() => const AppSettings(kSettingsDefaults);

  factory AppSettings.fromMap(Map<String, Object> values) {
    final Map<String, Object> merged =
        Map<String, Object>.from(kSettingsDefaults)..addAll(values);
    return AppSettings(Map<String, Object>.unmodifiable(merged));
  }

  final Map<String, Object> raw;

  Object? operator [](String key) => raw[key];

  String str(String key) => '${raw[key] ?? kSettingsDefaults[key] ?? ''}';
  double dbl(String key) => (raw[key] as num?)?.toDouble() ?? 0;
  int integer(String key) => (raw[key] as num?)?.toInt() ?? 0;
  bool flag(String key) => raw[key] == true;

  Map<String, Object> patch(Map<String, Object?> changes) {
    final Map<String, Object> next = Map<String, Object>.from(raw);
    changes.forEach((String key, Object? value) {
      if (value == null) {
        next.remove(key);
      } else {
        next[key] = value;
      }
    });
    return next;
  }

  // ---- theme -------------------------------------------------------------
  ToneMode get tone => ToneMode.fromId(str(SettingsKeys.toneMode));
  int get autoStartMinute => integer(SettingsKeys.autoStartMinute);
  int get autoEndMinute => integer(SettingsKeys.autoEndMinute);
  PaperTone get paper => PaperTones.byId(str(SettingsKeys.paperId));
  bool get followBrand => flag(SettingsKeys.followBrand);

  // ---- app ---------------------------------------------------------------
  String get startupPage => str(SettingsKeys.startupPage);
  String get shelfLayout => str(SettingsKeys.shelfLayout);
  double get shelfCoverSize => dbl(SettingsKeys.shelfCoverSize);
  BookSortKey get shelfSort => BookSortKey.fromId(str(SettingsKeys.shelfSort));
  bool get shelfSortDesc => flag(SettingsKeys.shelfSortDesc);
  String get logLevel => str(SettingsKeys.logLevel);

  // ---- library -----------------------------------------------------------
  String get lastLibraryId => str(SettingsKeys.lastLibraryId);
  bool get scanRecursive => flag(SettingsKeys.scanRecursive);
  List<String> get scanExtensions => str(SettingsKeys.scanExtensions)
      .split(',')
      .map((String s) => s.trim().toLowerCase())
      .where((String s) => s.isNotEmpty)
      .toList();

  // ---- reader typography -------------------------------------------------
  double get fontSize => dbl(SettingsKeys.fontSize).clamp(12, 36).toDouble();
  int get fontWeight => integer(SettingsKeys.fontWeight);
  double get letterSpacing => dbl(SettingsKeys.letterSpacing);
  double get lineHeight =>
      dbl(SettingsKeys.lineHeight).clamp(1.0, 2.5).toDouble();
  double get paragraphSpacing => dbl(SettingsKeys.paragraphSpacing);
  double get firstLineIndent =>
      dbl(SettingsKeys.firstLineIndent).clamp(0, 2).toDouble();
  bool get justify => str(SettingsKeys.align) == ReaderAlign.justify;
  String get fontFamilyId => str(SettingsKeys.fontFamily);
  // 边距收敛区间与设置页滑块一致，防止脏值导致负数 padding。
  double get marginTop => dbl(SettingsKeys.marginTop).clamp(8, 96).toDouble();
  double get marginBottom =>
      dbl(SettingsKeys.marginBottom).clamp(8, 96).toDouble();
  double get marginLeft => dbl(SettingsKeys.marginLeft).clamp(8, 72).toDouble();
  double get marginRight =>
      dbl(SettingsKeys.marginRight).clamp(8, 72).toDouble();

  // ---- reader paging -----------------------------------------------------
  String get readerMode => str(SettingsKeys.readerMode);
  bool get isScrollMode => readerMode == ReaderModes.scroll;
  String get pageAnimation => str(SettingsKeys.pageAnimation);
  ReaderClickMap get clickMap =>
      ReaderClickMap.fromId(str(SettingsKeys.clickMap));
  bool get volumeKeys => flag(SettingsKeys.volumeKeys);
  double get autoScrollSpeed => dbl(SettingsKeys.autoScrollSpeed);
  int get sleepTimerMinutes => integer(SettingsKeys.sleepTimerMinutes);
  bool get keepScreenOn => flag(SettingsKeys.keepScreenOn);
  bool get immersive => flag(SettingsKeys.immersive);
  Duration get menuAutoHide =>
      Duration(seconds: integer(SettingsKeys.menuAutoHideSeconds).clamp(1, 30));

  // ---- reader display ----------------------------------------------------
  double get brightness =>
      dbl(SettingsKeys.brightness).clamp(0.2, 1.0).toDouble();
  bool get eyeCare => flag(SettingsKeys.eyeCare);
  double get eyeCareWarmth => dbl(SettingsKeys.eyeCareWarmth);
  bool get inlineImages => flag(SettingsKeys.inlineImages);

  // ---- reader chapters ---------------------------------------------------
  bool get autoLoadNext => flag(SettingsKeys.autoLoadNext);
  int get preloadChapters => integer(SettingsKeys.preloadChapters).clamp(0, 5);
  bool get showChapterTitle => flag(SettingsKeys.showChapterTitle);
  bool get showVolumeTitle => flag(SettingsKeys.showVolumeTitle);
  bool get skipEmptyChapters => flag(SettingsKeys.skipEmptyChapters);

  bool get exitConfirm => flag(SettingsKeys.resignConfirm);
  String get progressDisplay => str(SettingsKeys.progressDisplay);
  bool get jumpDirectly => flag(SettingsKeys.jumpDirectly);

  // ---- resource ----------------------------------------------------------
  String get cacheStrategy => str(SettingsKeys.cacheStrategy);
  int get cacheLimitMb => integer(SettingsKeys.cacheLimitMb);
  int get networkTimeout => integer(SettingsKeys.networkTimeout);
  int get retryCount => integer(SettingsKeys.retryCount);
  int get concurrency => integer(SettingsKeys.concurrency);
  int get requestInterval => integer(SettingsKeys.requestInterval);
  bool get imageEnabled => flag(SettingsKeys.imageEnabled);
  int get imageTimeout => integer(SettingsKeys.imageTimeout);
  int get searchTimeout => integer(SettingsKeys.searchTimeout);
  bool get preloadEnabled => flag(SettingsKeys.preloadEnabled);
}

/// 书架排序方式，持久化为字符串 id。
enum BookSortKey {
  recent('recent', '最近阅读'),
  added('added', '添加时间'),
  title('title', '书名'),
  author('author', '作者'),
  progress('progress', '阅读进度');

  const BookSortKey(this.id, this.label);
  final String id;
  final String label;

  static BookSortKey fromId(String? id) => BookSortKey.values.firstWhere(
        (BookSortKey s) => s.id == id,
        orElse: () => BookSortKey.recent,
      );
}
