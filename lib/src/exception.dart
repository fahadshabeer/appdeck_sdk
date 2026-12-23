/// Why AppDeck couldn't do something. [message] can be shown to the user.
class AppDeckException implements Exception {
  const AppDeckException(this.key, this.message, {this.statusCode});

  const AppDeckException.offline() : this('offline', 'No connection. Check the internet and try again.');

  const AppDeckException.unavailable() : this('unavailable', 'This isn\'t available on this device.');

  /// The server's short name for the reason, such as `app_paused`, or `offline`.
  final String key;
  final String message;

  /// Null when no answer came back.
  final int? statusCode;

  bool get isOffline => key == 'offline';

  /// Trying again by itself won't help: the app, its key or this phone was switched off in the panel.
  bool get isRefusal => const {'key_revoked', 'app_paused', 'phone_blocked'}.contains(key);

  /// The keys that mean the app's status changed, so it is worth asking for it again.
  static const statusKeys = {'maintenance', 'key_revoked', 'app_paused', 'phone_blocked'};

  @override
  String toString() => 'AppDeckException($key): $message';
}
