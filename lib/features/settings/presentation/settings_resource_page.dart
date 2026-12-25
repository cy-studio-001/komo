import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/book.dart';
import '../../../shared/widgets/settings_section.dart';
import '../../source/data/cover_service.dart';
import '../domain/app_settings.dart';
import '../domain/settings_keys.dart';
import 'settings_controller.dart';
import 'settings_page.dart';

class SettingsResourcePage extends ConsumerWidget {
  const SettingsResourcePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings s = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    void set(String key, Object? value) => notifier.set(key, value);

    return SettingsScaffold(
      title: '资源加载',
      actions: <Widget>[
        TextButton(
          onPressed: () => notifier.resetSection(SettingsSections.resource),
          child: const Text('恢复默认'),
        ),
      ],
      children: <Widget>[
        SettingsSection(
          title: '章节缓存',
          description: '书源书的正文会缓存在本地，离线也可继续阅读已缓存章节。',
          children: <Widget>[
            SettingsChoiceTile<String>(
              title: '缓存策略',
              options: const <String, String>{
                'current': '仅当前章',
                'around': '前后 N 章',
                'all': '全本缓存',
              },
              value: s.cacheStrategy,
              onChanged: (String v) => set(SettingsKeys.cacheStrategy, v),
            ),
            SettingsSliderTile(
              title: '缓存上限',
              value: s.cacheLimitMb.toDouble(),
              min: 32,
              max: 1024,
              divisions: 31,
              label: '${s.cacheLimitMb} MB',
              onChanged: (double v) =>
                  set(SettingsKeys.cacheLimitMb, v.round()),
            ),
            SettingsValueTile(
              title: '清理章节缓存',
              subtitle: '仅删除缓存正文，不影响书架与进度',
              value: '',
              onTap: () async {
                await ref.read(chapterCacheRepositoryProvider).clear();
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('章节缓存已清理')));
                }
              },
            ),
          ],
        ),
        SettingsSection(
          title: '网络请求',
          children: <Widget>[
            SettingsSliderTile(
              title: '请求超时',
              value: s.networkTimeout.toDouble(),
              min: 5,
              max: 60,
              divisions: 11,
              label: '${s.networkTimeout} 秒',
              onChanged: (double v) =>
                  set(SettingsKeys.networkTimeout, v.round()),
            ),
            SettingsSliderTile(
              title: '书源搜索超时',
              value: s.searchTimeout.toDouble(),
              min: 5,
              max: 60,
              divisions: 11,
              label: '${s.searchTimeout} 秒',
              onChanged: (double v) =>
                  set(SettingsKeys.searchTimeout, v.round()),
            ),
            SettingsSliderTile(
              title: '重试次数',
              value: s.retryCount.toDouble(),
              min: 0,
              max: 5,
              divisions: 5,
              label: '${s.retryCount} 次',
              onChanged: (double v) => set(SettingsKeys.retryCount, v.round()),
            ),
            SettingsSliderTile(
              title: '并发请求数',
              value: s.concurrency.toDouble(),
              min: 1,
              max: 4,
              divisions: 3,
              label: '${s.concurrency}',
              onChanged: (double v) => set(SettingsKeys.concurrency, v.round()),
            ),
            SettingsSliderTile(
              title: '请求间隔',
              value: s.requestInterval.toDouble(),
              min: 0,
              max: 3000,
              divisions: 30,
              label: '${s.requestInterval} ms',
              onChanged: (double v) =>
                  set(SettingsKeys.requestInterval, v.round()),
            ),
          ],
        ),
        SettingsSection(
          title: '图片与预加载',
          children: <Widget>[
            SettingsSwitchTile(
              title: '加载正文图片',
              value: s.imageEnabled,
              onChanged: (bool v) => set(SettingsKeys.imageEnabled, v),
            ),
            SettingsSliderTile(
              title: '图片超时',
              value: s.imageTimeout.toDouble(),
              min: 5,
              max: 60,
              divisions: 11,
              label: '${s.imageTimeout} 秒',
              onChanged: (double v) =>
                  set(SettingsKeys.imageTimeout, v.round()),
            ),
          ],
        ),
        SettingsSection(
          title: '当前占用',
          children: <Widget>[
            FutureBuilder<int>(
              future: ref.read(chapterCacheRepositoryProvider).totalBytes(),
              builder: (BuildContext context, AsyncSnapshot<int> snapshot) =>
                  SettingsValueTile(
                title: '章节缓存占用',
                value: snapshot.hasData ? formatBytes(snapshot.data!) : '统计中…',
                onTap: () {},
              ),
            ),
            FutureBuilder<int>(
              future: ref.read(coverServiceProvider).cacheSize(),
              builder: (BuildContext context, AsyncSnapshot<int> snapshot) =>
                  SettingsValueTile(
                title: '封面缓存占用',
                value: snapshot.hasData ? formatBytes(snapshot.data!) : '统计中…',
                onTap: () {},
              ),
            ),
            SettingsValueTile(
              title: '清理未引用封面',
              subtitle: '只删除不再被任何书籍使用的封面文件',
              value: '',
              onTap: () async {
                final List<Book> books =
                    await ref.read(bookRepositoryProvider).all();
                final Set<String> keep = books
                    .map((Book b) => b.coverPath)
                    .whereType<String>()
                    .toSet();
                final int removed =
                    await ref.read(coverServiceProvider).clearUnused(keep);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('已清理 $removed 个封面文件')),
                  );
                }
              },
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.all(Space.l),
          child: Text(
            '并发数保持为 1 可降低被源站限流的概率；搜索超时与请求超时相互独立。',
            style: context.texts.labelSmall
                ?.copyWith(color: context.colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
