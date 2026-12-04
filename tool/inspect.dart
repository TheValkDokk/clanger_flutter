// Opens a report link the way the viewer does and writes what is inside, so
// the SDK and the browser cannot quietly disagree:
//
//   dart run tool/inspect.dart 'http://localhost:8899/r/<id>#k=<key>' /tmp/r
//
// Writes <out>.png and <out>.json.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clanger/src/envelope.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/inspect.dart <link> [out]');
    exitCode = 64;
    return;
  }
  final link = Uri.parse(args[0]);
  final out = args.length > 1 ? args[1] : '/tmp/clanger-report';
  final key = Uri.splitQueryString(link.fragment)['k'];
  if (key == null) {
    stderr.writeln('the link has no #k= key');
    exitCode = 64;
    return;
  }
  final bytes = base64Url.decode(key.padRight((key.length + 3) ~/ 4 * 4, '='));
  final origin = '${link.scheme}://${link.authority}';
  final id = link.pathSegments.last;

  final client = HttpClient();
  final response = await (await client.getUrl(
    Uri.parse('$origin/api/reports/$id'),
  )).close();
  if (response.statusCode != 200) {
    stderr.writeln('HTTP ${response.statusCode} for $id');
    exitCode = 1;
    return;
  }
  final envelope = Uint8List.fromList(
    await response.fold<List<int>>([], (all, chunk) => all..addAll(chunk)),
  );
  final clear = await openPayload(envelope, bytes);
  final length = ByteData.sublistView(clear).getUint32(0);
  final manifest = jsonDecode(utf8.decode(clear.sublist(4, 4 + length))) as Map;
  final png = clear.sublist(4 + length);

  File(
    '$out.json',
  ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(manifest));
  if (png.isNotEmpty) File('$out.png').writeAsBytesSync(png);
  stdout.writeln(
    'report $id: ${envelope.length} bytes, png ${png.length} bytes',
  );
  final events = (manifest['events'] as List?) ?? const [];
  final counts = <String, int>{};
  for (final event in events) {
    final type = (event as Map)['type'] as String? ?? '?';
    counts[type] = (counts[type] ?? 0) + 1;
  }
  stdout.writeln('events: $counts');
  final report = manifest['report'] as Map? ?? {};
  stdout.writeln('kind: ${report['kind']} · route: ${report['route']}');
  stdout.writeln('note: ${report['note']}');
  for (final event in events) {
    final map = event as Map;
    if (map['type'] == 'http') {
      stdout.writeln(
        '  ${map['method']} ${map['url']} -> ${map['status']} (${map['ms']} ms)',
      );
    } else if (map['type'] == 'tap') {
      stdout.writeln('  tap ${map['hint']} on ${map['route']}');
    } else if (map['type'] == 'console') {
      stdout.writeln('  log ${map['text']}');
    } else if (map['type'] == 'route') {
      stdout.writeln('  route ${map['route']}');
    }
  }
  client.close(force: true);
}
