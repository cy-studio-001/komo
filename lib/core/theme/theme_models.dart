/// 四种色调模式，只决定亮暗配色的来源。
enum ToneMode {
  light('light', '亮色', '固定使用亮色方案'),
  dark('dark', '暗色', '固定使用暗色方案'),
  system('system', '跟随系统', '监听系统亮度实时切换'),
  auto('auto', '自动', '按时间区间切换，默认 07:00–19:00');

  const ToneMode(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  static ToneMode fromId(String? id) => ToneMode.values.firstWhere(
        (ToneMode m) => m.id == id,
        orElse: () => ToneMode.system,
      );
}

/// 阅读点击分区的五种导航区域。
enum ReaderClickMap {
  normal('normal', '中央菜单 / 左右翻页', '点击左右翻页，中央呼出菜单'),
  inverted('inverted', '中央翻页 / 左右菜单', '点击左右呼出菜单，中央翻页');

  const ReaderClickMap(this.id, this.label, this.description);
  final String id;
  final String label;
  final String description;

  static ReaderClickMap fromId(String? id) => ReaderClickMap.values.firstWhere(
        (ReaderClickMap m) => m.id == id,
        orElse: () => ReaderClickMap.normal,
      );
}
