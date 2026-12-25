/// KOMO 设计令牌：颜色、间距、圆角、字阶与动效的唯一来源。
library;

import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';

// ---- Colour ----

abstract final class BrandColor {
  /// 品牌墨金主色：亮色用墨、暗色用金；金色只做强调。
  static const Color primary = Color(0xFF20242C);

  /// 墨色最深一档：种子色、亮色模式填充按钮的底。
  static const Color brandDeep = Color(0xFF14171C);

  /// 香槟金（图标书签同色）：导航指示、强调条、封面完成度。
  static const Color gold = Color(0xFFC9A670);

  /// 深一档的金：亮色模式下的金色图形与文字（保证对比度）。
  static const Color goldDeep = Color(0xFFA8803F);

  /// 暗色模式 primary：提亮的金。
  static const Color goldBright = Color(0xFFE5C48F);

  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color onPrimaryDeep = Color(0xFFFFFFFF);

  static const Color surfaceLight = Color(0xFFFAFBFC);
  static const Color surfaceDark = Color(0xFF121417);

  static const Color inkStrong = Color(0xFF1B1F24);
  static const Color inkMuted = Color(0xFF5B6472);
  static const Color inkFaint = Color(0x62FFFFFF);
  static const Color shadow = Color(0x1A000000);
  static const Color transparent = Color(0x00000000);
  static const Color scrim = Color(0x66000000);
  static const Color error = Color(0xFFD1423C);

  // 暗色中性色（由墨色种子派生）。
  static const Color inkOnDark = Color(0xFFE7EAEE);
  static const Color inkMutedDark = Color(0xFF9BA6B4);
  static const Color secondaryDark = Color(0xFFE5C48F);
  static const Color errorDark = Color(0xFFF2A6A2);
  static const Color warning = Color(0xFFD08B1E);
  static const Color success = Color(0xFF2E9D63);
}

/// 阅读纸张预设，仅用于正文。
class PaperTone {
  const PaperTone({
    required this.id,
    required this.label,
    required this.background,
    required this.ink,
  });

  final String id;
  final String label;
  final Color background;
  final Color ink;

  bool get isDark => background.computeLuminance() < 0.4;

  Color get subInk => ink.withOpacity(0.58);
  Color get hairline => ink.withOpacity(0.12);
}

abstract final class PaperTones {
  static const PaperTone rice = PaperTone(
    id: 'rice',
    label: '米白',
    background: Color(0xFFF7F3E9),
    ink: Color(0xFF2A2622),
  );
  static const PaperTone pure = PaperTone(
    id: 'pure',
    label: '纯白',
    background: Color(0xFFFFFFFF),
    ink: Color(0xFF1F2328),
  );
  static const PaperTone mist = PaperTone(
    id: 'mist',
    label: '雾灰',
    background: Color(0xFFEDEEF0),
    ink: Color(0xFF24282D),
  );
  static const PaperTone moss = PaperTone(
    id: 'moss',
    label: '豆绿',
    background: Color(0xFFE4EDDD),
    ink: Color(0xFF232B20),
  );
  static const PaperTone kraft = PaperTone(
    id: 'kraft',
    label: '牛皮',
    background: Color(0xFFF3E7D0),
    ink: Color(0xFF33291C),
  );
  static const PaperTone graphite = PaperTone(
    id: 'graphite',
    label: '深灰',
    background: Color(0xFF1A1A1A),
    ink: Color(0xFFC9C6C0),
  );
  static const PaperTone obsidian = PaperTone(
    id: 'obsidian',
    label: '纯黑',
    background: Color(0xFF000000),
    ink: Color(0xFFB9B7B3),
  );
  static const PaperTone midnight = PaperTone(
    id: 'midnight',
    label: '墨蓝',
    background: Color(0xFF101A24),
    ink: Color(0xFFB9C4CF),
  );

  static const List<PaperTone> all = <PaperTone>[
    rice,
    pure,
    mist,
    moss,
    kraft,
    graphite,
    obsidian,
    midnight,
  ];

  static PaperTone byId(String id) =>
      all.firstWhere((PaperTone t) => t.id == id, orElse: () => rice);
}

// ---- Spacing（4 的倍数）----

abstract final class Space {
  static const double xxs = 2;
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;

  /// 宽屏下的阅读栏最大宽度。
  static const double readingColumn = 720;

  /// 底部栏与侧栏导航的切换断点。
  static const double breakpoint = 600;

  /// 最小触控尺寸（48dp）。
  static const double minTapTarget = 48;
}

// ---- Radii ----

abstract final class Radii {
  static const double xs = 6;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double pill = 999;
}

// ---- Type scale ----

/// 五级字阶；字号与行高只在此定义。
class TypeSpec {
  const TypeSpec(this.size, this.height, this.weight, this.tracking);
  final double size;
  final double height;
  final FontWeight weight;
  final double tracking;
}

abstract final class TypeScale {
  static const TypeSpec display = TypeSpec(34, 1.18, FontWeight.w600, -0.6);
  static const TypeSpec headline = TypeSpec(26, 1.22, FontWeight.w600, -0.4);
  static const TypeSpec titleL = TypeSpec(20, 1.3, FontWeight.w600, -0.2);
  static const TypeSpec title = TypeSpec(16, 1.35, FontWeight.w600, 0);
  static const TypeSpec body = TypeSpec(14, 1.5, FontWeight.w400, 0);
  static const TypeSpec bodyStrong = TypeSpec(14, 1.5, FontWeight.w600, 0);
  static const TypeSpec bodyL = TypeSpec(15, 1.5, FontWeight.w400, 0);
  static const TypeSpec bodyS = TypeSpec(13, 1.45, FontWeight.w400, 0);
  static const TypeSpec label = TypeSpec(12, 1.35, FontWeight.w500, 0.1);
  static const TypeSpec labelS = TypeSpec(11, 1.3, FontWeight.w500, 0.2);
}

// ---- Motion ----

abstract final class Motion {
  static const Duration page = Duration(milliseconds: 240);
  static const Duration panel = Duration(milliseconds: 200);
  static const Duration state = Duration(milliseconds: 150);
  static const Duration readerMenu = Duration(milliseconds: 220);

  static const Curve curve = Curves.easeOutCubic;
  static const Curve curveIn = Curves.easeInCubic;

  /// 阅读菜单自动隐藏时长读取用户设置。
}

// ---- Shape ----

/// 统一圆角尺度，页面不得硬编码圆角。
abstract final class Shapes {
  static const double card = 10;
  static const double dialog = 20;
  static const double control = 10;
  static const double field = 12;
  static const double menu = 6;
}

// 封面与浮层使用的轻投影，不可作为唯一层次提示。

abstract final class Shadows {
  static const List<BoxShadow> cover = <BoxShadow>[
    BoxShadow(
      color: Color(0x141B1F24),
      blurRadius: 10,
      offset: Offset(0, 3),
    ),
  ];

  static const List<BoxShadow> panel = <BoxShadow>[
    BoxShadow(
      color: Color(0x101B1F24),
      blurRadius: 18,
      offset: Offset(0, 4),
    ),
  ];
}
