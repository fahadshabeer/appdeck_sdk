import 'package:flutter/widgets.dart';

import 'appdeck.dart';
import 'maintenance_screen.dart';
import 'status.dart';

typedef AppDeckStatusBuilder = Widget Function(BuildContext context, AppDeckStatus status);

/// Covers the app during maintenance and for a needed update, as soon as the panel says so, and goes away by itself.
/// Put it in `MaterialApp.builder`. What the user was doing stays alive underneath.
class AppDeckGate extends StatelessWidget {
  const AppDeckGate({super.key, required this.child, this.maintenance, this.update, this.refused});

  final Widget child;

  /// The app's own maintenance screen. Without it [AppDeckMaintenanceScreen] is shown.
  final AppDeckStatusBuilder? maintenance;

  /// The app's own screen for a needed update. Without it the app goes on and handles [AppDeck.status] itself.
  final AppDeckStatusBuilder? update;

  /// Shown when the app, its key or this phone was switched off. Without it the app goes on, and its requests are refused.
  final AppDeckStatusBuilder? refused;

  static Widget _maintenance(BuildContext _, AppDeckStatus status) =>
      AppDeckMaintenanceScreen(message: status.maintenance ?? '');

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppDeckStatus>(
    valueListenable: AppDeck.status,
    child: child,
    builder: (context, status, child) {
      final cover = status.inMaintenance
          ? maintenance ?? _maintenance
          : status.updateRequired
          ? update
          : status.refusal != null
          ? refused
          : null;
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(excluding: cover != null, child: child!),
          if (cover != null) Positioned.fill(child: BlockSemantics(child: cover(context, status))),
        ],
      );
    },
  );
}
