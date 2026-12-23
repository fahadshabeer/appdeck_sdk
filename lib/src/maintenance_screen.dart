import 'package:flutter/material.dart';

import 'appdeck.dart';

/// A ready maintenance screen in the app's own colors. The texts can be replaced, for example with translated ones.
class AppDeckMaintenanceScreen extends StatefulWidget {
  const AppDeckMaintenanceScreen({
    super.key,
    this.message = '',
    this.title = 'We\'ll be right back',
    this.fallback = 'We\'re making some improvements. Please try again in a few minutes.',
    this.button = 'Try again',
  });

  /// The message from the panel.
  final String message;
  final String title;

  /// Shown when the panel has no message.
  final String fallback;
  final String button;

  @override
  State<AppDeckMaintenanceScreen> createState() => _AppDeckMaintenanceScreenState();
}

class _AppDeckMaintenanceScreenState extends State<AppDeckMaintenanceScreen> {
  var _asking = false;

  Future<void> _again() async {
    setState(() => _asking = true);
    await AppDeck.refresh();
    if (mounted) setState(() => _asking = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(color: colors.primaryContainer, shape: BoxShape.circle),
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Icon(Icons.build_rounded, size: 44, color: colors.onPrimaryContainer),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(widget.title, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 12),
                  Text(
                    widget.message.isEmpty ? widget.fallback : widget.message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
                  ),
                  const SizedBox(height: 28),
                  FilledButton(
                    onPressed: _asking ? null : _again,
                    child: _asking
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(widget.button),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
