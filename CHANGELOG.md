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
