import 'package:flutter/widgets.dart';

import 'appdeck.dart';

/// Counts screens by the names of their routes. Works with `Navigator`, `go_router` and `MaterialApp`.
class AppDeckObserver extends NavigatorObserver {
  AppDeckObserver({this.nameOf = firstPart});

  /// The screen's name in the panel, or null to leave it out.
  final String? Function(RouteSettings settings) nameOf;

  /// `/player/123` counts as `player`, so ids don't make thousands of screens.
  static String? firstPart(RouteSettings settings) {
    final name = settings.name;
    if (name == null) return null;
    if (name == '/') return 'home';
    return name.split('?').first.split('/').where((p) => p.isNotEmpty).firstOrNull;
  }

  void _count(Route<Object?>? route) {
    if (route is! PageRoute) return;
    final name = nameOf(route.settings);
    if (name != null) AppDeck.analytics.screen(name);
  }

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) => _count(route);

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) => _count(previousRoute);

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) => _count(newRoute);
}
