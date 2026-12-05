/// Bug reports from a tester's phone: an annotated screenshot, the taps before
/// it, the screen, the console and the HTTP calls, sealed into one encrypted
/// link.
///
/// ```dart
/// void main() {
///   Clanger.run(
///     appKey: 'clg_demo',
///     enabled: const bool.fromEnvironment('CLANGER_ENABLED'),
///     app: () => runApp(const ClangerScope(child: MyApp())),
///   );
/// }
/// ```
///
/// That is the whole integration. Reports go to Clanger; the app's name,
/// version and build number are read from the app bundle at runtime.
library;

export 'src/composer.dart' show ReportComposer, ScreenCapture, captureBoundary;
export 'src/envelope.dart'
    show
        SealedReport,
        buildReportLink,
        maxEnvelopeBytes,
        openPayload,
        sealReport;
export 'src/events.dart' show ClangerEvent, redactText, redactUrl;
export 'src/network_hook.dart' show ClangerHttpOverrides;
export 'src/runtime.dart'
    show ReportRejected, ClangerConfig, ClangerRuntime, Uploader;
export 'src/scope.dart' show Clanger, ClangerScope;
