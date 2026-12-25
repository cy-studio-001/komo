import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 桌面端悬停反馈：叠一层淡品牌色并显示手型光标。
class HoverGlow extends StatefulWidget {
  const HoverGlow({
    super.key,
    required this.child,
    this.radius = Radii.m,
    this.cursor = SystemMouseCursors.click,
  });

  final Widget child;
  final double radius;
  final MouseCursor cursor;

  @override
  State<HoverGlow> createState() => _HoverGlowState();
}

class _HoverGlowState extends State<HoverGlow> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.cursor,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _pressed = false;
      }),
      child: Listener(
        onPointerDown: (_) => setState(() => _pressed = true),
        onPointerUp: (_) => setState(() => _pressed = false),
        onPointerCancel: (_) => setState(() => _pressed = false),
        child: Stack(
          children: <Widget>[
            widget.child,
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedContainer(
                  duration: Motion.state,
                  curve: Motion.curve,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.radius),
                    color: _pressed
                        ? context.colors.primary.withOpacity(0.10)
                        : _hover
                            ? context.colors.primary.withOpacity(0.05)
                            : BrandColor.transparent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
