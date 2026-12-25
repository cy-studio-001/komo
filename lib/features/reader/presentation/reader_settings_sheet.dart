import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/paper_tone_picker.dart';
import '../../settings/domain/app_settings.dart';
import '../../settings/domain/settings_keys.dart';
import '../../settings/presentation/settings_controller.dart';

Future<void> showReaderSettingsSheet(
    BuildContext context, WidgetRef ref) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (BuildContext context) => const _ReaderSettingsSheet(),
  );
}

class _ReaderSettingsSheet extends ConsumerStatefulWidget {
  const _ReaderSettingsSheet();

  @override
  ConsumerState<_ReaderSettingsSheet> createState() =>
      _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends ConsumerState<_ReaderSettingsSheet> {
  int _tab = 0;

  static const List<String> _tabs = <String>['排版', '翻页', '显示', '章节'];

  void _set(String key, Object? value) =>
      ref.read(settingsProvider.notifier).set(key, value);

  @override
  Widget build(BuildContext context) {
    final AppSettings s = ref.watch(settingsProvider);
    return SizedBox(
      height: math.min(MediaQuery.sizeOf(context).height * 0.7, 560),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text('阅读设置', style: context.texts.titleMedium),
                ),
                TextButton(
                  onPressed: () async {
                    final bool? ok = await showDialog<bool>(
                      context: context,
                      builder: (BuildContext context) => AlertDialog(
                        title: const Text('恢复阅读默认设置'),
                        content:
                            const Text('字号、行距、边距、翻页方式等阅读设置都会恢复初始值，此操作无法撤销。'),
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
                    if (ok == true) {
                      ref
                          .read(settingsProvider.notifier)
                          .resetSection(SettingsSections.reader);
                    }
                  },
                  child: const Text('恢复默认'),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Space.l),
              itemCount: _tabs.length,
              separatorBuilder: (_, __) => const SizedBox(width: Space.s),
              itemBuilder: (BuildContext context, int i) {
                final bool selected = i == _tab;
                return Semantics(
                  button: true,
                  selected: selected,
                  label: '${_tabs[i]}（第 ${i + 1} / ${_tabs.length} 页）',
                  child: GestureDetector(
                    onTap: () => setState(() => _tab = i),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: Space.m),
                      decoration: BoxDecoration(
                        color: selected
                            ? context.colors.primary
                                .withOpacity(context.isDark ? 0.24 : 0.12)
                            : BrandColor.transparent,
                        borderRadius: BorderRadius.circular(Radii.pill),
                        border: Border.all(
                          color: selected
                              ? context.colors.primary.withOpacity(0.35)
                              : context.extras.hairline,
                        ),
                      ),
                      child: Text(
                        _tabs[i],
                        style: context.texts.labelMedium?.copyWith(
                          color: selected
                              ? context.colors.primary
                              : context.colors.onSurfaceVariant,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: Space.s),
          Expanded(
            child: ListView(
              padding:
                  const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.xxl),
              children: <Widget>[
                ..._buildTab(s),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildTab(AppSettings s) {
    switch (_tab) {
      case 0:
        return <Widget>[
          _choice<String>(
            '字体',
            s.fontFamilyId,
            ReaderFonts.labels,
            (String v) => _set(SettingsKeys.fontFamily, v),
          ),
          _slider(
            '字号',
            s.fontSize,
            12,
            36,
            24,
            (double v) => _set(SettingsKeys.fontSize, v),
            valueLabel: s.fontSize.toStringAsFixed(0),
          ),
          _choice<int>(
            '字重',
            s.fontWeight,
            const <int, String>{300: '细', 400: '常规', 500: '中粗', 600: '粗'},
            (int v) => _set(SettingsKeys.fontWeight, v),
          ),
          _slider(
            '字距',
            s.letterSpacing,
            0,
            2,
            20,
            (double v) => _set(SettingsKeys.letterSpacing, v),
            valueLabel: s.letterSpacing.toStringAsFixed(1),
          ),
          _slider(
            '行距',
            s.lineHeight,
            1.0,
            2.5,
            30,
            (double v) => _set(SettingsKeys.lineHeight, v),
            valueLabel: s.lineHeight.toStringAsFixed(2),
          ),
          _slider(
            '段间距',
            s.paragraphSpacing,
            0,
            24,
            24,
            (double v) => _set(SettingsKeys.paragraphSpacing, v),
            valueLabel: s.paragraphSpacing.toStringAsFixed(0),
          ),
          _slider(
            '首行缩进',
            s.firstLineIndent,
            0,
            2,
            2,
            (double v) => _set(SettingsKeys.firstLineIndent, v),
            valueLabel: '${s.firstLineIndent.toStringAsFixed(0)} 字',
          ),
          _choice<String>(
            '对齐',
            s.justify ? ReaderAlign.justify : ReaderAlign.left,
            const <String, String>{
              ReaderAlign.left: '左对齐',
              ReaderAlign.justify: '两端对齐'
            },
            (String v) => _set(SettingsKeys.align, v),
          ),
          _margin(s),
        ];
      case 1:
        return <Widget>[
          _choice<String>(
            '阅读模式',
            s.readerMode,
            const <String, String>{
              ReaderModes.scroll: '上下滚动',
              ReaderModes.page: '左右翻页'
            },
            (String v) => _set(SettingsKeys.readerMode, v),
          ),
          if (!s.isScrollMode)
            _choice<String>(
              '翻页动画',
              s.pageAnimation,
              PageAnimations.labels,
              (String v) => _set(SettingsKeys.pageAnimation, v),
            ),
          _choice<String>(
            '点击区域',
            s.clickMap.id,
            ReaderClickMap.values.fold(
              <String, String>{},
              (Map<String, String> map, ReaderClickMap m) =>
                  map..[m.id] = m.label,
            ),
            (String v) => _set(SettingsKeys.clickMap, v),
          ),
          _switchRow('音量键翻页', s.volumeKeys,
              (bool v) => _set(SettingsKeys.volumeKeys, v)),
          _slider(
            '自动滚动速度',
            s.autoScrollSpeed,
            10,
            120,
            22,
            (double v) => _set(SettingsKeys.autoScrollSpeed, v),
            valueLabel: '${s.autoScrollSpeed.toStringAsFixed(0)} 字/分',
          ),
          _choice<int>(
            '睡眠定时',
            s.sleepTimerMinutes,
            const <int, String>{
              0: '关闭',
              15: '15 分',
              30: '30 分',
              60: '60 分',
              90: '90 分'
            },
            (int v) => _set(SettingsKeys.sleepTimerMinutes, v),
          ),
          _switchRow(
            '屏幕常亮',
            s.keepScreenOn,
            (bool v) => _set(SettingsKeys.keepScreenOn, v),
            subtitle: _isDesktop ? '桌面端由系统电源策略管理，此项仅在移动端生效' : '阅读时阻止屏幕自动关闭',
            enabled: !_isDesktop,
          ),
          _switchRow(
              '全屏阅读', s.immersive, (bool v) => _set(SettingsKeys.immersive, v),
              subtitle: '隐藏状态栏与导航栏'),
        ];
      case 2:
        return <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('纸张', style: context.texts.bodyLarge),
                const SizedBox(height: Space.s),
                PaperTonePicker(
                  selectedId: s.paper.id,
                  onSelected: (String id) => _set(SettingsKeys.paperId, id),
                ),
              ],
            ),
          ),
          _slider(
            '亮度',
            s.brightness,
            0.3,
            1.0,
            14,
            (double v) => _set(SettingsKeys.brightness, v),
            valueLabel: '${(s.brightness * 100).round()}%',
          ),
          _switchRow(
              '护眼模式', s.eyeCare, (bool v) => _set(SettingsKeys.eyeCare, v),
              subtitle: '降低色温，仅作用于阅读页'),
          if (s.eyeCare)
            _slider(
              '色温强度',
              s.eyeCareWarmth,
              0,
              1,
              10,
              (double v) => _set(SettingsKeys.eyeCareWarmth, v),
              valueLabel: '${(s.eyeCareWarmth * 100).round()}%',
            ),
          _slider(
            '菜单自动隐藏',
            s.menuAutoHide.inSeconds.toDouble(),
            1,
            30,
            29,
            (double v) => _set(SettingsKeys.menuAutoHideSeconds, v.round()),
            valueLabel: '${s.menuAutoHide.inSeconds} 秒',
          ),
        ];
      default:
        return <Widget>[
          _switchRow('自动加载下一章', s.autoLoadNext,
              (bool v) => _set(SettingsKeys.autoLoadNext, v)),
          _slider(
            '预加载章节数',
            s.preloadChapters.toDouble(),
            0,
            5,
            5,
            (double v) => _set(SettingsKeys.preloadChapters, v.round()),
            valueLabel: '${s.preloadChapters} 章',
          ),
          _switchRow('显示章节标题', s.showChapterTitle,
              (bool v) => _set(SettingsKeys.showChapterTitle, v)),
          _switchRow('显示卷标题', s.showVolumeTitle,
              (bool v) => _set(SettingsKeys.showVolumeTitle, v)),
          _switchRow('空章跳过', s.skipEmptyChapters,
              (bool v) => _set(SettingsKeys.skipEmptyChapters, v)),
          _choice<String>(
            '进度显示',
            s.progressDisplay,
            const <String, String>{
              'percent': '百分比',
              'page': '页码',
              'chapter': '章节',
              'none': '隐藏'
            },
            (String v) => _set(SettingsKeys.progressDisplay, v),
          ),
          _switchRow('退出确认', s.exitConfirm,
              (bool v) => _set(SettingsKeys.resignConfirm, v)),
        ];
    }
  }

  Widget _margin(AppSettings s) {
    return Column(
      children: <Widget>[
        _slider('上边距', s.marginTop, 8, 96, 22,
            (double v) => _set(SettingsKeys.marginTop, v),
            valueLabel: s.marginTop.toStringAsFixed(0)),
        _slider('下边距', s.marginBottom, 8, 96, 22,
            (double v) => _set(SettingsKeys.marginBottom, v),
            valueLabel: s.marginBottom.toStringAsFixed(0)),
        _slider('左边距', s.marginLeft, 8, 72, 16,
            (double v) => _set(SettingsKeys.marginLeft, v),
            valueLabel: s.marginLeft.toStringAsFixed(0)),
        _slider('右边距', s.marginRight, 8, 72, 16,
            (double v) => _set(SettingsKeys.marginRight, v),
            valueLabel: s.marginRight.toStringAsFixed(0)),
      ],
    );
  }

  Widget _choice<T>(String label, T value, Map<T, String> options,
      ValueChanged<T> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: context.texts.bodyMedium),
          const SizedBox(height: Space.s),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<T>(
              segments: options.entries
                  .map((MapEntry<T, String> e) => ButtonSegment<T>(
                      value: e.key, label: Text(e.value, maxLines: 1)))
                  .toList(),
              selected: <T>{value},
              showSelectedIcon: false,
              onSelectionChanged: (Set<T> sel) {
                if (sel.isNotEmpty) onChanged(sel.first);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    int? divisions,
    ValueChanged<double> onChanged, {
    String? valueLabel,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text(label, style: context.texts.bodyMedium)),
              Text(
                valueLabel ?? value.toStringAsFixed(0),
                style: context.texts.labelSmall
                    ?.copyWith(color: context.colors.primary),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  static bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  Widget _switchRow(String label, bool value, ValueChanged<bool> onChanged,
      {String? subtitle, bool enabled = true}) {
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: context.texts.bodyMedium),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle,
                style: context.texts.labelSmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
        value: value,
        onChanged: enabled ? onChanged : null,
      ),
    );
  }
}
