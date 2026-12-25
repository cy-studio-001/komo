import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/paper_tone_picker.dart';
import '../../../shared/widgets/settings_section.dart';
import '../domain/app_settings.dart';
import '../domain/settings_keys.dart';
import 'settings_controller.dart';
import 'settings_page.dart';

class SettingsThemePage extends ConsumerWidget {
  const SettingsThemePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings s = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    void set(String key, Object? value) => notifier.set(key, value);

    return SettingsScaffold(
      title: '主题设置',
      actions: <Widget>[
        TextButton(
          onPressed: () => notifier.resetSection(SettingsSections.theme),
          child: const Text('恢复默认'),
        ),
      ],
      children: <Widget>[
        SettingsSection(
          title: '色调',
          description: '外观固定为默认样式，只能选择亮暗来源。',
          children: <Widget>[
            SettingsChoiceTile<String>(
              title: '色调模式',
              subtitle: s.tone.description,
              options: <String, String>{
                for (final ToneMode mode in ToneMode.values)
                  mode.id: mode.label,
              },
              value: s.tone.id,
              onChanged: (String v) => set(SettingsKeys.toneMode, v),
            ),
            if (s.tone == ToneMode.auto)
              SettingsValueTile(
                title: '自动切换区间',
                subtitle: '区间内使用亮色，区间外使用暗色',
                value:
                    '${_time(s.autoStartMinute)} – ${_time(s.autoEndMinute)}',
                onTap: () async {
                  final TimeOfDay? start = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(
                      hour: s.autoStartMinute ~/ 60,
                      minute: s.autoStartMinute % 60,
                    ),
                  );
                  if (start == null || !context.mounted) return;
                  final TimeOfDay? end = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(
                      hour: s.autoEndMinute ~/ 60,
                      minute: s.autoEndMinute % 60,
                    ),
                  );
                  if (end == null) return;
                  notifier.setMany(<String, Object?>{
                    SettingsKeys.autoStartMinute:
                        start.hour * 60 + start.minute,
                    SettingsKeys.autoEndMinute: end.hour * 60 + end.minute,
                  });
                },
              ),
          ],
        ),
        SettingsSection(
          title: '阅读纸张',
          description: '纸张色与文字色只作用于阅读正文，不影响外壳。',
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(Space.l),
              child: PaperTonePicker(
                selectedId: s.paper.id,
                onSelected: (String id) => set(SettingsKeys.paperId, id),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: '品牌',
          children: <Widget>[
            SettingsSwitchTile(
              title: '跟随品牌色',
              subtitle: '墨金主题：墨色主操作、香槟金点睛；关闭后改用种子派生的 M3 色阶',
              value: s.followBrand,
              onChanged: (bool v) => set(SettingsKeys.followBrand, v),
            ),
          ],
        ),
      ],
    );
  }

  String _time(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
}
