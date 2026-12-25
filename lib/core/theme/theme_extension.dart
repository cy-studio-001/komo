import 'package:flutter/material.dart';

/// 主题扩展色：ColorScheme 未覆盖的面板、品牌墨色、圆角与纸张色。
@immutable
class KomoExtras extends ThemeExtension<KomoExtras> {
  const KomoExtras({
    required this.accent,
    required this.surfaceRadius,
    required this.controlRadius,
    required this.brandDeep,
    required this.chromeFill,
    required this.chromeFillSolid,
    required this.panelFill,
    required this.panelFillSolid,
    required this.panelBorder,
    required this.hairline,
    required this.readerPaper,
    required this.readerInk,
    required this.readerInkSecondary,
    required this.readerHairline,
    required this.inkOnPaper,
    required this.badgeFill,
  });

  /// 强调色（跟随品牌色），不用于实心按钮背景。
  final Color accent;

  final double surfaceRadius;
  final double controlRadius;

  final Color brandDeep;

  final Color chromeFill;
  final Color chromeFillSolid;

  final Color panelFill;
  final Color panelFillSolid;
  final Color panelBorder;

  final Color hairline;

  /// 阅读正文背景（纯色）。
  final Color readerPaper;
  final Color readerInk;
  final Color readerInkSecondary;
  final Color readerHairline;

  /// 阅读纸色上的文字色。
  final Color inkOnPaper;

  final Color badgeFill;

  @override
  KomoExtras copyWith({
    Color? accent,
    double? surfaceRadius,
    double? controlRadius,
    Color? brandDeep,
    Color? chromeFill,
    Color? chromeFillSolid,
    Color? panelFill,
    Color? panelFillSolid,
    Color? panelBorder,
    Color? hairline,
    Color? readerPaper,
    Color? readerInk,
    Color? readerInkSecondary,
    Color? readerHairline,
    Color? inkOnPaper,
    Color? badgeFill,
  }) {
    return KomoExtras(
      accent: accent ?? this.accent,
      surfaceRadius: surfaceRadius ?? this.surfaceRadius,
      controlRadius: controlRadius ?? this.controlRadius,
      brandDeep: brandDeep ?? this.brandDeep,
      chromeFill: chromeFill ?? this.chromeFill,
      chromeFillSolid: chromeFillSolid ?? this.chromeFillSolid,
      panelFill: panelFill ?? this.panelFill,
      panelFillSolid: panelFillSolid ?? this.panelFillSolid,
      panelBorder: panelBorder ?? this.panelBorder,
      hairline: hairline ?? this.hairline,
      readerPaper: readerPaper ?? this.readerPaper,
      readerInk: readerInk ?? this.readerInk,
      readerInkSecondary: readerInkSecondary ?? this.readerInkSecondary,
      readerHairline: readerHairline ?? this.readerHairline,
      inkOnPaper: inkOnPaper ?? this.inkOnPaper,
      badgeFill: badgeFill ?? this.badgeFill,
    );
  }

  @override
  KomoExtras lerp(ThemeExtension<KomoExtras>? other, double t) {
    if (other is! KomoExtras) return this;
    double mix(double a, double b) => a + (b - a) * t;
    return KomoExtras(
      accent: Color.lerp(accent, other.accent, t)!,
      surfaceRadius: mix(surfaceRadius, other.surfaceRadius),
      controlRadius: mix(controlRadius, other.controlRadius),
      brandDeep: Color.lerp(brandDeep, other.brandDeep, t)!,
      chromeFill: Color.lerp(chromeFill, other.chromeFill, t)!,
      chromeFillSolid: Color.lerp(chromeFillSolid, other.chromeFillSolid, t)!,
      panelFill: Color.lerp(panelFill, other.panelFill, t)!,
      panelFillSolid: Color.lerp(panelFillSolid, other.panelFillSolid, t)!,
      panelBorder: Color.lerp(panelBorder, other.panelBorder, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      readerPaper: Color.lerp(readerPaper, other.readerPaper, t)!,
      readerInk: Color.lerp(readerInk, other.readerInk, t)!,
      readerInkSecondary:
          Color.lerp(readerInkSecondary, other.readerInkSecondary, t)!,
      readerHairline: Color.lerp(readerHairline, other.readerHairline, t)!,
      inkOnPaper: Color.lerp(inkOnPaper, other.inkOnPaper, t)!,
      badgeFill: Color.lerp(badgeFill, other.badgeFill, t)!,
    );
  }
}
