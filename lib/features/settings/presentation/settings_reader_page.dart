import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/settings_section.dart';
import '../domain/app_settings.dart';
import '../domain/settings_keys.dart';
import 'reader_preview_card.dart';
import 'settings_controller.dart';
import 'settings_page.dart';

class SettingsReaderPage extends ConsumerWidget {
  const SettingsReaderPage({super.key});

  static bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings s = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    void set(String key, Object? value) => notifier.set(key, value);

    Future<void> confirmReset() async {
      final bool? ok = await showDialog<bool>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('恢复阅读默认设置'),
          content: const Text('字号、行距、边距、翻页方式等阅读设置都会恢复初始值，此操作无法撤销。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('恢复'),
            ),
          ],
        ),
      );
      if (ok == true) notifier.resetSection(SettingsSections.reader);
    }

    return SettingsScaffold(
      title: '阅读设置',
      actions: <Widget>[
        TextButton(
          onPressed: confirmReset,
          child: const Text('恢复默认'),
        ),
      ],
      children: <Widget>[
        ReaderPreviewCard(settings: s),
        SettingsSection(
          title: '排版',
          children: <Widget>[
            SettingsChoiceTile<String>(
              title: '字体',
              options: ReaderFonts.labels,
              value: s.fontFamilyId,
              onChanged: (String v) => set(SettingsKeys.fontFamily, v),
            ),
            SettingsSliderTile(
              title: '字号',
              value: s.fontSize,
              min: 12,
              max: 36,
              divisions: 24,
              label: '${s.fontSize.toStringAsFixed(0)} pt',
              onChanged: (double v) => set(SettingsKeys.fontSize, v),
            ),
            SettingsChoiceTile<int>(
              title: '字重',
              options: const <int, String>{
                300: '细',
                400: '常规',
                500: '中粗',
                600: '粗'
              },
              value: s.fontWeight,
              onChanged: (int v) => set(SettingsKeys.fontWeight, v),
            ),
            SettingsSliderTile(
              title: '字距',
              value: s.letterSpacing,
              min: 0,
              max: 2,
              divisions: 20,
              label: s.letterSpacing.toStringAsFixed(1),
              onChanged: (double v) => set(SettingsKeys.letterSpacing, v),
            ),
            SettingsSliderTile(
              title: '行距',
              value: s.lineHeight,
              min: 1,
              max: 2.5,
              divisions: 30,
              label: s.lineHeight.toStringAsFixed(2),
              onChanged: (double v) => set(SettingsKeys.lineHeight, v),
            ),
            SettingsSliderTile(
              title: '段间距',
              value: s.paragraphSpacing,
              min: 0,
              max: 24,
              divisions: 24,
              label: s.paragraphSpacing.toStringAsFixed(0),
              onChanged: (double v) => set(SettingsKeys.paragraphSpacing, v),
            ),
            SettingsSliderTile(
              title: '首行缩进',
              value: s.firstLineIndent,
              min: 0,
              max: 2,
              divisions: 2,
              label: '${s.firstLineIndent.toStringAsFixed(0)} 字',
              onChanged: (double v) => set(SettingsKeys.firstLineIndent, v),
            ),
            SettingsChoiceTile<String>(
              title: '对齐方式',
              options: const <String, String>{
                ReaderAlign.left: '左对齐',
                ReaderAlign.justify: '两端对齐',
              },
              value: s.justify ? ReaderAlign.justify : ReaderAlign.left,
              onChanged: (String v) => set(SettingsKeys.align, v),
            ),
            SettingsSliderTile(
              title: '上边距',
              value: s.marginTop,
              min: 8,
              max: 96,
              divisions: 22,
              onChanged: (double v) => set(SettingsKeys.marginTop, v),
            ),
            SettingsSliderTile(
              title: '下边距',
              value: s.marginBottom,
              min: 8,
              max: 96,
              divisions: 22,
              onChanged: (double v) => set(SettingsKeys.marginBottom, v),
            ),
            SettingsSliderTile(
              title: '左边距',
              value: s.marginLeft,
              min: 8,
              max: 72,
              divisions: 16,
              onChanged: (double v) => set(SettingsKeys.marginLeft, v),
            ),
            SettingsSliderTile(
              title: '右边距',
              value: s.marginRight,
              min: 8,
              max: 72,
              divisions: 16,
              onChanged: (double v) => set(SettingsKeys.marginRight, v),
            ),
          ],
        ),
        SettingsSection(
          title: '翻页与交互',
          children: <Widget>[
            SettingsChoiceTile<String>(
              title: '阅读模式',
              options: const <String, String>{
                ReaderModes.scroll: '上下滚动',
                ReaderModes.page: '左右翻页',
              },
              value: s.readerMode,
              onChanged: (String v) => set(SettingsKeys.readerMode, v),
            ),
            if (!s.isScrollMode)
              SettingsChoiceTile<String>(
                title: '翻页动画',
                options: PageAnimations.labels,
                value: s.pageAnimation,
                onChanged: (String v) => set(SettingsKeys.pageAnimation, v),
              ),
            SettingsChoiceTile<String>(
              title: '点击区域',
              options: <String, String>{
                for (final ReaderClickMap m in ReaderClickMap.values)
                  m.id: m.label,
              },
              value: s.clickMap.id,
              onChanged: (String v) => set(SettingsKeys.clickMap, v),
            ),
            SettingsSwitchTile(
              title: '音量键翻页',
              subtitle: 'Android 上可用音量键翻页',
              value: s.volumeKeys,
              onChanged: (bool v) => set(SettingsKeys.volumeKeys, v),
            ),
            SettingsSliderTile(
              title: '自动滚动速度',
              value: s.autoScrollSpeed,
              min: 10,
              max: 120,
              divisions: 22,
              label: '${s.autoScrollSpeed.toStringAsFixed(0)} 字/分',
              onChanged: (double v) => set(SettingsKeys.autoScrollSpeed, v),
            ),
            SettingsChoiceTile<int>(
              title: '睡眠定时',
              options: const <int, String>{
                0: '关闭',
                15: '15 分',
                30: '30 分',
                60: '60 分',
                90: '90 分',
              },
              value: s.sleepTimerMinutes,
              onChanged: (int v) => set(SettingsKeys.sleepTimerMinutes, v),
            ),
            SettingsSwitchTile(
              title: '屏幕常亮',
              value: s.keepScreenOn,
              enabled: !_isDesktop,
              subtitle: _isDesktop ? '桌面端由系统电源策略管理' : null,
              onChanged: (bool v) => set(SettingsKeys.keepScreenOn, v),
            ),
            SettingsSwitchTile(
              title: '全屏模式',
              subtitle: '隐藏状态栏与导航栏',
              value: s.immersive,
              onChanged: (bool v) => set(SettingsKeys.immersive, v),
            ),
          ],
        ),
        SettingsSection(
          title: '显示',
          description: '背景色与亮度只影响阅读正文，不改变系统设置。',
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(Space.l),
              child: Wrap(
                spacing: Space.s,
                runSpacing: Space.s,
                children: <Widget>[
                  for (final PaperTone tone in PaperTones.all)
                    GestureDetector(
                      onTap: () => set(SettingsKeys.paperId, tone.id),
                      child: Container(
                        width: 54,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: tone.background,
                          borderRadius: BorderRadius.circular(Radii.s),
                          border: Border.all(
                            color: s.paper.id == tone.id
                                ? context.colors.primary
                                : context.extras.hairline,
                            width: s.paper.id == tone.id ? 2 : 1,
                          ),
                        ),
                        child: Text(
                          tone.label,
                          style: TextStyle(fontSize: 10, color: tone.ink),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SettingsSliderTile(
              title: '亮度',
              value: s.brightness,
              min: 0.3,
              max: 1,
              divisions: 14,
              label: '${(s.brightness * 100).round()}%',
              onChanged: (double v) => set(SettingsKeys.brightness, v),
            ),
            SettingsSwitchTile(
              title: '护眼模式',
              subtitle: '降低色温',
              value: s.eyeCare,
              onChanged: (bool v) => set(SettingsKeys.eyeCare, v),
            ),
            SettingsSliderTile(
              title: '护眼色温',
              value: s.eyeCareWarmth,
              min: 0,
              max: 1,
              divisions: 10,
              label: '${(s.eyeCareWarmth * 100).round()}%',
              onChanged: (double v) => set(SettingsKeys.eyeCareWarmth, v),
            ),
            SettingsSwitchTile(
              title: '行内图片',
              value: s.inlineImages,
              enabled: false,
              subtitle: '当前版本只提取文字，图片渲染尚未接入',
              onChanged: (bool v) => set(SettingsKeys.inlineImages, v),
            ),
          ],
        ),
        SettingsSection(
          title: '章节',
          children: <Widget>[
            SettingsSwitchTile(
              title: '自动加载下一章',
              value: s.autoLoadNext,
              onChanged: (bool v) => set(SettingsKeys.autoLoadNext, v),
            ),
            SettingsSwitchTile(
              title: '章节预加载',
              subtitle: '提前缓存后续章节，翻页更流畅',
              value: s.preloadEnabled,
              onChanged: (bool v) => set(SettingsKeys.preloadEnabled, v),
            ),
            SettingsSliderTile(
              title: '章节预加载数量',
              value: s.preloadChapters.toDouble(),
              min: 0,
              max: 5,
              divisions: 5,
              label: '${s.preloadChapters} 章',
              onChanged: (double v) =>
                  set(SettingsKeys.preloadChapters, v.round()),
            ),
            SettingsSwitchTile(
              title: '显示章节标题',
              value: s.showChapterTitle,
              onChanged: (bool v) => set(SettingsKeys.showChapterTitle, v),
            ),
            SettingsSwitchTile(
              title: '显示卷标题',
              value: s.showVolumeTitle,
              onChanged: (bool v) => set(SettingsKeys.showVolumeTitle, v),
            ),
            SettingsSwitchTile(
              title: '空章跳过',
              value: s.skipEmptyChapters,
              onChanged: (bool v) => set(SettingsKeys.skipEmptyChapters, v),
            ),
          ],
        ),
        SettingsSection(
          title: '其他',
          children: <Widget>[
            SettingsChoiceTile<String>(
              title: '进度显示方式',
              options: const <String, String>{
                'percent': '百分比',
                'page': '页码',
                'chapter': '章节',
                'none': '隐藏',
              },
              value: s.progressDisplay,
              onChanged: (String v) => set(SettingsKeys.progressDisplay, v),
            ),
            SettingsSwitchTile(
              title: '退出阅读时确认',
              value: s.exitConfirm,
              onChanged: (bool v) => set(SettingsKeys.resignConfirm, v),
            ),
            SettingsSwitchTile(
              title: '点击书籍直接继续阅读',
              subtitle: '关闭后会询问「继续/从头」',
              value: s.jumpDirectly,
              onChanged: (bool v) => set(SettingsKeys.jumpDirectly, v),
            ),
          ],
        ),
      ],
    );
  }
}
