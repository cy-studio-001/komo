import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/app_info.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/settings_section.dart';
import '../domain/settings_keys.dart';
import 'settings_controller.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Space.xxl),
        children: <Widget>[
          SettingsSection(
            title: '阅读',
            children: <Widget>[
              SettingsValueTile(
                title: '阅读设置',
                subtitle: '排版 · 翻页与交互 · 显示 · 章节',
                value: '',
                onTap: () => context.push('/settings/reader'),
              ),
            ],
          ),
          SettingsSection(
            title: '资源与网络',
            children: <Widget>[
              SettingsValueTile(
                title: '资源加载',
                subtitle: '缓存策略 · 超时 · 并发 · 预加载',
                value: '',
                onTap: () => context.push('/settings/resource'),
              ),
            ],
          ),
          SettingsSection(
            title: '软件',
            children: <Widget>[
              SettingsValueTile(
                title: '软件设置',
                subtitle: '启动页 · 书架布局 · 备份恢复 · 缓存 · 日志',
                value: '',
                onTap: () => context.push('/settings/app'),
              ),
            ],
          ),
          SettingsSection(
            title: '外观',
            children: <Widget>[
              SettingsValueTile(
                title: '主题设置',
                subtitle: '色调 · 自动时间区间 · 纸张 · 品牌色',
                value: '',
                onTap: () => context.push('/settings/theme'),
              ),
            ],
          ),
          SettingsSection(
            title: '关于',
            children: <Widget>[
              SettingsValueTile(
                title: '关于 KOMO',
                subtitle: '版本 · 开源许可 · 扣墨说明',
                value: kAppVersion,
                onTap: () => context.push('/settings/about'),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.xl, Space.l, 0),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () =>
                        _reset(context, ref, SettingsSections.reader, '阅读设置'),
                    child: const Text('恢复阅读默认'),
                  ),
                ),
                const SizedBox(width: Space.m),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _resetAll(context, ref),
                    child: const Text('恢复全部默认'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _reset(
    BuildContext context,
    WidgetRef ref,
    String prefix,
    String label,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('恢复$label默认值'),
        content: const Text('只影响该分区的设置项，书库与阅读进度不受影响。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('恢复')),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(settingsProvider.notifier).resetSection(prefix);
    }
  }

  Future<void> _resetAll(BuildContext context, WidgetRef ref) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('恢复全部默认设置'),
        content: const Text('所有设置项将回到默认值，书库、书源与阅读进度不受影响。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('恢复')),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(settingsProvider.notifier).resetAll();
    }
  }
}

/// 各设置分区共用的页面骨架，保证一致的节奏与留白。
class SettingsScaffold extends StatelessWidget {
  const SettingsScaffold({
    super.key,
    required this.title,
    required this.children,
    this.actions,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Space.xxl),
        children: children,
      ),
    );
  }
}
