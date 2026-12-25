import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/bookshelf/presentation/bookshelf_page.dart';
import '../features/library/presentation/book_edit_page.dart';
import '../features/library/presentation/library_detail_page.dart';
import '../features/library/presentation/library_page.dart';
import '../features/profile/presentation/profile_page.dart';
import '../features/reader/presentation/reader_page.dart';
import '../features/settings/presentation/about_page.dart';
import '../features/settings/presentation/settings_app_page.dart';
import '../features/settings/presentation/settings_reader_page.dart';
import '../features/settings/presentation/settings_resource_page.dart';
import '../features/settings/presentation/settings_theme_page.dart';
import '../features/settings/presentation/settings_page.dart';
import '../features/source/presentation/source_book_detail_page.dart';
import '../features/source/presentation/source_detail_page.dart';
import '../features/source/presentation/source_explore_page.dart';
import '../features/source/presentation/source_list_page.dart';
import '../features/source/presentation/source_search_page.dart';
import '../shared/widgets/states.dart';
import 'shell.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// 统一二级页转场：淡入 + 轻微上移（220ms easeOutCubic）。
CustomTransitionPage<void> fadeUpPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 160),
    transitionsBuilder: (BuildContext context, Animation<double> animation,
        Animation<double> secondaryAnimation, Widget child) {
      final CurvedAnimation curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.025),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

final Provider<GoRouter> routerProvider = Provider<GoRouter>((Ref ref) {
  final GoRouter router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/shelf',
    redirect: (BuildContext context, GoRouterState state) {
      if (state.uri.path == '/') return '/shelf';
      return null;
    },
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder: (BuildContext context, GoRouterState state,
                StatefulNavigationShell shell) =>
            AppShell(shell: shell),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/shelf',
                pageBuilder: (BuildContext context, GoRouterState state) =>
                    const NoTransitionPage<void>(child: BookshelfPage()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/library',
                pageBuilder: (BuildContext context, GoRouterState state) =>
                    const NoTransitionPage<void>(child: LibraryPage()),
                routes: <RouteBase>[
                  GoRoute(
                    path: ':libraryId',
                    pageBuilder: (BuildContext context, GoRouterState state) =>
                        fadeUpPage(
                      state,
                      LibraryDetailPage(
                        libraryId: state.pathParameters['libraryId']!,
                        openSettings:
                            state.uri.queryParameters['settings'] == '1',
                      ),
                    ),
                    routes: <RouteBase>[
                      GoRoute(
                        path: 'book/:bookId',
                        pageBuilder:
                            (BuildContext context, GoRouterState state) =>
                                fadeUpPage(
                          state,
                          BookEditPage(
                            libraryId: state.pathParameters['libraryId']!,
                            bookId: state.pathParameters['bookId']!,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/profile',
                pageBuilder: (BuildContext context, GoRouterState state) =>
                    const NoTransitionPage<void>(child: ProfilePage()),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/book/:bookId',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (BuildContext context, GoRouterState state) => fadeUpPage(
          state,
          ReaderPage(
            bookId: state.pathParameters['bookId']!,
            openToc: state.uri.queryParameters['toc'] == '1',
          ),
        ),
      ),
      GoRoute(
        path: '/settings',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (BuildContext context, GoRouterState state) =>
            fadeUpPage(state, const SettingsPage()),
        routes: <RouteBase>[
          GoRoute(
            path: 'reader',
            pageBuilder: (BuildContext context, GoRouterState state) =>
                fadeUpPage(state, const SettingsReaderPage()),
          ),
          GoRoute(
            path: 'resource',
            pageBuilder: (BuildContext context, GoRouterState state) =>
                fadeUpPage(state, const SettingsResourcePage()),
          ),
          GoRoute(
            path: 'app',
            pageBuilder: (BuildContext context, GoRouterState state) =>
                fadeUpPage(state, const SettingsAppPage()),
          ),
          GoRoute(
            path: 'theme',
            pageBuilder: (BuildContext context, GoRouterState state) =>
                fadeUpPage(state, const SettingsThemePage()),
          ),
          GoRoute(
            path: 'about',
            pageBuilder: (BuildContext context, GoRouterState state) =>
                fadeUpPage(state, const AboutPage()),
          ),
        ],
      ),
      GoRoute(
        path: '/sources',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (BuildContext context, GoRouterState state) =>
            fadeUpPage(state, const SourceListPage()),
        routes: <RouteBase>[
          GoRoute(
            path: 'search',
            pageBuilder: (BuildContext context, GoRouterState state) =>
                fadeUpPage(
              state,
              SourceSearchPage(
                initialKeyword: state.uri.queryParameters['q'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: 'explore',
            pageBuilder: (BuildContext context, GoRouterState state) =>
                fadeUpPage(
              state,
              SourceExplorePage(
                initialSourceUrl: state.uri.queryParameters['source'],
              ),
            ),
          ),
          GoRoute(
            path: 'detail',
            pageBuilder: (BuildContext context, GoRouterState state) =>
                fadeUpPage(
              state,
              SourceDetailPage(
                sourceUrl: state.uri.queryParameters['url'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: 'book',
            pageBuilder: (BuildContext context, GoRouterState state) {
              final Map<String, String> q = state.uri.queryParameters;
              return fadeUpPage(
                state,
                SourceBookDetailPage(
                  sourceUrl: q['source'] ?? '',
                  bookUrl: q['book'] ?? '',
                  title: q['title'] ?? '',
                  author: q['author'] ?? '',
                  coverUrl: q['cover'] ?? '',
                  intro: q['intro'] ?? '',
                  lastChapter: q['last'] ?? '',
                ),
              );
            },
          ),
        ],
      ),
    ],
    errorBuilder: (BuildContext context, GoRouterState state) => Scaffold(
      body: EmptyState(
        icon: Icons.link_off_rounded,
        title: '页面不存在',
        message: state.uri.toString(),
        actionLabel: '回到书架',
        onAction: () => context.go('/shelf'),
      ),
    ),
  );
  ref.onDispose(router.dispose);
  return router;
});
