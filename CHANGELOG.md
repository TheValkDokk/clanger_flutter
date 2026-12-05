## 0.1.0

First release.

- `Clanger.run(appKey:)` is the whole integration. The endpoint is Clanger's
  own and baked in; the app's name, version and build number are read from the
  host app's bundle at runtime, so a report cannot say "app" because the
  integrator left three strings empty.
- `Clanger.run` installs the error, `print`, navigation and HTTP hooks and runs
  the app inside a zone that keeps them.
- `ClangerScope` freezes the screen for a report, records the last 300 events,
  shows the **!** button and the reporter over the app, and opens on a shake.
- The envelope is `SQK1`: AES-256-GCM sealed on the device. The key is in the
  link fragment, so the server holds no plaintext copy of the payload.
- Escrow: the key is also wrapped to the server's X25519 public key so the
  dashboard inbox can open the report, on every plan. A Free workspace can read
  everything it creates; the paid difference is apps and volume.
- Every hook is off unless `enabled` is true; a release build without
  `--dart-define=CLANGER_ENABLED=true` records nothing.

Known limits:

- Android, iOS, macOS, Linux and Windows. Not web: the upload and the network
  hook go through `dart:io`'s `HttpClient`, which Flutter web does not have.
- The HTTP hook records `dart:io` traffic only. A call made by a package that
  uses its own native transport is not seen.
