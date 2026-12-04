import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:clanger/clanger.dart';

ClangerRuntime _runtime({bool enabled = true, String? overrideKey}) {
  final runtime = ClangerRuntime(
    ClangerConfig(
      appKey: overrideKey ?? 'clg_demo',
      endpoint: 'http://localhost:8899',
      enabled: enabled,
      appName: 'Ayni',
      appVersion: '2.4.1',
    ),
  );
  ClangerRuntime.current = runtime;
  return runtime;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a sealed report only opens with its own key', () async {
    final manifest = {
      'schema': 1,
      'report': {'kind': 'Broken', 'note': 'The button does nothing'},
      'events': [
        {'t': 10, 'type': 'tap', 'hint': 'Send money'},
      ],
    };
    final sealed = await sealReport(manifest: manifest, png: null);
    expect(String.fromCharCodes(sealed.envelope.sublist(0, 4)), 'SQK1');
    expect(sealed.envelope.length, greaterThan(40));

    final clear = await openPayload(sealed.envelope, sealed.key);
    final length = ByteData.sublistView(clear).getUint32(0);
    final json = jsonDecode(utf8.decode(clear.sublist(4, 4 + length)));
    expect(json, manifest);

    var failed = false;
    try {
      await openPayload(
        sealed.envelope,
        Uint8List.fromList(List<int>.filled(32, 0)),
      );
    } catch (_) {
      failed = true;
    }
    expect(failed, isTrue, reason: 'a different key must not open it');
  });

  test('secrets never reach the report text', () {
    final redacted = redactText(
      'Authorization: Bearer abc.def.ghi password=hunter2 token:xyz',
    );
    expect(redacted, isNot(contains('hunter2')));
    expect(redacted, isNot(contains('abc.def.ghi')));
    final url = redactUrl(
      Uri.parse('https://api.test/v1/x?access_token=secret&page=2'),
    );
    expect(url, contains('[REDACTED]'));
    expect(url, isNot(contains('secret')));
    expect(url, contains('page=2'));
  });

  test('the link keeps the key after the #', () async {
    final sealed = await sealReport(manifest: {'schema': 1}, png: null);
    final link = buildReportLink(
      origin: 'http://localhost:8899',
      id: 'abc123',
      key: sealed.key,
    );
    expect(link, startsWith('http://localhost:8899/r/abc123#k='));
    expect(Uri.parse(link).fragment, isNotEmpty);
    expect(Uri.parse(link).query, isEmpty);
  });

  testWidgets('a tap is recorded with the text it touched', (tester) async {
    final runtime = _runtime();
    await tester.pumpWidget(
      ClangerScope(
        shake: false,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {},
                child: const Text('Send money'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Send money'));
    await tester.pump();

    final taps = runtime.log.events
        .where((event) => event.type == 'tap')
        .toList();
    expect(taps, isNotEmpty);
    expect(taps.last.data['hint'], 'Send money');
    expect(taps.last.data['y'], isA<double>());
    ClangerRuntime.current = null;
  });

  test('a report goes through the real server', () async {
    // flutter_test installs a client that answers every call with 400; this
    // test needs the real server, and a real app key from a workspace.
    HttpOverrides.global = null;
    final appKey = Platform.environment['CLANGER_TEST_KEY'];
    final runtime = _runtime(overrideKey: appKey);
    runtime.recordTap(
      position: const Offset(120, 640),
      screen: const Size(402, 874),
      hint: 'Confirm',
      route: '/send/review',
    );
    runtime.recordConsole('amount=1250');
    final manifest = runtime.manifest(
      kind: 'Something is broken',
      note: 'The transfer fails with 422',
      route: '/send/review',
    );

    HttpClient client = HttpClient();
    var up = true;
    try {
      await (await client.getUrl(
        Uri.parse('http://localhost:8899/api/plans'),
      )).close();
    } catch (_) {
      up = false;
    }
    if (!up) {
      markTestSkipped('server is not running on :8899');
      return;
    }
    if (appKey == null) {
      markTestSkipped('set CLANGER_TEST_KEY to an app key to upload');
      return;
    }

    final sealed = await sealReport(manifest: manifest, png: null);
    final id = await Uploader(runtime.config).upload(sealed);
    expect(id.length, 12);

    client = HttpClient();
    final response = await (await client.getUrl(
      Uri.parse('http://localhost:8899/api/reports/$id'),
    )).close();
    expect(response.statusCode, 200);
    final bytes = await response.fold<List<int>>(
      [],
      (all, chunk) => all..addAll(chunk),
    );
    expect(bytes.sublist(0, 4), [0x53, 0x51, 0x4b, 0x31]);

    final clear = await openPayload(Uint8List.fromList(bytes), sealed.key);
    final length = ByteData.sublistView(clear).getUint32(0);
    final back =
        jsonDecode(utf8.decode(clear.sublist(4, 4 + length)))
            as Map<String, Object?>;
    expect((back['report']! as Map)['note'], 'The transfer fails with 422');
    expect((back['events']! as List).length, 2);
    ClangerRuntime.current = null;
  });
}
