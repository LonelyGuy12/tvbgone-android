# Universal IR & TV-B-Gone (Android)

A Flutter Android universal IR blaster & TV-B-Gone powered by Android's native [`ConsumerIrManager`](https://developer.android.com/reference/android/hardware/ConsumerIrManager) and a compiled offline Flipper-IRDB database (`./raw_irdb/`) — no third-party IR plugins required.

## Features

- **Native Kotlin IR Bridge (`com.tvbgone/ir`)**: Talks directly to `ConsumerIrManager` from `MainActivity.kt` with input/duration validation (`> 0` µs, `<= 2 s` max) and off-main-thread transmission so animations and UI stay responsive.
- **Multi-Device Offline IR Database**: Compiles `./raw_irdb/` (Flipper-IRDB) into split JSON assets inside `assets/ir_db/` covering **12 categories**, **2,053 remotes**, **37,834 commands**, and **1,279 deduplicated power-sweep codes** (~2 MB compressed in the APK).
- **Instant Startup & Lazy Isolate Loading**: Loads only `assets/ir_db/index.json` (`12.2 KiB`) at launch and parses category & power-sweep JSON files on demand in background Dart isolates via `compute()`, caching them in memory.
- **Category Power Sweeps**: Every category screen has a **`SWEEP ALL [CATEGORY] POWER`** toggle button (`150 ms` spacing, live brand/model/index/elapsed readout, linear progress bar, optional haptic pulse, and instant cancel).
- **Per-Brand Sweep Button**: Every company row has its own **Sweep / Stop** button to try all deduplicated power/off combinations across that brand's models (falling back to all unique commands for brands with no power-named keys).
- **Full Remote Control View**: Search brands/models inside any category, expand a brand to browse its models, and open a tactile button grid (`Power`, `Vol+/-`, `Ch+/-`, `Mute`, `Temp+/-`, `Source/Input`, D-Pad, and more) with tap flash feedback, haptics, and out-of-range frequency flagging.
- **Hardware Capability Detection**: Queries `hasIrEmitter()` and `getCarrierFrequencies()` at startup, automatically filtering sweeps and flagging unsupported buttons in the remote UI.
- **Dark Material 3 UI & Custom Icons**: Single-theme dark interface with custom legacy + Android 8+ adaptive launcher icons.

## Compiled Categories (`assets/ir_db/`)

| Category | Remotes | Brands | Commands | Power Sweep |
| --- | ---: | ---: | ---: | ---: |
| TVs | 412 | 127 | 11,405 | 152 |
| ACs | 169 | 103 | 1,875 | 179 |
| Projectors | 132 | 59 | 2,392 | 83 |
| Audio & Soundbars | 344 | 115 | 6,481 | 239 |
| Fans | 162 | 97 | 987 | 143 |
| LED Strips | 177 | 121 | 3,331 | 99 |
| Set-Top Boxes | 105 | 71 | 2,736 | 82 |
| DVD & Blu-Ray | 115 | 30 | 3,146 | 71 |
| Cameras | 42 | 22 | 473 | 8 |
| Heaters & Air | 89 | 62 | 556 | 81 |
| Displays & Monitors | 51 | 31 | 986 | 32 |
| Other Devices | 255 | 166 | 3,453 | 110 |

## Recompiling the IR Database

[`tool/compile_irdb.py`](tool/compile_irdb.py) uses Python stdlib only and crawls [`raw_irdb/`](raw_irdb/):

```bash
# Default: compiles curated top-level Flipper-IRDB folders (excludes _Converted_/)
python3 tool/compile_irdb.py

# Include legacy auto-converted dumps (significantly larger output)
python3 tool/compile_irdb.py --include-converted
```

Flags: `--raw-dir`, `--output-dir`, `--include-converted`.

Supported Flipper `.ir` formats:
- `type: raw` (normalized within ±1.5 kHz to standard bands `30, 33, 36, 37, 38, 40, 56 kHz`, sanitized into even-length positive microsecond arrays)
- `type: parsed`: `NEC`, `NECext`, `NEC42`, `NEC42ext`, `Samsung32`, `SIRC`, `SIRC15`, `SIRC20`, `RC5`, `RC5X`, `RC6`, `Kaseikyo`, `RCA`, `Pioneer`

