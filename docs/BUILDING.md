# Building NeonDL from source

## Requirements

| Tool | Version used for v1.8.0 |
|---|---|
| Flutter | 3.50.1 (Dart 3.14) |
| JDK | 17 |
| Android SDK | platform 36/37, build-tools 35+ |
| Gradle / AGP / Kotlin | Gradle 9.5 wrapper, AGP 9.3, Kotlin 2.4 (resolved automatically) |

Target: `arm64-v8a` only, `minSdk 24` (Android 7.0), `targetSdk 36`.

## Build

```bash
git clone https://github.com/saeedBzdev/NeonDL.git
cd NeonDL
flutter pub get
flutter test                                              # unit & widget tests
flutter build apk --release --target-platform android-arm64
# → build/app/outputs/flutter-apk/app-release.apk
```

Debug build: `flutter build apk --debug --target-platform android-arm64`.

> The app is arm64-only (`ndk.abiFilters` in `android/app/build.gradle.kts`). If you want
> `--split-per-abi` or other ABIs, remove that `abiFilters` line and the `excludes` in `packaging.jniLibs` first.

## Release signing (use your own key)

The signing key is **not** part of this repository. Create your own:

```bash
keytool -genkeypair -v -keystore android/app/my-release.jks -alias neondl \
        -keyalg RSA -keysize 4096 -validity 10000
```

Then create `android/app/key.properties` (git-ignored):

```properties
storeFile=my-release.jks
storePassword=********
keyAlias=neondl
keyPassword=********
```

If `key.properties` is missing, a local release build falls back to the **debug** key (on CI — `CI` env set — the
build fails instead). Check with:

```bash
apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
```

An APK signed with your key cannot be installed as an update over the official releases (different signature) —
uninstall the official app first.

## Official builds (GitHub Actions)

`.github/workflows/build.yml` runs on a pushed `v*` tag or manually (workflow_dispatch): Flutter 3.50.1, JDK 17,
`flutter test`, then `flutter build apk --release --target-platform android-arm64`. The signing key comes from the
repository secrets `NEONDL_KEYSTORE_BASE64` (base64 of the .jks), `NEONDL_KEYSTORE_PASSWORD`, `NEONDL_KEY_ALIAS`,
`NEONDL_KEY_PASSWORD`; the job writes `android/app/neondl-release.jks` and `android/app/key.properties`
(`storeFile=neondl-release.jks`) and fails if a secret is missing or the APK isn't signed with that key — it never
falls back to the debug key. Output: artifact `NeonDL-v<version>-arm64.apk` (+ `.sha256`); on a tag also a GitHub
release with notes from this version's `CHANGELOG.md` section. The tag must equal `v` + the pubspec version.

## Notes

- **Vendored dependency**: `packages/dtorrent_task` is a patched copy of
  [dtorrent_task](https://pub.dev/packages/dtorrent_task) (per-file selection).
- **Pinned overrides** in `pubspec.yaml`: `shared_preferences_android`, `path_provider_android`.
- **Gradle memory**: `android/gradle.properties` uses conservative settings (1.5 GB heap, 1 worker, no parallel).
  Raise them on a bigger machine for faster builds.
- **Native-lib stripping**: `android/app/build.gradle.kts` strips `.so` files with `/usr/bin/strip` when the host
  has no Android NDK (aarch64 Linux hosts). With an NDK installed AGP strips them itself.
- **Linux arm64 hosts** only: if AGP's Maven `aapt2` (x86-64 only) fails, point it at a native one in
  `android/gradle.properties`: `android.aapt2FromMavenOverride=/path/to/build-tools/<ver>/aapt2`.

## Translations

UI strings are written in Persian in code and wrapped in `tr('…')`. Translations live in
`tool/l10n/translations_*.txt` (4 lines per entry: fa / en / ar / zh). Regenerate after editing:

```bash
python3 tool/l10n/gen_translations.py     # writes lib/l10n/translations.dart
flutter test test/l10n_test.dart          # every tr() key must be translated
```

## Icons

Launcher/adaptive icons are reproducible from `tool/icons/src/app-icon-glass-arrow-512.png`:

```bash
pip install pillow numpy
python3 tool/icons/make_launcher_icons.py
```

## Screenshots (goldens)

```bash
flutter test tool/screens/screenshots_test.dart --update-goldens
```

Uses the bundled Vazirmatn font and Noto Sans SC from `tool/screens/fonts/` (only for screenshots, not bundled in the APK).

## Tests that need extras

The FTP integration tests (`test/ftp_auth_network_test.dart`) start a local server from
`test/fixtures/ftp_server.py`; install `pip install pyftpdlib` to run them (they are skipped otherwise).
