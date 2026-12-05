import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'envelope.dart';
import 'events.dart';

/// Everything the SDK needs to know to run.
///
/// Only [appKey] is required. The endpoint is Clanger's own and is baked in;
/// the app's name, version and build number come from the host app's bundle
/// via `package_info_plus`, so an integrator cannot get them wrong, and cannot
/// ship a report that says "app" because they forgot to fill three strings in.
class ClangerConfig {
  const ClangerConfig({
    required this.appKey,
    this.endpoint = defaultEndpoint,
    this.enabled = false,
    this.appName = '',
    this.appVersion = '',
    this.appBuild = '',
    this.commit = '',
  });

  /// Where reports go. Fixed: this is the SDK's own service, not something a
  /// consumer points somewhere else. Overridable for tests and for the
  /// self-hosted case, but not part of the documented surface.
  static const defaultEndpoint = 'https://clanger.appdex.co';

  /// `clg_...`, checked by the server.
  final String appKey;

  /// Where reports go, e.g. `http://localhost:8080`.
  final String endpoint;

  /// False in production builds: no button, nothing recorded, nothing sent.
  final bool enabled;

  /// Read from the app bundle at runtime by [ClangerRuntime.resolveAppInfo].
  /// Empty until that runs, so a report made before it finishes still uploads —
  /// just without the version.
  final String appName;
  final String appVersion;
  final String appBuild;
  final String commit;

  /// A copy with the app identity filled in from the bundle. Everything else,
  /// including [appKey], is carried over untouched.
  ClangerConfig withAppInfo({
    required String name,
    required String version,
    required String build,
  }) {
    return ClangerConfig(
      appKey: appKey,
      endpoint: endpoint,
      enabled: enabled,
      appName: name,
      appVersion: version,
      appBuild: build,
      commit: commit,
    );
  }
}

/// The live session: the event ring, the report data and the uploader.
class ClangerRuntime {
  ClangerRuntime(this._config);

  static ClangerRuntime? current;

  ClangerConfig _config;

  /// The config, updated in place once the bundle's identity has been read.
  ClangerConfig get config => _config;

  final EventLog log = EventLog();

  /// Reads the host app's name, version and build from its own bundle so the
  /// integrator never supplies them.
  ///
  /// Runs after start and is allowed to fail: on a host where the plugin is
  /// unavailable this leaves the fields empty and reports still upload. A
  /// report that says "app" is a cosmetic loss; a report that never leaves the
  /// phone is a broken SDK.
  ///
  /// Callers that are about to build a manifest should await [appInfoReady]
  /// first. Resolution starts at launch but is asynchronous, so a report sent in
  /// the first frames would otherwise go out with an empty version and be
  /// indistinguishable from an app that supplied none.
  Future<void> resolveAppInfo() {
    return _appInfo ??= _readBundle();
  }

  Future<void>? _appInfo;

  /// Completes when the bundle read has finished, whether it succeeded or not.
  Future<void> get appInfoReady => resolveAppInfo();

