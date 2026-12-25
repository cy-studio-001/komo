import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 纸张色选择器：主题设置页与阅读内设置面板共用。
class PaperTonePicker extends StatelessWidget {
  const PaperTonePicker({
    super.key,
    required this.selectedId,
    required this.onSelected,
  });

  final String selectedId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Space.s,
      runSpacing: Space.s,
      children: <Widget>[
        for (final PaperTone tone in PaperTones.all)
          GestureDetector(
            onTap: () => onSelected(tone.id),
            child: Container(
              width: 56,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tone.background,
                borderRadius: BorderRadius.circular(Radii.s),
                border: Border.all(
                  color: selectedId == tone.id
                      ? context.colors.primary
                      : context.extras.hairline,
                  width: selectedId == tone.id ? 2 : 1,
                ),
              ),
              child: Text(
                tone.label,
                style: TextStyle(fontSize: 10, color: tone.ink),
              ),
            ),
          ),
      ],
    );
  }
}
