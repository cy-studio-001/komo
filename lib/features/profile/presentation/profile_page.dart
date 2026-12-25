import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/reading_progress.dart';
import '../../../shared/widgets/book_cover.dart';
import '../../../shared/widgets/panel_surface.dart';
import '../../../shared/widgets/states.dart';

final FutureProvider<ReadingStats> readingStatsProvider =
    FutureProvider<ReadingStats>((Ref ref) async {
  ref.watch(bookDataVersionProvider);
  return ref.watch(sessionRepositoryProvider).stats();
});

final FutureProvider<List<MapEntry<String, int>>> weeklyReadingProvider =
    FutureProvider<List<MapEntry<String, int>>>((Ref ref) async {
  ref.watch(bookDataVersionProvider);
  return ref.watch(sessionRepositoryProvider).lastDays(7);
});

final FutureProvider<List<Book>> recentBooksProvider =
    FutureProvider<List<Book>>((Ref ref) async {
  ref.watch(bookDataVersionProvider);
  return ref.watch(bookRepositoryProvider).recentlyRead(limit: 4);
});

/// 全书架书籍快照：统计在读/完本数量（不受书架页筛选影响）。
final FutureProvider<List<Book>> shelfAllBooksProvider =
    FutureProvider<List<Book>>((Ref ref) async {
  ref.watch(bookDataVersionProvider);
  return ref.watch(bookRepositoryProvider).all(onlyShelved: true);
});

