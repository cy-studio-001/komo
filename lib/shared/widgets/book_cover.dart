import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 无内置图片的书封：缺封面时以品牌色底 + 书名排版兜底。
class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.title,
    this.author,
    this.path,
    this.width = 112,
    this.height,
    this.radius = Radii.m,
    this.missing = false,
  });

  final String title;
  final String? author;
  final String? path;
  final double width;
  final double? height;
  final double radius;
  final bool missing;

  @override
  Widget build(BuildContext context) {
    final bool fill = !width.isFinite;
    final bool compact = !fill && width < 76;
    final double h = fill ? 0 : (height ?? width * 1.42);
    final File? file = (path != null && path!.isNotEmpty) ? File(path!) : null;
    final String semanticLabel =
        '$title${(author ?? '').isEmpty ? '' : ' · ${author!}'}'
        '${missing ? '（文件丢失）' : ''}';

    final Widget cover = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (file != null)
            Image.file(
              file,
              fit: BoxFit.cover,
              cacheWidth: fill ? null : (width * 2).round(),
              errorBuilder: (BuildContext c, Object e, StackTrace? s) =>
                  _Fallback(title: title, author: author, compact: compact),
            )
          else
            _Fallback(title: title, author: author, compact: compact),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: context.extras.hairline),
                ),
              ),
            ),
          ),
          if (missing)
            DecoratedBox(
              decoration: BoxDecoration(
                color: context.colors.scrim.withOpacity(0.45),
              ),
              child: Center(
                child: Text(
                  '文件丢失',
                  style: context.texts.labelSmall?.copyWith(
                    color: BrandColor.onPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return Semantics(
      label: semanticLabel,
      image: file != null,
      child: ExcludeSemantics(
        child: fill ? cover : SizedBox(width: width, height: h, child: cover),
      ),
    );
  }
}

class _Fallback extends StatelessWidget {
  const _Fallback({
    required this.title,
    this.author,
    this.compact = false,
  });

  final String title;
  final String? author;

  /// 小尺寸模式只显示首字，完整标题通过 Semantics 播报。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = context.colors;
    final int seed = title.isEmpty
        ? 0
        : title.codeUnits.fold<int>(0, (int a, int b) => a + b);
    final double hue = (seed % 24) / 24;
    final Color base = Color.lerp(
      context.extras.accent,
      colors.primary,
      0.18 + hue * 0.34,
    )!;
    final BoxDecoration decoration = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          base,
          Color.alphaBlend(colors.surface, base.withOpacity(0.82))
        ],
      ),
    );

    if (compact) {
      final String glyph =
          title.isEmpty ? '书' : title.characters.first.toUpperCase();
      return DecoratedBox(
        decoration: decoration,
        child: Center(
          child: Text(
            glyph,
            style: context.texts.titleLarge?.copyWith(
              color: BrandColor.onPrimary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0,
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: decoration,
      child: Padding(
        padding: const EdgeInsets.all(Space.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Flexible(
              child: Text(
                title,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: context.texts.titleSmall?.copyWith(
                  color: BrandColor.onPrimary,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if ((author ?? '').isNotEmpty)
              Text(
                author!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.labelSmall?.copyWith(
                  color: BrandColor.onPrimary.withOpacity(0.72),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
