import 'package:flutter/widgets.dart';

import 'appdeck.dart';
import 'status.dart';

typedef AppDeckStatusBuilder = Widget Function(BuildContext context, AppDeckStatus status);

/// Shows the app's own full screens for a needed update and for maintenance, as soon as the panel says so.
/// Put it in `MaterialApp.builder`. What the user was doing stays alive underneath.
class AppDeckGate extends StatelessWidget {
  const AppDeckGate({super.key, required this.child, required this.update, required this.maintenance, this.refused});

  final Widget child;
  final AppDeckStatusBuilder update;
  final AppDeckStatusBuilder maintenance;

  /// Shown when the app, its key or this phone was switched off. Without it the app goes on, and its requests are refused.
  final AppDeckStatusBuilder? refused;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppDeckStatus>(
    valueListenable: AppDeck.status,
    child: child,
    builder: (context, status, child) {
      final cover = status.maintenance != null
          ? maintenance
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