class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(readingStatsProvider);
      ref.invalidate(weeklyReadingProvider);
      ref.invalidate(recentBooksProvider);
      ref.invalidate(shelfAllBooksProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ReadingStats stats =
        ref.watch(readingStatsProvider).valueOrNull ?? const ReadingStats();
    final List<MapEntry<String, int>> week =
        ref.watch(weeklyReadingProvider).valueOrNull ??
            const <MapEntry<String, int>>[];
    final List<Book> recent =
        ref.watch(recentBooksProvider).valueOrNull ?? const <Book>[];
    final List<Book> shelf =
        ref.watch(shelfAllBooksProvider).valueOrNull ?? const <Book>[];
    final int readingCount =
        shelf.where((Book b) => b.percent > 0 && b.percent < 1).length;
    final int finishedCount =
        shelf.where((Book b) => b.percent >= 0.999).length;
    final AsyncValue<List<KomoBookSourceCount>> sourcesAsync =
        ref.watch(sourceSummaryProvider);

    return Scaffold(
      backgroundColor: Color.alphaBlend(
        context.colors.primary.withOpacity(0.02),
        context.colors.surface,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: Space.xxl),
          children: <Widget>[
            const PageHeader(title: '个人', subtitle: '阅读统计与设置'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.l),
              child: _statsCard(context, stats, week,
                  readingCount: readingCount, finishedCount: finishedCount),
            ),
            if (recent.isNotEmpty) ...<Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    Space.xl, Space.xl, Space.l, Space.s),
                child: Text('最近阅读', style: context.texts.titleSmall),
              ),
              SizedBox(
                height: 152,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: Space.l),
                  itemCount: recent.length,
                  separatorBuilder: (_, __) => const SizedBox(width: Space.m),
                  itemBuilder: (BuildContext context, int i) {
                    final Book book = recent[i];
                    return MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => context.push('/book/${book.id}'),
                        child: SizedBox(
                          width: 84,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              BookCover(
                                title: book.title,
                                author: book.author,
                                path: book.coverPath,
                                width: 84,
                                radius: Radii.s,
                              ),
                              const SizedBox(height: Space.xs),
                              Text(
                                book.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.texts.labelSmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  Space.xl, Space.xl, Space.l, Space.s),
              child: Text('入口', style: context.texts.titleSmall),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.l),
              child: PanelSurface(
                padding: EdgeInsets.zero,
                borderRadius:
                    BorderRadius.circular(context.extras.surfaceRadius),
                child: Column(
                  children: <Widget>[
                    _entry(context, Icons.tune_rounded, '设置',
                        '阅读 · 外观 · 资源 · 软件', () => context.push('/settings')),
                    Divider(
                        height: 1,
                        indent: Space.l,
                        endIndent: Space.l,
                        color: context.extras.hairline),
                    _entry(
                      context,
                      Icons.hub_outlined,
                      '书源管理',
                      sourcesAsync.valueOrNull == null
                          ? '加载中'
                          : '已导入 ${sourcesAsync.valueOrNull!.first.count} 个书源',
                      () => context.push('/sources'),
                    ),
                    Divider(
                        height: 1,
                        indent: Space.l,
                        endIndent: Space.l,
                        color: context.extras.hairline),
                    _entry(context, Icons.backup_outlined, '备份与恢复',
                        '导出 / 导入 JSON', () => context.push('/settings/app')),
                    Divider(
                        height: 1,
                        indent: Space.l,
                        endIndent: Space.l,
                        color: context.extras.hairline),
                    _entry(context, Icons.cleaning_services_outlined, '缓存管理',
                        '查看占用与清理', () => context.push('/settings/resource')),
                    Divider(
                        height: 1,
                        indent: Space.l,
                        endIndent: Space.l,
                        color: context.extras.hairline),
                    _entry(context, Icons.info_outline_rounded, '关于',
                        '版本、许可与扣墨说明', () => context.push('/settings/about')),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(Space.l),
              child: Text(
                '阅读字数按本地解析字符数估算，不含书源预读内容。',
                style: context.texts.labelSmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statsCard(
    BuildContext context,
    ReadingStats stats,
    List<MapEntry<String, int>> week, {
    required int readingCount,
    required int finishedCount,
  }) {
    final int maxSeconds = week.isEmpty
        ? 1
        : week
            .map((MapEntry<String, int> e) => e.value)
            .reduce((int a, int b) => a > b ? a : b);
    return PanelSurface(
      padding: const EdgeInsets.all(Space.l),
      borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              _stat(context, formatReadingSpan(stats.todaySeconds), '今日阅读'),
              _divider(context),
              _stat(context, formatReadingSpan(stats.totalSeconds), '累计时长'),
              _divider(context),
              _stat(context, formatCount(stats.totalChars), '累计字数（估）'),
            ],
          ),
          const SizedBox(height: Space.l),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              for (int i = 0; i < 7; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Column(
                      children: <Widget>[
                        AnimatedContainer(
                          duration: Motion.state,
                          curve: Motion.curve,
                          height: 40 *
                              (i < week.length
                                  ? (week[i].value /
                                      (maxSeconds == 0 ? 1 : maxSeconds))
                                  : 0),
                          decoration: BoxDecoration(
                            color: context.extras.accent.withOpacity(
                              i == week.length - 1 ? 0.95 : 0.40,
                            ),
                            borderRadius: BorderRadius.circular(Radii.xs),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          i < week.length ? week[i].key.substring(5) : '--',
                          style: context.texts.labelSmall?.copyWith(
                            fontSize: 9,
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Space.s),
          Row(
            children: <Widget>[
              Icon(Icons.local_fire_department_outlined,
                  size: 15, color: context.extras.accent),
              const SizedBox(width: Space.xs),
              Expanded(
                child: Text(
                  '连续 ${stats.streak} 天 · 累计 ${stats.days} 天 · '
                  '在读 $readingCount 本 · 完本 $finishedCount 本',
                  style: context.texts.labelSmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String value, String label) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(value, style: context.texts.titleLarge),
          const SizedBox(height: Space.xxs),
          Text(
            label,
            style: context.texts.labelSmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider(BuildContext context) => Container(
        width: 1,
        height: 26,
        margin: const EdgeInsets.symmetric(horizontal: Space.s),
        color: context.extras.hairline,
      );

  Widget _entry(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: Space.l, vertical: Space.m + 2),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 19, color: context.colors.onSurfaceVariant),
            const SizedBox(width: Space.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: context.texts.bodyLarge),
                  Text(
                    subtitle,
                    style: context.texts.labelSmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 18, color: context.colors.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// 书源表的轻量投影，避免个人页依赖完整模型。
class KomoBookSourceCount {
  const KomoBookSourceCount(this.count, this.enabled);
  final int count;
  final int enabled;
}

final FutureProvider<List<KomoBookSourceCount>> sourceSummaryProvider =
    FutureProvider<List<KomoBookSourceCount>>((Ref ref) async {
  final sources = await ref.watch(sourceRepositoryProvider).all();
  return <KomoBookSourceCount>[
    KomoBookSourceCount(sources.length, sources.where((s) => s.enabled).length),
  ];
});
