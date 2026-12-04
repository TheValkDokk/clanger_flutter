import 'dart:collection';

/// One thing that happened in the app, kept for the next report.
class ClangerEvent {
  ClangerEvent(this.type, this.data, this.tMs);

  /// `tap`, `console`, `http`, `route`, `error`, `context`.
  final String type;
  final Map<String, Object?> data;

  /// Milliseconds since the SDK started, in this session.
  final int tMs;

  Map<String, Object?> toJson() => {'t': tMs, 'type': type, ...data};
}

/// The last [capacity] events of the current session, oldest first.
class EventLog {
  EventLog({this.capacity = 300});

  final int capacity;
  final ListQueue<ClangerEvent> _events = ListQueue<ClangerEvent>();

  int _startedAt = DateTime.now().microsecondsSinceEpoch;

  List<ClangerEvent> get events => List.unmodifiable(_events);

  /// Milliseconds since the log was reset, which is the report's time origin.
  int get nowMs => (DateTime.now().microsecondsSinceEpoch - _startedAt) ~/ 1000;

  void add(String type, Map<String, Object?> data) {
    _events.addLast(ClangerEvent(type, data, nowMs));
    while (_events.length > capacity) {
      _events.removeFirst();
    }
  }

  void clear() {
    _events.clear();
    _startedAt = DateTime.now().microsecondsSinceEpoch;
  }
}

/// Longest string kept for one console line or tap hint.
const int maxTextLength = 500;

String clipText(String value, [int max = maxTextLength]) =>
    value.length <= max ? value : '${value.substring(0, max)}…';

const String redacted = '[REDACTED]';

final RegExp _headerSecret = RegExp(
  r'\b(authorization|bearer|cookie|set-cookie)\b\s*[:=]?\s*(bearer\s+)?([^\s,;]+)',
  caseSensitive: false,
);
final RegExp _pairSecret = RegExp(
  r'("?)(password|passwd|pwd|token|secret|api[_-]?key|access[_-]?token|refresh[_-]?token|session[_-]?id|otp|pin)("?\s*[:=]\s*)("?)([^"&\s,;}]+)',
  caseSensitive: false,
);

/// Replaces anything that looks like a credential. Used on URLs, console
/// output and anything the app hands over as context.
String redactText(String input) {
  var out = input.replaceAllMapped(
    _pairSecret,
    (m) => '${m[1]}${m[2]}${m[3]}${m[4]}$redacted',
  );
  out = out.replaceAllMapped(
    _headerSecret,
    (m) => '${m[1]}: ${m[2] ?? ''}$redacted',
  );
  return out;
}

const Set<String> _sensitiveKeys = {
  'password',
  'passwd',
  'pwd',
  'token',
  'secret',
  'api_key',
  'apikey',
  'access_token',
  'refresh_token',
  'session_id',
  'otp',
  'pin',
  'key',
  'sig',
  'signature',
};

bool _sensitiveKey(String key) => _sensitiveKeys.contains(key.toLowerCase());

/// A URL with the values of sensitive query parameters covered.
String redactUrl(Uri url) {
  if (url.query.isEmpty) return clipText(redactText(url.toString()));
  final pairs = <String>[];
  url.queryParametersAll.forEach((key, values) {
    for (final value in values) {
      pairs.add(
        '${Uri.encodeQueryComponent(key)}=${_sensitiveKey(key) ? redacted : Uri.encodeQueryComponent(value)}',
      );
    }
  });
  final base = '${url.scheme}://${url.authority}${url.path}';
  return clipText('$base?${pairs.join('&')}');
}
