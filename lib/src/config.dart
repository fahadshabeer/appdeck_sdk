import 'dart:async';

import 'package:flutter/foundation.dart';

/// Remote config: the values published in the panel, chosen for this phone by its rules.
///
/// A value is looked up in this order: the server's, the last one saved on the phone, the app's own default.
/// Reading never waits and never throws. It tells its listeners when a value changed.
class AppDeckConfig extends ChangeNotifier {
  Map<String, Object?> _defaults = const {};
  Map<String, Object?> _values = const {};
  var _ready = Completer<void>();
  DateTime? _updatedAt;

  /// When the server last answered, on this or an earlier start.
  DateTime? get updatedAt => _updatedAt;

  /// Waits until the server answered or failed, but never longer than [timeout]. True means the values are fresh.
  Future<bool> ready({Duration timeout = const Duration(seconds: 3)}) async {
    await _ready.future.timeout(timeout, onTimeout: () {});
    return _fresh;
  }

  var _fresh = false;

  /// True once the server answered since the app started.
  bool get isFresh => _fresh;

  bool has(String key) => _values.containsKey(key) || _defaults.containsKey(key);

  bool getBool(String key, {bool or = false}) => _find<bool>(key) ?? or;

  String getString(String key, {String or = ''}) => _find<String>(key) ?? or;

  double getDouble(String key, {double or = 0}) => _find<num>(key)?.toDouble() ?? or;

  int getInt(String key, {int or = 0}) => _find<num>(key)?.round() ?? or;

  /// A JSON value: a map, a list or anything inside them.
  T? getJson<T>(String key) => _find<T>(key);

  Map<String, Object?> get all => Map.unmodifiable({..._defaults, ..._values});

  /// A value of the wrong type, like text where a number is expected, falls through to the default.
  T? _find<T>(String key) {
    final server = _values[key];
    if (server is T && server != null) return server;
    final own = _defaults[key];
    return own is T ? own : null;
  }
}

/// Only for the SDK itself.
extension ConfigInternals on AppDeckConfig {
  void setDefaults(Map<String, Object?> defaults) => _defaults = Map.of(defaults);

  void take(Map<String, Object?> values, {required DateTime at, required bool fresh}) {
    final changed = !_same(_values, values);
    _values = Map.of(values);
    _updatedAt = at;
    if (fresh) _fresh = true;
    if (changed) tell();
  }

  void settle() {
    if (!_ready.isCompleted) _ready.complete();
  }

  void clear() {
    _values = const {};
    _defaults = const {};
    _ready = Completer<void>();
    _updatedAt = null;
    _fresh = false;
  }

  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void tell() => notifyListeners();
}

bool _same(Object? a, Object? b) {
  if (a is Map && b is Map) return a.length == b.length && a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
  if (a is List && b is List) {
    return a.length == b.length && [for (var i = 0; i < a.length; i++) _same(a[i], b[i])].every((x) => x);
  }
  return a == b;
}