  Future<void> _readBundle() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final name = info.appName.trim().isEmpty
          ? info.packageName.trim()
          : info.appName.trim();
      _config = _config.withAppInfo(
        name: name,
        version: info.version,
        build: info.buildNumber,
      );
    } catch (_) {
      // Nothing to report here: the reporter is the thing that reports. An
      // empty identity costs a line on the viewer; throwing would cost the
      // report, and the SDK's job is to get reports off the phone.
    }
  }

  /// App-provided context shown in the report (env, account, flags).
  final Map<String, String> context = <String, String>{};

  /// Bumped by [clearSession]; events from an older session never ship.
  int session = 1;

  /// True while the SDK itself is talking to the network.
  static bool internalCall = false;

  bool get enabled => config.enabled;

  void clearSession() {
    session++;
    log.clear();
    context.clear();
  }

  void setContext(String key, String value) => context[key] = value;

  void recordConsole(String line) {
    final text = line.trimRight();
    if (text.isEmpty) return;
    log.add('console', {'text': clipText(redactText(text))});
  }

  void recordRoute(String? name) {
    if (name == null || name.isEmpty) return;
    final events = log.events;
    if (events.isNotEmpty &&
        events.last.type == 'route' &&
        events.last.data['route'] == name) {
      return;
    }
    log.add('route', {'route': clipText(name, 200)});
  }

  void recordTap({
    required Offset position,
    required Size screen,
    String? hint,
    String? route,
    String? widget,
  }) {
    log.add('tap', {
      'x': screen.width == 0
          ? 0
          : double.parse((position.dx / screen.width).toStringAsFixed(4)),
      'y': screen.height == 0
          ? 0
          : double.parse((position.dy / screen.height).toStringAsFixed(4)),
      if (hint != null) 'hint': hint,
      if (widget != null) 'widget': widget,
      if (route != null) 'route': clipText(route, 200),
    });
  }

  void recordHttp({
    required String method,
    required Uri url,
    int? status,
    required Duration duration,
    int? reqBytes,
    int? resBytes,
    String? error,
  }) {
    log.add('http', {
      'method': method,
      'url': redactUrl(url),
      if (status != null) 'status': status,
      'ms': duration.inMilliseconds,
      if (reqBytes != null) 'reqBytes': reqBytes,
      if (resBytes != null) 'resBytes': resBytes,
      if (error != null) 'error': clipText(redactText(error), 300),
    });
  }

  void recordError(Object error, StackTrace? stack) {
    log.add('error', {
      'message': clipText(redactText(error.toString()), 600),
      if (stack != null)
        'stack': clipText(
          stack.toString().split('\n').take(8).join('\n'),
          1200,
        ),
    });
  }

  /// The JSON the viewer reads, minus the screenshot.
  Map<String, Object?> manifest({
    required String kind,
    required String note,
    required String? route,
  }) {
    final view = WidgetsBinding.instance.platformDispatcher.views.isEmpty
        ? null
        : WidgetsBinding.instance.platformDispatcher.views.first;
    final ratio = view?.devicePixelRatio ?? 1;
    final size = (view?.physicalSize ?? Size.zero) / ratio;
    final locale = WidgetsBinding.instance.platformDispatcher.locale;
    return {
      'schema': 1,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'app': {
        'name': config.appName,
        'version': config.appVersion,
        'build': config.appBuild,
        'commit': config.commit,
      },
      'device': {
        'platform': Platform.operatingSystem,
        'osVersion': Platform.operatingSystemVersion,
        'locale': locale.toLanguageTag(),
        'screen': {
          'width': double.parse(size.width.toStringAsFixed(1)),
          'height': double.parse(size.height.toStringAsFixed(1)),
          'pixelRatio': ratio,
        },
        'textScale': double.parse(
          (WidgetsBinding.instance.platformDispatcher.textScaleFactor)
              .toStringAsFixed(2),
        ),
      },
      'report': {'kind': kind, 'note': clipText(note, 4000), 'route': route},
      'context': Map<String, String>.from(context),
      'events': [for (final e in log.events) e.toJson()],
    };
  }
}

/// The server said no for a reason the tester can act on: a wrong app key, a
/// plan that ran out, a body that is too big.
class ReportRejected implements Exception {
  ReportRejected(this.status, this.code, this.message);

  factory ReportRejected.fromBody(int status, String body) {
    try {
      final json = jsonDecode(body) as Map<String, Object?>;
      return ReportRejected(
        status,
        (json['error'] as String?) ?? 'rejected',
        (json['message'] as String?) ?? 'The server refused the report.',
      );
    } catch (_) {
      return ReportRejected(
        status,
        'rejected',
        'The server refused the report ($status).',
      );
    }
  }

  final int status;
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Uploads a sealed report and returns its id, retrying when the network
/// blips. The body is opaque to the server.
class Uploader {
  Uploader(this.config);

  final ClangerConfig config;

  Future<String> upload(SealedReport report, {String? escrowKey}) async {
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(
          Duration(milliseconds: 400 * attempt * attempt),
        );
      }
      try {
        return await _post(report.envelope, escrowKey);
      } catch (e) {
        lastError = e;
        // A refused key or an exhausted plan will not fix itself.
        if (e is ReportRejected) rethrow;
      }
    }
    throw StateError('upload failed: $lastError');
  }

  Future<String> _post(List<int> bytes, String? escrowKey) async {
    ClangerRuntime.internalCall = true;
    final client = HttpClient();
    try {
      final uri = Uri.parse('${_base}/api/reports');
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType('application', 'octet-stream');
      request.headers.set('x-clanger-key', config.appKey);
      if (escrowKey != null) {
        request.headers.set('x-clanger-escrow', escrowKey);
      }
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw ReportRejected.fromBody(response.statusCode, body);
      }
      final json = jsonDecode(body) as Map<String, Object?>;
      return json['id']! as String;
    } finally {
      client.close(force: true);
      ClangerRuntime.internalCall = false;
    }
  }

  String get _base => config.endpoint.endsWith('/')
      ? config.endpoint.substring(0, config.endpoint.length - 1)
      : config.endpoint;
}
