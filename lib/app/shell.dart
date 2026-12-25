import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import '../shared/widgets/panel_surface.dart';

/// 跨端导航壳：窄屏底部栏、宽屏侧栏；根页面用 IndexedStack 保持状态。
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  void _go(int index) => shell.goBranch(
        index,
        initialLocation: index == shell.currentIndex,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool compact = MediaQuery.sizeOf(context).width < Space.breakpoint;
    final Widget body = shell;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            _go(0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            _go(1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            _go(2),
      },
      child: compact ? _compact(context, body) : _wide(context, body),
    );
  }

  Widget _compact(BuildContext context, Widget body) {
    return Scaffold(
      extendBody: true,
      body: ShellBackdrop(child: body),
      bottomNavigationBar: PanelSurface(
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(Radii.xl)),
        fill: context.extras.chromeFill,
        border: false,
        padding: EdgeInsets.zero,
        child: SafeArea(
          top: false,
          child: NavigationBar(
            selectedIndex: shell.currentIndex,
            onDestinationSelected: _go,
            destinations: const <NavigationDestination>[
              NavigationDestination(
                icon: Icon(Icons.auto_stories_outlined),
                selectedIcon: Icon(Icons.auto_stories_rounded),
                label: '书架',
              ),
              NavigationDestination(
                icon: Icon(Icons.folder_copy_outlined),
                selectedIcon: Icon(Icons.folder_copy_rounded),
                label: '书库',
              ),
              NavigationDestination(
                icon: Icon(Icons.person_outline_rounded),
                selectedIcon: Icon(Icons.person_rounded),
                label: '个人',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wide(BuildContext context, Widget body) {
    final double width = MediaQuery.sizeOf(context).width;
    final bool extended = width >= 900;
    return Scaffold(
      body: Row(
        children: <Widget>[
          PanelSurface(
            borderRadius: BorderRadius.zero,
            fill: context.extras.chromeFill,
            border: false,
            child: NavigationRail(
              extended: extended,
              minExtendedWidth: 176,
              selectedIndex: shell.currentIndex,
              onDestinationSelected: _go,
              labelType: extended
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.l),
                child: extended
                    ? Padding(
                        padding: const EdgeInsets.only(left: Space.s),
                        child: Row(
                          children: <Widget>[
                            _logo(context),
                            const SizedBox(width: Space.s),
                            Text(
                              'KOMO',
                              style: context.texts.titleSmall?.copyWith(
                                letterSpacing: 1.2,
                                color: context.extras.accent,
                              ),
                            ),
                          ],
                        ),
                      )
                    : _logo(context),
              ),
              destinations: const <NavigationRailDestination>[
                NavigationRailDestination(
                  icon: Icon(Icons.auto_stories_outlined),
                  selectedIcon: Icon(Icons.auto_stories_rounded),
                  label: Text('书架'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.folder_copy_outlined),
                  selectedIcon: Icon(Icons.folder_copy_rounded),
                  label: Text('书库'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.person_outline_rounded),
                  selectedIcon: Icon(Icons.person_rounded),
                  label: Text('个人'),
                ),
              ],
            ),
          ),
          VerticalDivider(width: 1, color: context.extras.hairline),
          Expanded(child: ShellBackdrop(child: body)),
        ],
      ),
    );
  }

  Widget _logo(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(context.extras.controlRadius),
      child: Image.asset(
        'assets/brand/icon.png',
        width: 30,
        height: 30,
        fit: BoxFit.cover,
        semanticLabel: 'KOMO',
      ),
    );
  }
}
