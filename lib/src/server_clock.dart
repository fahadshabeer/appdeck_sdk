/// The server's time. Phones with a wrong clock would otherwise make tokens the server calls too old.
class ServerClock {
  ServerClock({DateTime Function()? device}) : _device = device ?? DateTime.now;

  final DateTime Function() _device;
  Duration _ahead = Duration.zero;

  DateTime get now => _device().add(_ahead);

  int get seconds => now.millisecondsSinceEpoch ~/ 1000;

  void set(DateTime server) => _ahead = server.difference(_device());

  /// Learns from the `Date` line of an answer. Small differences are only travel time.
  void learn(String? httpDate) {
    final server = httpDate == null ? null : parseHttpDate(httpDate);
    if (server != null && server.difference(now).abs() > const Duration(seconds: 20)) set(server);
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// `Wed, 23 Dec 2026 17:11:49 GMT`
  static DateTime? parseHttpDate(String text) {
    final m = RegExp(r'(\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2})').firstMatch(text);
    final month = m == null ? -1 : _months.indexOf(m[2]!);
    if (month < 0) return null;
    return DateTime.utc(
      int.parse(m![3]!),
      month + 1,
      int.parse(m[1]!),
      int.parse(m[4]!),
      int.parse(m[5]!),
      int.parse(m[6]!),
    );
  }
}
