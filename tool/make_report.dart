// Sends a report from the command line, the way the SDK does, so the backend
// can be exercised without a phone:
//
//   dart run tool/make_report.dart --key clg_… --note "The confirm button 422s" \
//     [--png screenshot.png] [--endpoint https://clanger.appdex.co]
//
// Prints the report link, and whether the server kept an escrow copy.

import 'dart:convert';
import 'dart:io';

import 'package:clanger/src/envelope.dart';
import 'package:clanger/src/escrow.dart';

Future<void> main(List<String> args) async {
  final options = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    if (!args[i].startsWith('--')) continue;
    final eq = args[i].indexOf('=');
    if (eq > 0) {
      options[args[i].substring(2, eq)] = args[i].substring(eq + 1);
    } else if (i + 1 < args.length) {
      options[args[i].substring(2)] = args[++i];
    }
  }
  final endpoint = (options['endpoint'] ?? 'http://localhost:8899')
      .replaceAll(RegExp(r'/$'), '');
  final key = options['key'];
  if (key == null || key.isEmpty) {
    stderr.writeln('pass --key clg_… (create an app in the dashboard)');
    exitCode = 64;
    return;
  }
  final note = options['note'] ?? 'Confirm does nothing on the review screen';
  // The landing page shows a real sealed report, so this tool has to be able to
  // carry a real screenshot rather than only the event log.
  final shotPath = options['png'];
  final shot = shotPath == null ? null : await File(shotPath).readAsBytes();
  final manifest = <String, Object?>{
    'schema': 1,
    'createdAt': DateTime.now().toUtc().toIso8601String(),
    'app': {
      'name': options['app'] ?? 'Vela',
      'version': '2.4.1',
      'build': '312',
      'commit': 'b8c83dd',
    },
    'device': {
      'platform': 'ios',
      'osVersion': 'Version 26.4 (Build 23E244)',
      'locale': 'en-US',
      'screen': {'width': 402, 'height': 874, 'pixelRatio': 3},
      'textScale': 1,
    },
    'report': {'kind': 'Something is broken', 'note': note, 'route': '/send/review'},
    'context': {'env': 'staging'},
    'events': [
      {'t': 0, 'type': 'route', 'route': '/send/review'},
      {'t': 900, 'type': 'tap', 'hint': 'Confirm', 'route': '/send/review'},
      {
        't': 1400,
        'type': 'http',
        'method': 'POST',
        'url': '$endpoint/v1/transfers',
        'status': 422,
        'ms': 492,
        'reqBytes': 84,
        'resBytes': 132,
      },
      {'t': 1500, 'type': 'console', 'text': '[api] POST /v1/transfers -> 422'},
    ],
  };
  final sealed = await sealReport(manifest: manifest, png: shot);
  final escrow = await Escrow.sealKey(endpoint: endpoint, key: sealed.key);

  final client = HttpClient();
  try {
    final request = await client.postUrl(Uri.parse('$endpoint/api/reports'));
    request.headers.contentType = ContentType('application', 'octet-stream');
    request.headers.set('x-clanger-key', key);
    if (escrow != null) request.headers.set('x-clanger-escrow', escrow);
    request.add(sealed.envelope);
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 201) {
      stderr.writeln('HTTP ${response.statusCode}: $body');
      exitCode = 1;
      return;
    }
    final json = jsonDecode(body) as Map<String, Object?>;
    final id = json['id'] as String;
    final link = buildReportLink(origin: endpoint, id: id, key: sealed.key);
    stdout.writeln('report ${(sealed.envelope.length / 1024).toStringAsFixed(0)} KB'
        ' · escrow ${escrow == null ? 'off' : 'on'}'
        ' · remaining ${json['remaining']}');
    stdout.writeln(link);
  } finally {
    client.close(force: true);
  }
}
