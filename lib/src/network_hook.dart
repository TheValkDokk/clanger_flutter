import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'runtime.dart';

/// Records every call made through `dart:io`'s `HttpClient` — which is what
/// `package:http` and Dio use underneath — without the app wrapping anything.
/// Installed in `HttpOverrides.global`, in front of whatever was there.
class ClangerHttpOverrides extends HttpOverrides {
  ClangerHttpOverrides(this.previous);

  final HttpOverrides? previous;

  static ClangerHttpOverrides? _installed;
  static int _depth = 0;
  static const int _maxDepth = 8;

  static void install() {
    final now = Zone.root.run(() => HttpOverrides.current);
    if (now != null && identical(now, _installed)) return;
    HttpOverrides.global = _installed = ClangerHttpOverrides(now);
  }

  static void uninstall() {
    final installed = _installed;
    _installed = null;
    if (installed == null) return;
    final now = Zone.root.run(() => HttpOverrides.current);
    if (identical(now, installed)) HttpOverrides.global = installed.previous;
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    if (_depth >= _maxDepth) return super.createHttpClient(context);
    final outermost = _depth == 0;
    final HttpClient inner;
    _depth++;
    try {
      inner =
          previous?.createHttpClient(context) ??
          super.createHttpClient(context);
    } finally {
      _depth--;
    }
    if (!outermost || inner is RecordingHttpClient) return inner;
    return RecordingHttpClient(inner);
  }

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      previous?.findProxyFromEnvironment(url, environment) ??
      super.findProxyFromEnvironment(url, environment);
}

/// A tap the reporter landed before this point is never inside a network call
/// the SDK made itself.
bool get _recording {
  final runtime = ClangerRuntime.current;
  return runtime != null && runtime.enabled && !ClangerRuntime.internalCall;
}

class RecordingHttpClient implements HttpClient {
  RecordingHttpClient(this.inner);

  final HttpClient inner;

  Future<HttpClientRequest> _watch(
    String method,
    Uri url,
    Future<HttpClientRequest> opened,
  ) {
    if (!_recording) return opened;
    final watch = Stopwatch()..start();
    return opened.then(
      (request) => RecordingRequest(request, method, url, watch),
      onError: (Object error, StackTrace stack) {
        ClangerRuntime.current?.recordHttp(
          method: method,
          url: url,
          duration: watch.elapsed,
          error: error.toString(),
        );
        return Future<HttpClientRequest>.error(error, stack);
      },
    );
  }

  static Uri _url(String host, int port, String path) =>
      Uri(scheme: 'http', host: host, port: port).resolve(path);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _watch(method, url, inner.openUrl(method, url));

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) => _watch(
    method,
    _url(host, port, path),
    inner.open(method, host, port, path),
  );

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _watch('GET', _url(host, port, path), inner.get(host, port, path));

  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      _watch('GET', url, inner.getUrl(url));

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      _watch('POST', _url(host, port, path), inner.post(host, port, path));

  @override
  Future<HttpClientRequest> postUrl(Uri url) =>
      _watch('POST', url, inner.postUrl(url));

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _watch('PUT', _url(host, port, path), inner.put(host, port, path));

  @override
  Future<HttpClientRequest> putUrl(Uri url) =>
      _watch('PUT', url, inner.putUrl(url));

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      _watch('DELETE', _url(host, port, path), inner.delete(host, port, path));

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) =>
      _watch('DELETE', url, inner.deleteUrl(url));

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      _watch('PATCH', _url(host, port, path), inner.patch(host, port, path));

  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _watch('PATCH', url, inner.patchUrl(url));

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      _watch('HEAD', _url(host, port, path), inner.head(host, port, path));

  @override
  Future<HttpClientRequest> headUrl(Uri url) =>
      _watch('HEAD', url, inner.headUrl(url));

  @override
  Duration get idleTimeout => inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => inner.idleTimeout = value;

  @override
  Duration? get connectionTimeout => inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;

  @override
  int? get maxConnectionsPerHost => inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => inner.maxConnectionsPerHost = value;

  @override
  bool get autoUncompress => inner.autoUncompress;
  @override
  set autoUncompress(bool value) => inner.autoUncompress = value;

  @override
  String? get userAgent => inner.userAgent;
  @override
  set userAgent(String? value) => inner.userAgent = value;

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => inner.authenticate = f;

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => inner.addCredentials(url, realm, credentials);

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => inner.connectionFactory = f;

  @override
  set findProxy(String Function(Uri url)? f) => inner.findProxy = f;

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => inner.authenticateProxy = f;

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => inner.addProxyCredentials(host, port, realm, credentials);

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => inner.badCertificateCallback = callback;

  @override
  set keyLog(Function(String line)? callback) => inner.keyLog = callback;

  @override
  void close({bool force = false}) => inner.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    debugPrint('clanger: HttpClient.${invocation.memberName} is not wrapped');
    return super.noSuchMethod(invocation);
  }
}

