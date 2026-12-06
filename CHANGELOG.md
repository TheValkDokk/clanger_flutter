## 0.1.4

Fixes found by installing the published package into a clean project and
filing a report on a desktop build.

- **No more spurious `MissingPluginException` on desktop.** The shake listener
  asked `sensors_plus` for an accelerometer on every platform. On a non-phone
  the event channel is missing, and because `accelerometerEventStream` resolves
  it synchronously the failure escaped the `try`/`onError` as an uncaught
  platform error — every macOS and Windows build logged a red exception the
  moment the app launched. The subscription is now gated on Android/iOS.
- **README platform list corrected.** It claimed macOS, Linux and Windows
  support; pub.dev's analysis says only Android and iOS actually resolve, and
  the rest is untested. The list now says so.
- **README documents the macOS sandbox trap.** The `flutter create` template
  grants `network.server` but not `network.client`, so a desktop build's uploads
  fail as `SocketException: Operation not permitted` while the reporter still
  looks healthy.

Verified: `flutter create` → `pub add clanger 0.1.3` → README snippet compiles
clean, and the report filed from that build opens and decrypts in the browser.

## 0.1.3

Packaging only — no API change.

- `tool/make_report.dart` takes `--png <file>`, so a report can be sealed with a
  screenshot from the command line. It used to pass `png: null` unconditionally.
- `0.1.2` was prepared but never reached pub.dev; its fixes ship here. Plain MIT
  `LICENSE` with no carve-out, and `repository` pointing at this repository
  rather than the private monorepo.

## 0.1.2

Packaging only — no change to behaviour, no API change.

- `LICENSE` is plain MIT text now, with no extra paragraph. The carve-out was
  still inside the 0.1.1 tarball, so pub.dev's licence detector kept reporting
  "No license was recognized" and scoring 0/10. The note that the hosted service
  is a separate product lives in the README, where it does not break detection.
- `repository` now points at this repository. It pointed at the private
  monorepo, so pub.dev's reachability check failed with "Repository URL doesn't
  exist" and cost the other 10 points.

## 0.1.1

Packaging only — no change to behaviour.

- `LICENSE` is now plain MIT text. The extra paragraph explaining that the
  hosted service is separate has moved into the grant itself, because pub.dev's
  licence detector stopped recognising the file and scored it `license:unknown`
  (0/10). The meaning is unchanged.
- Fixed one `unnecessary_brace_in_string_interps` lint. `flutter analyze` with
  `package:flutter_lints` was clean, but pub.dev analyses with its own stricter
  ruleset and found it; 40/50 on that check.
- Added `repository`, pointing at the source.

## 0.1.0

First release.

- `Clanger.run(appKey:, child:)` is the whole integration. It installs the
  hooks, creates the binding inside its own zone, wraps `child` in the reporter
  and calls `runApp`. There is no separate `ClangerScope` to place and no
  ordering to get wrong.
- The endpoint is Clanger's own and baked in; the app's name, version and build
  number are read from the host app's bundle at runtime, so a report cannot say
  "app" because the integrator left three strings empty.
- Reporting is on when the key is non-empty, so one `--dart-define` controls
  everything: build without `CLANGER_APP_KEY` and the SDK ships nothing.
- `ClangerScope` freezes the screen for a report, records the last 300 events,
  shows the **!** button and the reporter over the app, and opens on a shake. It
  is applied for you by `Clanger.run`.
- The envelope is `SQK1`: AES-256-GCM sealed on the device. The key is in the
  link fragment, so the server holds no plaintext copy of the payload.
- Escrow: the key is also wrapped to the server's X25519 public key so the
  dashboard inbox can open the report, on every plan. A Free workspace can read
  everything it creates; the paid difference is apps and volume.

Known limits:

- Android, iOS, macOS, Linux and Windows. Not web: the upload and the network
  hook go through `dart:io`'s `HttpClient`, which Flutter web does not have.
- The HTTP hook records `dart:io` traffic only. A call made by a package that
  uses its own native transport is not seen.
