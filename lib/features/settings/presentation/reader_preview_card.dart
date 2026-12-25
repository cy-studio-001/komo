import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../domain/app_settings.dart';
import '../domain/settings_keys.dart';

/// 阅读排版实时预览卡，由 AppSettings 驱动。
class ReaderPreviewCard extends StatelessWidget {
  const ReaderPreviewCard({super.key, required this.settings});

  final AppSettings settings;

  static const List<String> _sample = <String>[
    '夜行船在江心停住，岸上的灯火被水波揉成一片碎金。他合上书，忽然听见远处的更鼓，'
        '像是从很多年前传过来的。',
    '风从窗缝里钻进来，吹得纸页轻轻翻动。他把书签夹回原处，靠着船舷，'
        '看那一轮月亮慢慢移过桅杆。',
  ];

  @override
  Widget build(BuildContext context) {
    final PaperTone paper = settings.paper;
    final double size = settings.fontSize;
    final TextStyle style = TextStyle(
      fontSize: size,
      height: settings.lineHeight,
      letterSpacing: settings.letterSpacing,
      color: paper.ink,
      fontWeight: _weight(settings.fontWeight),
      fontFamilyFallback: ReaderFonts.fallbackFor(settings.fontFamilyId),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '预览',
                style: context.texts.labelMedium?.copyWith(
                  color: context.colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: Space.s),
              Text(
                '${size.toStringAsFixed(0)}pt · 行距 ${settings.lineHeight.toStringAsFixed(2)}'
                ' · ${settings.justify ? '两端对齐' : '左对齐'}',
                style: context.texts.labelSmall?.copyWith(
                  color: context.colors.onSurfaceVariant.withOpacity(0.8),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.s),
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.l),
            child: Container(
              height: 196,
              decoration: BoxDecoration(
                color: paper.background,
                border: Border.all(color: context.extras.hairline),
              ),
              padding: EdgeInsets.fromLTRB(
                settings.marginLeft,
                settings.marginTop,
                settings.marginRight,
                settings.marginBottom,
              ),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (int i = 0; i < _sample.length; i++) ...<Widget>[
                      Text(
                        i == 0 && settings.firstLineIndent > 0
                            ? '${'　' * settings.firstLineIndent.round()}${_sample[i]}'
                            : _sample[i],
                        textAlign: settings.justify
                            ? TextAlign.justify
                            : TextAlign.start,
                        style: style,
                      ),
                      if (i != _sample.length - 1)
                        SizedBox(height: settings.paragraphSpacing),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  FontWeight _weight(int value) {
    for (final FontWeight weight in FontWeight.values) {
      if (weight.value == value) return weight;
    }
    return FontWeight.w400;
  }
}