class RecordingRequest implements HttpClientRequest {
  RecordingRequest(this.inner, this._method, this._url, this._watch);

  final HttpClientRequest inner;
  final String _method;
  final Uri _url;
  final Stopwatch _watch;

  @override
  Future<HttpClientResponse> close() => inner.close().then(
    (response) {
      _record(response);
      return response;
    },
    onError: (Object error, StackTrace stack) {
      _record(null, error: error);
      return Future<HttpClientResponse>.error(error, stack);
    },
  );

  void _record(HttpClientResponse? response, {Object? error}) {
    final runtime = ClangerRuntime.current;
    if (runtime == null || !runtime.enabled) return;
    // Images that load fine would push real calls out of the ring.
    if (response != null &&
        response.statusCode < 400 &&
        response.headers.contentType?.primaryType == 'image') {
      return;
    }
    runtime.recordHttp(
      method: _method,
      url: _url,
      status: response?.statusCode,
      duration: _watch.elapsed,
      reqBytes: inner.contentLength < 0 ? null : inner.contentLength,
      resBytes: (response?.contentLength ?? -1) < 0
          ? null
          : response!.contentLength,
      error: error?.toString(),
    );
  }

  @override
  Future<HttpClientResponse> get done => inner.done;

  @override
  void abort([Object? exception, StackTrace? stackTrace]) =>
      inner.abort(exception, stackTrace);

  @override
  bool get bufferOutput => inner.bufferOutput;
  @override
  set bufferOutput(bool value) => inner.bufferOutput = value;

  @override
  int get contentLength => inner.contentLength;
  @override
  set contentLength(int value) => inner.contentLength = value;

  @override
  bool get followRedirects => inner.followRedirects;
  @override
  set followRedirects(bool value) => inner.followRedirects = value;

  @override
  int get maxRedirects => inner.maxRedirects;
  @override
  set maxRedirects(int value) => inner.maxRedirects = value;

  @override
  bool get persistentConnection => inner.persistentConnection;
  @override
  set persistentConnection(bool value) => inner.persistentConnection = value;

  @override
  Encoding get encoding => inner.encoding;
  @override
  set encoding(Encoding value) => inner.encoding = value;

  @override
  HttpConnectionInfo? get connectionInfo => inner.connectionInfo;

  @override
  List<Cookie> get cookies => inner.cookies;

  @override
  HttpHeaders get headers => inner.headers;

  @override
  String get method => inner.method;

  @override
  Uri get uri => inner.uri;

  @override
  void add(List<int> data) => inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      inner.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) => inner.addStream(stream);

  @override
  Future<void> flush() => inner.flush();

  @override
  void write(Object? object) => inner.write(object);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => inner.writeln(object);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    debugPrint(
      'clanger: HttpClientRequest.${invocation.memberName} is not wrapped',
    );
    return super.noSuchMethod(invocation);
  }
}