Split output layout (registered in [`pubspec.yaml`](pubspec.yaml)):
- `assets/ir_db/index.json` — lightweight manifest (categories, counts, brand lists)
- `assets/ir_db/power_sweeps/<category>.json` — deduplicated power/off codes ordered with popular brands first
- `assets/ir_db/categories/<category>.json` — full brand → model → command maps with a per-category deduplicated `patterns` pool (`patternId`)

## Architecture

- [`android/app/src/main/AndroidManifest.xml`](android/app/src/main/AndroidManifest.xml): Declares `android.permission.TRANSMIT_IR` and optional `android.hardware.consumerir` (`required="false"`).
- [`android/app/src/main/kotlin/com/example/antvbgone/MainActivity.kt`](android/app/src/main/kotlin/com/example/antvbgone/MainActivity.kt): `MethodChannel("com.tvbgone/ir")` exposing:
  - `hasIrEmitter` -> `Boolean`
  - `getCarrierFrequencies` -> `List<List<Int>>` (`[minHz, maxHz]` pairs)
  - `transmit` -> accepts `frequency` (`Int`) and `pattern` (`IntArray` of alternating ON/OFF microsecond durations; also accepts `List<*>`)
- [`raw_irdb/`](raw_irdb/): Vendored Flipper-IRDB source database (nested `.git` removed).
- [`tool/compile_irdb.py`](tool/compile_irdb.py): Offline database compiler and protocol-to-raw encoder.
- [`lib/services/ir_controller.dart`](lib/services/ir_controller.dart): `IrController` (`ChangeNotifier`) handling `index.json` loading, lazy isolate parsing (`compute()`) and caching, hardware carrier checks, `startCategorySweep()`, `startBrandSweep()`, `stopSweep()`, `transmitCommand()`, and haptic feedback.
- [`lib/main.dart`](lib/main.dart): Dark Material 3 UI with `HomePage` (category grid), `CategoryPage` (category power sweep, search, expandable brand → model list with per-brand **Sweep / Stop** buttons), and `RemoteControlPage` (interactive button grid).
- [`test/widget_test.dart`](test/widget_test.dart): Unit and widget tests covering lazy loading, frequency filtering, single-command fire, category & per-brand sweeps, cancellation, real `assets/ir_db/` validation, and `Home -> Category -> Remote` navigation.

## Requirements

- Android device with a built-in IR blaster (launches in preview mode on devices/emulators without one)
- Flutter SDK (`>=3.47.0`) and Dart SDK (`^3.14.3`)
- Android SDK / JDK 17+ (built with JDK 21)
- Python 3 (only needed to re-run `tool/compile_irdb.py`)

## Run, Test & Build

```bash
# Install dependencies
flutter pub get

# Static analysis and tests
flutter analyze
flutter test

# Run on a connected Android device
flutter run

# Build APKs
flutter build apk --debug
flutter build apk --release
```

> Release builds currently use the debug signing config in [`android/app/build.gradle.kts`](android/app/build.gradle.kts). Configure your own keystore before publishing.

## Notes

- **Legacy TV-B-Gone files**: [`assets/tv_codes.json`](assets/tv_codes.json) and [`tool/fetch_codes.py`](tool/fetch_codes.py) remain in the repo from an earlier version, but only `assets/ir_db/` is registered in `pubspec.yaml` and bundled in the APK.
- **Carrier frequency filtering**: Some Android IR blasters report discrete slots (e.g., `30, 33, 36, 38, 40, 56 kHz`) without intermediate values like `37 kHz`. `IrController` strictly filters sweeps and flags individual remote buttons whose `frequencyHz` falls outside the ranges returned by `getCarrierFrequencies()`.
- **Smart TVs with Bluetooth remotes**: Newer smart TVs may ship Bluetooth-first remotes with varying IR receiver behavior across models.
