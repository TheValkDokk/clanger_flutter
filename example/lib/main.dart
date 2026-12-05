// The smallest thing that reports. Run it with:
//
//   cd example
//   flutter run \
//     --dart-define=CLANGER_APP_KEY=clg_yourkey \
//     --dart-define=CLANGER_ENDPOINT=https://clanger.appdex.co
//
// Then shake the device, or tap the ! button, to send a report.
import 'package:clanger/clanger.dart';
import 'package:flutter/material.dart';

void main() {
  // No key means no reporting: the SDK stays dormant rather than uploading to
  // nowhere. `enabled` defaults to false, so this app is inert until asked.
  const key = String.fromEnvironment('CLANGER_APP_KEY');
  const endpoint = String.fromEnvironment(
    'CLANGER_ENDPOINT',
    defaultValue: 'https://clanger.appdex.co',
  );

  // Set AUTO_REPORT=true to send one report on launch, which is how the SDK path
  // gets exercised without tapping anything (CI, headless simulators).
  const autoReport = bool.fromEnvironment('AUTO_REPORT');

  Clanger.run(
    appKey: key,
    endpoint: endpoint,
    enabled: key.isNotEmpty,
    appName: 'Clanger example',
    appVersion: '1.0.0',
    appBuild: '1',
    app: () {
      if (autoReport) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          try {
            final link = await Clanger.sendWithNote('auto report from launch');
            debugPrint('AUTO_REPORT_LINK $link');
          } catch (error) {
            debugPrint('AUTO_REPORT_FAILED $error');
          }
        });
      }
      runApp(const ClangerScope(child: ExampleApp()));
    },
  );
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Clanger example',
      home: const HomePage(),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Clanger example')),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('Shake the device, or tap the ! button.'),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const DetailPage()),
              ),
              child: const Text('Open a screen'),
            ),
          ],
        ),
      ),
    );
  }
}

class DetailPage extends StatelessWidget {
  const DetailPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Detail')),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('A report sent from here records this route.'),
            const SizedBox(height: 24),
            FilledButton(
              // A thrown error, so the report has one to show.
              onPressed: () => throw StateError('Example error'),
              child: const Text('Throw an error'),
            ),
          ],
        ),
      ),
    );
  }
}
