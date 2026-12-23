import 'package:flutter/foundation.dart';

import 'exception.dart';

/// What the panel says about this app version right now.
@immutable
class AppDeckStatus {
  const AppDeckStatus({this.updateRequired = false, this.minVersion, this.maintenance, this.refusal});

  /// This version is older than the lowest one allowed in the panel.
  final bool updateRequired;
  final String? minVersion;

  /// The message to show while maintenance is on, else null. Empty when the panel has no message:
  /// then the app shows its own text.
  final String? maintenance;

  bool get inMaintenance => maintenance != null;

  /// The app, its key or this phone was switched off in the panel, else null.
  final AppDeckException? refusal;

  bool get isFine => !updateRequired && maintenance == null && refusal == null;

  @override
  bool operator ==(Object other) =>
      other is AppDeckStatus &&
      other.updateRequired == updateRequired &&
      other.minVersion == minVersion &&
      other.maintenance == maintenance &&
      other.refusal?.key == refusal?.key;

  @override
  int get hashCode => Object.hash(updateRequired, minVersion, maintenance, refusal?.key);
}
