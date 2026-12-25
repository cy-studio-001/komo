import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 底部操作栏的「图标 + 文字」按钮：阅读器底栏与书架多选栏共用同一实现。
class IconBarAction extends StatelessWidget {
  const IconBarAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Color tone = color ?? context.colors.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.s),
      child: Padding(
        padding:
            const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 19, color: tone),
            const SizedBox(height: 2),
            Text(label, style: context.texts.labelSmall?.copyWith(color: tone)),
          ],
        ),
      ),
    );
  }
}
