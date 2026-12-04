# clanger

Bug reports from a tester's phone: an annotated screenshot, the taps before it,
the screen, the console and the HTTP calls — sealed into one encrypted link.

```dart
void main() {
  Clanger.run(
    appKey: 'clg_…',            // from the dashboard, shown once
    endpoint: 'https://your-host',
    enabled: const bool.fromEnvironment('CLANGER_ENABLED'),
    appName: 'My App',
    appVersion: '2.4.1',
    app: () => runApp(const ClangerScope(child: MyApp())),
  );
}
```

Build test builds with `--dart-define=CLANGER_ENABLED=true`. There is no button,
no recording and no upload without it.

## Platforms

Android, iOS, macOS, Linux and Windows. **Not Flutter Web** — the recorder and
the upload go through `dart:io`'s `HttpClient` and `HttpOverrides`, which Flutter
web does not ship. Importing this package into a web build fails to compile
rather than silently doing nothing.

## API

- `Clanger.run(appKey:, endpoint:, enabled:, appName:, appVersion:, appBuild:,
  commit:, app:)` — installs the hooks and runs the app in a zone that keeps
  `print` and uncaught errors.
- `ClangerScope(child:)` — freezes the screen for a report, records taps, shows
  the **!** button and the reporter over everything. `shake: false` turns the
  accelerometer trigger off.
- `Clanger.setContext(key, value)` / `Clanger.clearSession()` — per-report
  context, and forget everything on sign-out.
- `Clanger.enabled`, `Clanger.endpoint`.

Nothing else to wire: routes come from `ModalRoute` (Material, Cupertino,
go_router, auto_route), and HTTP calls are recorded from `HttpOverrides`, so
`package:http` and Dio are covered without wrapping a client.

## What it records

The last 300 events: route changes, taps with the closest text and the route,
`print`/`debugPrint`, Flutter and platform errors, and `dart:io` HTTP calls
(method, URL with sensitive query values covered, status, duration, sizes).

Text typed in a field is never read: a tap on a field is recorded as
`TextField`, and the reporter's hide tool covers anything else private in the
screenshot.

## Encryption

AES-256-GCM with a fresh 32-byte key per report. Only ciphertext is uploaded;
the key travels in the link's `#k=` fragment, which browsers never send to a
server. `SQK1 | version | flags | nonce | ciphertext+tag`, with the first six
bytes as AAD. The viewer in `../viewer` opens it with WebCrypto.

Before uploading, the SDK asks the server for its escrow public key and wraps a
copy of the report key with it (X25519 → HKDF-SHA256 → AES-GCM). A Free
workspace's server drops that header and keeps only bytes it cannot read; a paid
workspace keeps it so the inbox can open the report. If that call fails, the
report still goes, sealed to its link.

## When the server says no

`Uploader` throws `ReportRejected` for answers the tester can act on instead of
retrying: `401 invalid_app_key`, `402 quota_exceeded` (the plan's monthly
limit), `413 too_large`. The reporter shows `message` from the response.

## Limits

No replay video, no automatic masking of field values in the screenshot, and
no Flutter Web (the recorder uses `dart:io`).