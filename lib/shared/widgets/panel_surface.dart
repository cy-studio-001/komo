import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 统一的纯色面板容器：发丝描边，无模糊与阴影。
class PanelSurface extends StatelessWidget {
  const PanelSurface({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius,
    this.fill,
    this.border = true,
    this.clip = true,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final BorderRadius? borderRadius;
  final Color? fill;
  final bool border;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final KomoExtras extras = context.extras;
    final BorderRadius radius =
        borderRadius ?? BorderRadius.circular(extras.surfaceRadius);

    Widget result = DecoratedBox(
      decoration: BoxDecoration(
        color: fill ?? extras.panelFill,
        borderRadius: radius,
        border: border ? Border.all(color: extras.panelBorder, width: 1) : null,
      ),
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );

    if (clip) {
      result = ClipRRect(borderRadius: radius, child: result);
    }
    if (margin != null) {
      result = Padding(padding: margin!, child: result);
    }
    return result;
  }
}

/// 非阅读页的纯色背景。
class ShellBackdrop extends StatelessWidget {
  const ShellBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(color: context.colors.surface, child: child);
  }
}
