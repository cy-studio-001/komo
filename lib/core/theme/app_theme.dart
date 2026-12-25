import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme_extension.dart';
import 'tokens.dart';

export 'theme_extension.dart';
export 'theme_models.dart';
export 'tokens.dart';

/// 使用系统 CJK 字体栈，不打包字体文件。
abstract final class KomoFonts {
  static const List<String> uiFallback = <String>[
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'PingFang SC',
    'Noto Sans CJK SC',
    'Source Han Sans SC',
    'Droid Sans Fallback',
  ];

  static const List<String> serifFallback = <String>[
    'Source Han Serif SC',
    'Noto Serif CJK SC',
    'Songti SC',
    'SimSun',
    'STSong',
  ];
}

/// 构建默认外观主题；ToneMode 决定亮暗配色。
ThemeData buildKomoTheme({
  required Brightness brightness,
  required PaperTone paper,
  bool followBrand = true,
}) {
  final ColorScheme base = ColorScheme.fromSeed(
    seedColor: BrandColor.brandDeep,
    brightness: brightness,
  );
  final ColorScheme scheme = _tuneScheme(base, brightness, followBrand);
  final bool isDark = brightness == Brightness.dark;
  final Color solidPage =
      isDark ? BrandColor.surfaceDark : BrandColor.surfaceLight;

  // 不透明面板 + 细描边。
  final Color panelBase = Color.alphaBlend(
    isDark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow,
    solidPage,
  );
  final Color panelBorder =
      (isDark ? BrandColor.inkFaint : BrandColor.inkStrong).withOpacity(0.08);

  // 墨色承载主操作（亮色 FilledButton 底），金色只做点睛（accent / 指示）。
  final Color brandInk = isDark ? scheme.primary : BrandColor.brandDeep;
  final Color accent = followBrand
      ? (isDark ? BrandColor.goldBright : BrandColor.goldDeep)
      : scheme.secondary;

  final KomoExtras extras = KomoExtras(
    accent: accent,
    surfaceRadius: Shapes.card,
    controlRadius: Shapes.control,
    brandDeep: brandInk,
    chromeFill: solidPage,
    chromeFillSolid: solidPage,
    panelFill: panelBase,
    panelFillSolid: panelBase,
    panelBorder: panelBorder,
    hairline: scheme.outlineVariant.withOpacity(isDark ? 0.34 : 0.5),
    readerPaper: paper.background,
    readerInk: paper.ink,
    readerInkSecondary: paper.subInk,
    readerHairline: paper.hairline,
    inkOnPaper: paper.ink,
    badgeFill: scheme.primary.withOpacity(isDark ? 0.22 : 0.12),
  );

  final TextTheme text = _textTheme(scheme);
  final BorderRadius cardBorder = BorderRadius.circular(Shapes.card);
  final BorderRadius dialogBorder = BorderRadius.circular(Shapes.dialog);
  final BorderRadius controlBorder = BorderRadius.circular(Shapes.control);
  final BorderRadius fieldBorder = BorderRadius.circular(Shapes.field);
  final BorderRadius menuBorder = BorderRadius.circular(Shapes.menu);
  final Color indicatorFill = BrandColor.gold.withOpacity(isDark ? 0.26 : 0.20);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: solidPage,
    canvasColor: solidPage,
    dividerColor: extras.hairline,
    splashFactory: InkRipple.splashFactory,
    visualDensity: VisualDensity.standard,
    focusColor: scheme.primary.withOpacity(0.30),
    textTheme: text,
    primaryTextTheme: text,
    extensions: <ThemeExtension<dynamic>>[extras],
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: KomoPageTransitionsBuilder(),
        TargetPlatform.windows: KomoPageTransitionsBuilder(),
        TargetPlatform.linux: KomoPageTransitionsBuilder(),
        TargetPlatform.macOS: KomoPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: solidPage,
      surfaceTintColor: BrandColor.transparent,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 56,
      titleTextStyle: text.titleLarge,
      systemOverlayStyle:
          isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      iconTheme: IconThemeData(color: scheme.onSurface, size: 22),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: BrandColor.transparent,
      surfaceTintColor: BrandColor.transparent,
      elevation: 0,
      height: 64,
      indicatorColor: indicatorFill,
      indicatorShape: const StadiumBorder(),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (Set<WidgetState> states) => text.labelSmall?.copyWith(
          color: states.contains(WidgetState.selected)
              ? scheme.onSurface
              : scheme.onSurfaceVariant,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (Set<WidgetState> states) => IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected)
              ? (isDark ? BrandColor.brandDeep : scheme.primary)
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: BrandColor.transparent,
      elevation: 0,
      indicatorColor: indicatorFill,
      indicatorShape: const StadiumBorder(),
      selectedIconTheme: IconThemeData(
        color: isDark ? BrandColor.brandDeep : scheme.primary,
        size: 22,
      ),
      unselectedIconTheme:
          IconThemeData(color: scheme.onSurfaceVariant, size: 22),
      selectedLabelTextStyle: text.labelMedium?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle:
          text.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
    cardTheme: CardTheme(
      color: panelBase,
      surfaceTintColor: BrandColor.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: cardBorder),
      clipBehavior: Clip.antiAlias,
    ),
    dialogTheme: DialogTheme(
      backgroundColor: panelBase,
      surfaceTintColor: BrandColor.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: dialogBorder),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
      actionsPadding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: panelBase,
      surfaceTintColor: BrandColor.transparent,
      modalBackgroundColor: panelBase,
      elevation: 0,
      showDragHandle: true,
      dragHandleColor: scheme.onSurfaceVariant.withOpacity(0.35),
      dragHandleSize: const Size(40, 4),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(Shapes.dialog),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: panelBase,
      surfaceTintColor: BrandColor.transparent,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: menuBorder),
      textStyle: text.bodyMedium,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withOpacity(isDark ? 0.5 : 0.6),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: Space.m,
        vertical: Space.m,
      ),
      hintStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      border: OutlineInputBorder(
        borderRadius: fieldBorder,
        borderSide: BorderSide(color: extras.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: fieldBorder,
        borderSide: BorderSide(color: extras.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: fieldBorder,
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: extras.hairline,
      thickness: 1,
      space: 1,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurfaceVariant,
      textColor: scheme.onSurface,
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle:
          text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.l),
      minVerticalPadding: Space.m,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.m),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor:
          scheme.surfaceContainerHighest.withOpacity(isDark ? 0.5 : 0.7),
      selectedColor: scheme.primary.withOpacity(isDark ? 0.24 : 0.14),
      side: BorderSide(color: extras.hairline),
      labelStyle: text.labelMedium ?? const TextStyle(),
      secondaryLabelStyle: (text.labelMedium ?? const TextStyle())
          .copyWith(color: scheme.primary),
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 0),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.pill)),
      showCheckmark: false,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 3,
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.primary.withOpacity(isDark ? 0.24 : 0.14),
      thumbColor: scheme.primary,
      overlayColor: scheme.primary.withOpacity(0.12),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (Set<WidgetState> s) => s.contains(WidgetState.selected)
            ? scheme.onPrimary
            : scheme.outline,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (Set<WidgetState> s) => s.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.surfaceContainerHighest,
      ),
      trackOutlineColor: WidgetStateProperty.all(BrandColor.transparent),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        textStyle: WidgetStateProperty.all(text.labelMedium),
        side: WidgetStateProperty.all(BorderSide(color: extras.hairline)),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.s)),
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (Set<WidgetState> s) => s.contains(WidgetState.selected)
              ? scheme.primary.withOpacity(isDark ? 0.24 : 0.14)
              : BrandColor.transparent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (Set<WidgetState> s) => s.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: panelBase,
      contentTextStyle: text.bodyMedium,
      actionTextColor: scheme.primary,
      closeIconColor: scheme.primary,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.m),
        side: BorderSide(color: extras.hairline),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withOpacity(0.22),
      selectionHandleColor: scheme.primary,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStateProperty.all(6),
      radius: const Radius.circular(Radii.pill),
      thumbColor: WidgetStateProperty.all(
        scheme.onSurface.withOpacity(0.18),
      ),
      crossAxisMargin: 2,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      textStyle: text.labelSmall?.copyWith(color: scheme.onInverseSurface),
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(Radii.xs),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.primary.withOpacity(0.14),
      circularTrackColor: scheme.primary.withOpacity(0.14),
      linearMinHeight: 3,
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: scheme.onSurfaceVariant,
        minimumSize: const Size(Space.minTapTarget, Space.minTapTarget),
        highlightColor: scheme.primary.withOpacity(0.08),
        shape: RoundedRectangleBorder(borderRadius: controlBorder),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        side: BorderSide(color: extras.hairline),
        shape: RoundedRectangleBorder(borderRadius: controlBorder),
        minimumSize: const Size(0, Space.minTapTarget),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        textStyle: text.labelLarge,
        minimumSize: const Size(0, Space.minTapTarget),
        padding: const EdgeInsets.symmetric(horizontal: Space.m),
        shape: RoundedRectangleBorder(borderRadius: controlBorder),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: isDark ? scheme.primary : brandInk,
        foregroundColor: isDark ? scheme.onPrimary : BrandColor.onPrimaryDeep,
        shape: RoundedRectangleBorder(borderRadius: controlBorder),
        minimumSize: const Size(0, Space.minTapTarget),
        padding: const EdgeInsets.symmetric(horizontal: Space.xl),
        textStyle: text.labelLarge,
        elevation: 0,
      ),
    ),
  );
}

