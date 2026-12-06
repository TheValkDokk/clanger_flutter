import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'composer.dart';
import 'envelope.dart';
import 'escrow.dart';
import 'network_hook.dart';
import 'runtime.dart';

/// Wraps the app: freezes the screen for reports, records taps, and shows the
/// reporter over everything. Put it once, around your `MaterialApp`.
class ClangerScope extends StatefulWidget {
  const ClangerScope({
    super.key,
    required this.child,
    this.showButton = true,
    this.shake = true,
  });

  final Widget child;
  final bool showButton;

  /// Turn the phone over twice quickly to open the reporter.
  final bool shake;

  @override
  State<ClangerScope> createState() => _ClangerScopeState();
}

class _ClangerScopeState extends State<ClangerScope> {
  final GlobalKey _boundary = GlobalKey();
  StreamSubscription<AccelerometerEvent>? _shake;
  DateTime _lastShake = DateTime.fromMillisecondsSinceEpoch(0);

  ScreenCapture? _capture;
  String? _route;
  bool _open = false;
  bool _capturing = false;

  ClangerRuntime? get _runtime => ClangerRuntime.current;

  @override
  void initState() {
    super.initState();
    final runtime = _runtime;
    if (runtime == null || !runtime.enabled) return;
    if (widget.shake) {
      // Only the phones actually have an accelerometer, and asking for one
      // anywhere else is not harmless: sensors_plus resolves its event channel
      // lazily, so on a desktop or simulator the MissingPluginException is
      // raised synchronously out of accelerometerEventStream and escapes this
      // scope's error handling as an uncaught platform error — every macOS and
      // Windows build logged a red exception on launch. Gate on the platform
      // first, then keep onError as a belt-and-braces guard for a phone whose
      // sensor is present but misbehaving.
      final hasAccelerometer = !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);
      if (hasAccelerometer) {
        try {
          _shake =
              accelerometerEventStream(
                samplingPeriod: SensorInterval.gameInterval,
              ).listen((event) {
                final force = math.sqrt(
                  event.x * event.x + event.y * event.y + event.z * event.z,
                );
                if (force < 18) return;
                final now = DateTime.now();
                if (now.difference(_lastShake) <
                    const Duration(milliseconds: 800)) {
                  return;
                }
                _lastShake = now;
                _openReport();
              }, onError: (Object _) {});
        } catch (_) {
          // A phone without a usable accelerometer: the button still works.
        }
      }
    }
  }

  @override
  void dispose() {
    _shake?.cancel();
    _capture?.dispose();
    super.dispose();
  }

  /// Records the tap that just landed, with what it touched and where.
  void _onTap(PointerDownEvent event) {
    final runtime = _runtime;
    if (runtime == null || !runtime.enabled || _open) return;
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryButton) {
      return;
    }
    final screen = MediaQuery.maybeSizeOf(context) ?? const Size(800, 600);
    String? hint;
    String? route;
    String? widgetName;
    try {
      final result = HitTestResult();
      GestureBinding.instance.hitTestInView(
        result,
        event.position,
        View.of(context).viewId,
      );
      final hit = _describeHit(result);
      hint = hit.hint;
      route = hit.route;
      widgetName = hit.widget;
    } catch (_) {
      // A tree the SDK cannot read is not a reason to lose the tap.
    }
    runtime.recordTap(
      position: event.position,
      screen: screen,
      hint: hint,
      route: route,
      widget: widgetName,
    );
    if (route != null) runtime.recordRoute(route);
  }

  ({String? hint, String? route, String? widget}) _describeHit(
    HitTestResult result,
  ) {
    String? hint;
    String? route;
    String? widgetName;
    for (final entry in result.path) {
      final target = entry.target;
      if (target is! RenderObject) continue;
      final element = _elementOf(target);
      if (element == null) continue;
      route ??= _routeOf(element);
      hint ??= _hintOf(element);
      widgetName ??= _typeName(element.widget);
      if (hint != null && route != null) break;
    }
    return (hint: hint, route: route, widget: widgetName);
  }

  static Element? _elementOf(RenderObject object) {
    var node = object;
    for (var i = 0; i < 6; i++) {
      final creator = node.debugCreator;
      if (creator is DebugCreator) return creator.element;
      final parent = node.parent;
      if (parent == null) break;
      node = parent;
    }
    return null;
  }

  static String? _routeOf(Element element) {
    try {
      final route = ModalRoute.of(element);
      final name = route?.settings.name;
      if (name != null && name.isNotEmpty) return name;
      return null;
    } catch (_) {
      return null;
    }
  }

  static String? _hintOf(Element start) {
    String? found;
    var steps = 0;
    var inField = false;
    void consider(Element element) {
      if (found != null) return;
      final widget = element.widget;
      if (widget is EditableText) {
        inField = true;
        return;
      }
      if (widget is Text) {
        final text = widget.data ?? widget.textSpan?.toPlainText();
        if (text != null && text.trim().isNotEmpty) found = text.trim();
      } else if (widget is RichText) {
        final text = widget.text.toPlainText().trim();
        if (text.isNotEmpty) found = text;
      } else if (widget is Semantics) {
        final String? label =
            widget.properties.label ?? widget.properties.tooltip;
        if (label != null && label.trim().isNotEmpty) found = label.trim();
      } else if (widget is Tooltip) {
        final message = widget.message?.trim();
        if (message != null && message.isNotEmpty) found = message;
      } else if (widget is Icon) {
        final label = widget.semanticLabel;
        if (label != null && label.trim().isNotEmpty) found = label.trim();
      }
    }

    consider(start);
    start.visitAncestorElements((ancestor) {
      consider(ancestor);
      steps++;
      return found == null && !inField && steps < 30;
    });
    if (inField) return 'TextField';
    if (found == null) return null;
    return found!.length <= 60 ? found : '${found!.substring(0, 60)}…';
  }

  static String _typeName(Widget widget) {
    final name = widget.runtimeType.toString();
    final generic = name.indexOf('<');
    return generic > 0 ? name.substring(0, generic) : name;
  }

  Future<void> _openReport() async {
    final runtime = _runtime;
    if (runtime == null || !runtime.enabled || _open || _capturing) return;
    setState(() => _capturing = true);
    try {
      // The route and the tap hint of the moment, before the reporter covers
      // the screen.
      final centre = MediaQuery.maybeSizeOf(context) ?? const Size(800, 600);
      String? route;
      try {
        final result = HitTestResult();
        GestureBinding.instance.hitTestInView(
          result,
          Offset(centre.width / 2, centre.height / 2),
          View.of(context).viewId,
        );
        for (final entry in result.path) {
          final target = entry.target;
          if (target is! RenderObject) continue;
          final element = _elementOf(target);
          if (element == null) continue;
          route ??= _routeOf(element);
          if (route != null) break;
        }
      } catch (_) {}
      final capture = await captureBoundary(
        _boundary,
        MediaQuery.maybeDevicePixelRatioOf(context) ?? 3,
      );
      if (!mounted) {
        capture?.dispose();
        return;
      }
      if (capture == null) {
        setState(() => _capturing = false);
        setState(() => _open = false);
        return;
      }
      _capture?.dispose();
      var lastRoute = route;
      for (final event in runtime.log.events.reversed) {
        if (event.type != 'route') continue;
        lastRoute ??= event.data['route'] as String?;
        break;
      }
      setState(() {
        _capture = capture;
        _route = lastRoute;
        _open = true;
        _capturing = false;
      });
    } catch (_) {
      if (mounted) setState(() => _capturing = false);
    }
  }

  void _close() {
    setState(() => _open = false);
    final capture = _capture;
    _capture = null;
    capture?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final runtime = _runtime;
    final enabled = runtime != null && runtime.enabled;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          RepaintBoundary(
            key: _boundary,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _onTap,
              child: widget.child,
            ),
          ),
          if (enabled && widget.showButton && !_open && !_capturing)
            Positioned(
              right: 12,
              bottom: 84,
              child: _ClangerButton(onTap: _openReport),
            ),
          if (_capturing)
            const Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Color(0x66000000),
                  child: Center(
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  ),
                ),
              ),
            ),
          if (_open && _capture != null)
            Positioned.fill(
              // The reporter lives above the app's MaterialApp, so it carries
              // its own localizations: a TextField needs them.
              child: Localizations(
                locale: WidgetsBinding.instance.platformDispatcher.locale,
                delegates: const [
                  DefaultMaterialLocalizations.delegate,
                  DefaultCupertinoLocalizations.delegate,
                  DefaultWidgetsLocalizations.delegate,
                ],
                // A Navigator gives the reporter the Overlay a text field
                // needs for its selection handles, and keeps the app's own
                // navigator untouched.
                child: Navigator(
                  onGenerateRoute: (_) => PageRouteBuilder<void>(
                    transitionDuration: const Duration(milliseconds: 160),
                    pageBuilder: (context, animation, secondary) => Padding(
                      padding: EdgeInsets.only(
                        bottom: MediaQuery.viewInsetsOf(context).bottom,
                      ),
                      child: ReportComposer(
                        capture: _capture!,
                        route: _route,
                        runtime: runtime!,
                        onClose: _close,
                      ),
                    ),
                    transitionsBuilder:
                        (context, animation, secondary, child) =>
                            FadeTransition(opacity: animation, child: child),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ClangerButton extends StatelessWidget {
  const _ClangerButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Report a bug',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: kPanel,
            shape: BoxShape.circle,
            border: Border.all(color: kAccent.withValues(alpha: 0.55)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: const Center(
            child: Text(
              '!',
              style: TextStyle(
                color: kAccent,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                height: 1.1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Starts the SDK and runs your app. This is the whole integration.
///
/// ```dart
/// void main() {
///   Clanger.run(
///     appKey: const String.fromEnvironment('CLANGER_APP_KEY'),
///     child: const MyApp(),
///   );
/// }
/// ```
///
/// It installs the hooks, creates the binding inside its own zone, wraps [child]
/// in the reporter, and calls `runApp` — so there is no separate scope widget to
/// place and no ordering to get wrong.
///
/// Reporting is on when [appKey] is non-empty. Build without the define and the
/// SDK is dormant: no button, no recording, no upload.
class Clanger {
  Clanger._();

  static ClangerRuntime? _runtime;

  /// Installs the hooks, wraps [child] in the reporter and runs it.
  ///
  /// [appKey] is the only thing an integrator has to supply. The endpoint is
  /// Clanger's own; the app's name, version and build are read from the app's
  /// bundle at runtime.
  ///
  /// Call this as the first statement of `main` and do not call
  /// `WidgetsFlutterBinding.ensureInitialized()` yourself: the binding has to be
  /// created inside the same zone that runs the app, and creating it in the root
  /// zone first trips Flutter's zone-mismatch assertion.
  ///
  /// [showButton] and [shake] turn off the two ways a tester can open the
  /// reporter; the API in [Clanger.sendWithNote] still works either way.
  static void run({
    required String appKey,
    required Widget child,
    bool? enabled,
    bool showButton = true,
    bool shake = true,
    /// Where reports go. Defaults to Clanger's own service; only set it if you
    /// host Clanger yourself.
    String endpoint = ClangerConfig.defaultEndpoint,
    String commit = '',
  }) {
    final runtime = _install(
      appKey: appKey,
      endpoint: endpoint,
      // A key means you want reports. This is why a release build with no
      // `--dart-define=CLANGER_APP_KEY` ships nothing at all, with no second
      // flag to remember.
      enabled: enabled ?? appKey.trim().isNotEmpty,
      commit: commit,
    );
    _launch(
      runtime,
      () => runApp(
        ClangerScope(showButton: showButton, shake: shake, child: child),
      ),
    );
  }

  /// Creates the runtime and installs the process-wide hooks: the HTTP override,
  /// `print`, and the error handler.
  static ClangerRuntime _install({
    required String appKey,
    required String endpoint,
    required bool enabled,
    required String commit,
  }) {
    final config = ClangerConfig(
      appKey: appKey,
      endpoint: endpoint,
      enabled: enabled,
      commit: commit,
    );
    final runtime = ClangerRuntime(config);
    _runtime = runtime;
    ClangerRuntime.current = runtime;

    if (enabled) {
      ClangerHttpOverrides.install();
      final previousDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        previousDebugPrint(message, wrapWidth: wrapWidth);
        if (message != null) runtime.recordConsole(message);
      };
      // Chain, never replace: Sentry, Crashlytics or a test binding may own
      // this handler and must keep seeing the errors.
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (previousOnError != null) {
          previousOnError(details);
        } else {
          FlutterError.presentError(details);
        }
        runtime.recordError(details.exception, details.stack);
      };
    }
    return runtime;
  }

  /// Runs [app] in a zone that keeps `print` and uncaught errors.
  ///
  /// The binding has to be created inside this zone, not before it: calling
  /// `ensureInitialized` in the root zone and then running the app in a child
  /// zone trips Flutter's zone-mismatch assertion, which fires on every dev
  /// launch.
  static void _launch(ClangerRuntime runtime, VoidCallback app) {
    runZonedGuarded(
      () {
        WidgetsFlutterBinding.ensureInitialized();
        // Only now can the bundle be read: PackageInfo needs the binding, and
        // asking before it exists throws "Binding has not yet been initialized"
        // - a failure that would then be memoized and never retried.
        if (runtime.enabled) runtime.resolveAppInfo();
        app();
      },
      (error, stack) => runtime.recordError(error, stack),
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) {
          parent.print(zone, line);
          if (runtime.enabled) runtime.recordConsole(line);
        },
      ),
    );
  }

  /// Environment, test account, feature flags: shown in every report.
  static void setContext(String key, String value) =>
      _runtime?.setContext(key, value);

  /// Forget the taps, logs and calls of the previous person signed in.
  static void clearSession() => _runtime?.clearSession();

  /// True when this build reports: false in production.
  static bool get enabled => _runtime?.enabled ?? false;

  /// The endpoint reports go to.
  static String get endpoint => _runtime?.config.endpoint ?? '';

  /// Seals and sends whatever is recorded right now, without the reporter.
  /// Handy from a "send feedback" button of your own.
  ///
  /// Not `@visibleForTesting`: the doc comment above invites app code to call
  /// it, and the annotation made every such call a lint warning.
  static Future<String> sendWithNote(
    String note, {
    String kind = 'Note',
  }) async {
    final runtime = _runtime;
    if (runtime == null) throw StateError('Clanger.run was not called');
    await runtime.appInfoReady;
    final manifest = runtime.manifest(kind: kind, note: note, route: null);
    final sealed = await sealReport(manifest: manifest, png: null);
    // Without this the server stores no key and the report can only ever be
    // read from its link, which is the same trap the reporter used to hit.
    final escrowKey = await Escrow.sealKey(
      endpoint: runtime.config.endpoint,
      key: sealed.key,
    );
    final id = await Uploader(runtime.config).upload(sealed, escrowKey: escrowKey);
    return buildReportLink(
      origin: runtime.config.endpoint,
      id: id,
      key: sealed.key,
    );
  }
}
