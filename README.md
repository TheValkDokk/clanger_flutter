# clanger

Bug reports from a tester's phone: an annotated screenshot, the taps before it,
the screen, the console and the HTTP calls — sealed into one encrypted link.

```yaml
dependencies:
  clanger: ^0.1.3
```

```dart
void main() {
  Clanger.run(
    appKey: const String.fromEnvironment('CLANGER_APP_KEY'),
    child: const MyApp(),
  );
}
```

That is the entire integration: one call, one build flag. `Clanger.run` installs
the hooks, creates the binding in its own zone, wraps your app in the reporter
and calls `runApp` — there is no separate scope widget to place and no ordering
to get wrong. Reports go to Clanger, and the app's name, version and build
number are read from the app bundle at runtime.

Reporting is on when the key is non-empty, so a release build without
`--dart-define=CLANGER_APP_KEY` ships no button, no recording and no upload.

The SDK is MIT licensed. The hosted service it talks to — storing sealed
reports, the web viewer, the dashboard — is a separate commercial product with
its own terms at https://clanger.appdex.co/terms.

Build test builds with `--dart-define=CLANGER_APP_KEY=clg_…`. There is no
button, no recording and no upload without it.

## Platforms

Android and iOS. **Not Flutter Web** — the recorder and
the upload go through `dart:io`'s `HttpClient` and `HttpOverrides`, which Flutter
web does not ship. Importing this package into a web build fails to compile
rather than silently doing nothing.

macOS, Windows and Linux resolve and compile, and the reporter opens, but the
package is tested on phones — see *Testing it on a desktop build* below.

## API

- `Clanger.run(appKey:, child:, enabled:, showButton:, shake:)` — installs the
  hooks, wraps `child` in the reporter and runs it. `enabled` defaults to "the
  key is non-empty"; `showButton: false` / `shake: false` remove the two ways a
  tester opens the reporter. `endpoint` overrides the service URL.
- `Clanger.sendWithNote(note)` — seal and send whatever is recorded right now,
  without opening the reporter. For your own "send feedback" button.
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
bytes as AAD. The viewer opens it in the browser with WebCrypto.

Before uploading, the SDK asks the server for its escrow public key and wraps a
copy of the report key with it (X25519 → HKDF-SHA256 → AES-GCM). Every plan
keeps that copy, so the dashboard inbox can open any report it lists. If that
call fails, the report still goes, sealed to its link.

## Testing it on a desktop build

A Flutter macOS app is sandboxed, and the template that `flutter create` generates
grants `com.apple.security.network.server` but **not**
`com.apple.security.network.client`. Without the client entitlement every upload
dies as `SocketException: Operation not permitted (errno = 1)` — the reporter
still opens and still shows the button, so it reads like the service is down.

Add both, in `macos/Runner/DebugProfile.entitlements` and
`macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.network.client</key>
<true/>
```

## When the server says no

`Uploader` throws `ReportRejected` for answers the tester can act on instead of
retrying: `401 invalid_app_key`, `402 quota_exceeded` (the plan's monthly
limit), `413 too_large`. The reporter shows `message` from the response.

## Limits

No replay video, no automatic masking of field values in the screenshot, and
no Flutter Web (the recorder uses `dart:io`).