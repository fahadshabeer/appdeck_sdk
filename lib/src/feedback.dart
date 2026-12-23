import 'api.dart';
import 'exception.dart';

enum FeedbackType { problem, feature, question, rating }

/// A message of the user, with the team's answers.
class FeedbackEntry {
  const FeedbackEntry({
    required this.id,
    required this.type,
    required this.message,
    required this.createdAt,
    required this.messages,
    this.rating,
  });

  factory FeedbackEntry.fromJson(Map<String, Object?> j) => FeedbackEntry(
    id: j['id']! as String,
    type: FeedbackType.values.asNameMap()[j['type']] ?? FeedbackType.question,
    message: j['message'] as String? ?? '',
    rating: (j['rating'] as num?)?.toInt(),
    createdAt: DateTime.parse(j['created_at']! as String),
    messages: [
      for (final m in j['messages'] as List? ?? const []) FeedbackMessage.fromJson((m as Map).cast<String, Object?>()),
    ],
  );

  final String id;
  final FeedbackType type;
  final String message;

  /// 1 to 5, only for [FeedbackType.rating].
  final int? rating;
  final DateTime createdAt;

  /// What was written after [message], oldest first.
  final List<FeedbackMessage> messages;

  bool get isAnswered => messages.any((m) => m.fromTeam);
}

class FeedbackMessage {
  const FeedbackMessage({required this.at, required this.text, required this.fromTeam});

  factory FeedbackMessage.fromJson(Map<String, Object?> j) => FeedbackMessage(
    at: DateTime.parse(j['at']! as String),
    text: j['text'] as String? ?? '',
    fromTeam: j['from'] == 'team',
  );

  final DateTime at;
  final String text;
  final bool fromTeam;
}

/// Messages from users to the panel. The phone, version and last failed requests are added by the server.
///
/// Every method throws an [AppDeckException] with a message that can be shown.
class AppDeckFeedback {
  AppDeckApi? _api;

  /// Sends a message and answers with its id. A rating needs [rating], every other type needs [message].
  /// With an [email] the team's answer is also sent there.
  Future<String> send({required FeedbackType type, String message = '', int? rating, String email = ''}) async {
    final answer = await _use.send('POST', '/v1/feedback', {
      'type': type.name,
      'message': message,
      'rating': ?rating,
      'email': email,
    });
    return answer['id']! as String;
  }

  Future<String> rate(int stars, {String message = ''}) =>
      send(type: FeedbackType.rating, rating: stars, message: message);

  /// Adds to an earlier message.
  Future<void> reply(String id, String message) =>
      _use.send('POST', '/v1/feedback/${Uri.encodeComponent(id)}', {'message': message});

  /// Everything this phone has sent, newest first, with the team's answers.
  Future<List<FeedbackEntry>> list() async {
    final answer = await _use.send('GET', '/v1/feedback');
    return [
      for (final f in answer['items'] as List? ?? const []) FeedbackEntry.fromJson((f as Map).cast<String, Object?>()),
    ];
  }

  AppDeckApi get _use => _api ?? (throw const AppDeckException.unavailable());
}

/// Only for the SDK itself.
extension FeedbackInternals on AppDeckFeedback {
  void attach(AppDeckApi? api) => _api = api;
}