ColorScheme _tuneScheme(ColorScheme base, Brightness b, bool followBrand) {
  final bool isDark = b == Brightness.dark;
  if (!isDark) {
    final ColorScheme neutral = base.copyWith(
      surface: BrandColor.surfaceLight,
      onSurface: BrandColor.inkStrong,
      onSurfaceVariant: BrandColor.inkMuted,
      error: BrandColor.error,
      outlineVariant: Color.alphaBlend(
        BrandColor.inkStrong.withOpacity(0.10),
        BrandColor.surfaceLight,
      ),
      surfaceTint: BrandColor.transparent,
    );
    if (!followBrand) return neutral;
    return neutral.copyWith(
      primary: BrandColor.primary,
      onPrimary: BrandColor.onPrimary,
      primaryContainer: Color.alphaBlend(
        BrandColor.primary.withOpacity(0.10),
        BrandColor.surfaceLight,
      ),
      onPrimaryContainer: BrandColor.brandDeep,
      secondary: BrandColor.goldDeep,
      onSecondary: BrandColor.onPrimaryDeep,
      secondaryContainer: Color.alphaBlend(
        BrandColor.gold.withOpacity(0.16),
        BrandColor.surfaceLight,
      ),
      onSecondaryContainer: BrandColor.brandDeep,
    );
  }
  final ColorScheme neutral = base.copyWith(
    surface: BrandColor.surfaceDark,
    onSurface: BrandColor.inkOnDark,
    onSurfaceVariant: BrandColor.inkMutedDark,
    error: BrandColor.errorDark,
    outlineVariant: Color.alphaBlend(
      BrandColor.inkOnDark.withOpacity(0.12),
      BrandColor.surfaceDark,
    ),
    surfaceTint: BrandColor.transparent,
  );
  if (!followBrand) return neutral;
  return neutral.copyWith(
    primary: BrandColor.goldBright,
    onPrimary: BrandColor.brandDeep,
    secondary: BrandColor.secondaryDark,
    secondaryContainer: Color.alphaBlend(
      BrandColor.secondaryDark.withOpacity(0.20),
      BrandColor.surfaceDark,
    ),
    onSecondaryContainer: BrandColor.inkOnDark,
  );
}

TextTheme _textTheme(ColorScheme scheme) {
  TextStyle s(TypeSpec spec) => TextStyle(
        fontSize: spec.size,
        height: spec.height,
        fontWeight: spec.weight,
        letterSpacing: spec.tracking,
        fontFamilyFallback: KomoFonts.uiFallback,
        color: scheme.onSurface,
      );

  return TextTheme(
    displayLarge: s(TypeScale.display),
    displayMedium:
        s(TypeScale.display).copyWith(fontSize: TypeScale.headline.size),
    displaySmall: s(TypeScale.headline),
    headlineLarge: s(TypeScale.headline),
    headlineMedium:
        s(TypeScale.headline).copyWith(fontSize: TypeScale.titleL.size),
    headlineSmall: s(TypeScale.titleL),
    titleLarge: s(TypeScale.titleL),
    titleMedium: s(TypeScale.title),
    titleSmall: s(TypeScale.bodyStrong),
    bodyLarge: s(TypeScale.bodyL),
    bodyMedium: s(TypeScale.body),
    bodySmall: s(TypeScale.bodyS),
    labelLarge: s(TypeScale.label),
    labelMedium: s(TypeScale.label),
    labelSmall: s(TypeScale.labelS),
  );
}

/// 页面淡入上移转场：240ms，无回弹。
class KomoPageTransitionsBuilder extends PageTransitionsBuilder {
  const KomoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final CurvedAnimation fade = CurvedAnimation(
      parent: animation,
      curve: Motion.curve,
      reverseCurve: Motion.curveIn,
    );
    return FadeTransition(
      opacity: fade,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.012),
          end: Offset.zero,
        ).animate(fade),
        child: child,
      ),
    );
  }
}

/// 便捷获取 [KomoExtras] 与字阶。
extension KomoThemeX on BuildContext {
  KomoExtras get extras => Theme.of(this).extension<KomoExtras>()!;
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get texts => Theme.of(this).textTheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  bool get isCompact => MediaQuery.sizeOf(this).width < Space.breakpoint;
}
