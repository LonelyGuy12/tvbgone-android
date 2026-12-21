# TV-B-Gone (Android)

A Flutter Android app that acts as a universal TV-B-Gone using a phone's built-in IR blaster via Android's native [`ConsumerIrManager`](https://developer.android.com/reference/android/hardware/ConsumerIrManager) — no third-party IR plugins required.

## Features

- **Native Kotlin IR Bridge (`com.tvbgone/ir`)**: Talks directly to `ConsumerIrManager` from `MainActivity.kt` with input/duration validation and off-main-thread transmission so the UI stays responsive.
- **307-Code Universal IR Database**: Combines curated Indian & global brand codes, verified `probonopd/irdb` TV entries, `Lucaslhm/Flipper-IRDB` TV power files, and the decompressed Adafruit / Ken Shirriff TV-B-Gone `WORLD_IR_CODES.h` database (NA/Asia + EU), deduplicated and prioritized so popular brands fire first.
- **Two Sweep Modes**:
  - **Quick Sweep (Top 25 Brands)**: Fires 1 primary supported power code from each of the top 25 distinct named brands (~6–7 s).
  - **Full Universal Sweep**: Cycles through every hardware-supported unique code in the database (up to 307 codes, ~98 s at `150 ms` spacing).
  - Durations are calculated dynamically from the codes supported on your device.
- **Live Brand Search & One-Tap Quick Fire**: Filter brands, protocol names, or verified shared-code aliases (e.g., `Haier` → `LG`, `Thomson` → `TCL`), fire a single brand immediately, or switch to **Details** view to inspect protocols, hex codes, and carrier frequencies.
- **Non-Blocking Isolate Parsing**: Decodes `assets/tv_codes.json` in a background Dart isolate via `compute()` at startup.
- **Hardware Capability Detection**: Checks `hasIrEmitter()` and queries supported carrier frequency ranges, automatically filtering out codes outside what the hardware reports.
- **Dark Material 3 UI**: Single-screen interface with status banner (emitter state, reported kHz ranges, filtered count), animated progress ring, linear sweep bar, live readout, instant cancellation, optional haptics per pulse, and custom Android legacy + adaptive launcher icons.

## Supported TV Brands & Database

[`assets/tv_codes.json`](assets/tv_codes.json) contains **307 unique power codes** (**126.2 KiB**) across **30 brands/groups**, ordered so the top 25 distinct brands run first:

- **Top 25 Priority Sweep Order**: `Samsung`, `LG`, `Sony`, `Xiaomi / Mi`, `Redmi TV`, `OnePlus TV`, `TCL`, `Hisense`, `Vu`, `Panasonic`, `Philips`, `Toshiba`, `Sharp`, `Vizio`, `Acer`, `Hitachi`, `JVC`, `Sanyo`, `RCA`, `Grundig`, `Akai`, `Daewoo`, `Insignia`, `Westinghouse`, `Zenith`
- **Additional Named Brands**: `Magnavox`, `Emerson`, `Sceptre`
- **Verified Shared-Code Aliases** *(deduplicated in JSON, surfaced via search)*: `Haier` (identical to `LG` `NEC 0x20DF10EF`), `Thomson` (identical to `TCL` `RCA 0x0F 0x54`)
- **Universal TV-B-Gone Tables**:
  - `TV-B-Gone (NA/Asia)`: 134 unique compressed codes (North America & Asia)
  - `TV-B-Gone (EU)`: 117 unique compressed codes (Europe, Middle East, Australia)

### Regenerating the Database

[`tool/fetch_codes.py`](tool/fetch_codes.py) uses Python stdlib only:

```bash
# Fetch live from GitHub (note: Flipper-IRDB directory listing uses GitHub's API)
python3 tool/fetch_codes.py

# Or use local copies to avoid GitHub API rate limits
python3 tool/fetch_codes.py \
  --world-codes-file /path/to/WORLD_IR_CODES.h \
  --flipper-dir /path/to/Flipper-IRDB
```

Flags: `--world-codes-file`, `--flipper-dir`, `--skip-flipper`, `--skip-irdb`, `--output`.

## Architecture

- [`android/app/src/main/AndroidManifest.xml`](android/app/src/main/AndroidManifest.xml): Declares `android.permission.TRANSMIT_IR` and optional `android.hardware.consumerir` (`required="false"`).
- [`android/app/src/main/kotlin/com/example/antvbgone/MainActivity.kt`](android/app/src/main/kotlin/com/example/antvbgone/MainActivity.kt): `MethodChannel("com.tvbgone/ir")` exposing:
  - `hasIrEmitter` -> `Boolean`
  - `getCarrierFrequencies` -> `List<List<Int>>` (`[minHz, maxHz]` pairs)
  - `transmit` -> accepts `frequency` (`Int`) and `pattern` (`IntArray` of alternating ON/OFF microsecond durations; also accepts `List<*>`)
- [`tool/fetch_codes.py`](tool/fetch_codes.py): Standalone database fetcher, decompressor, deduplicator, and prioritizer.
- [`assets/tv_codes.json`](assets/tv_codes.json): Raw microsecond ON/OFF pulse arrays (even length, ending on an OFF space) and carrier frequencies.
- [`lib/services/ir_controller.dart`](lib/services/ir_controller.dart): `IrController` (`ChangeNotifier`) handling isolate JSON loading (`compute()`), hardware checks, frequency filtering, Quick/Full sweep modes, brand/alias search, cancellable sweeps & quick-fire execution, elapsed timing, and haptic callbacks.
- [`lib/main.dart`](lib/main.dart): Dark-mode Material 3 single-screen UI (uses `package:material_ui/material_ui.dart`) with `CustomScrollView` + `SliverList.builder` for smooth scrolling across all 307 codes.
- [`test/widget_test.dart`](test/widget_test.dart): Unit and widget tests covering frequency filtering, Quick vs Full sweep modes, cancellation, quick-fire, isolate loading of the 307-code asset, alias search, and UI state updates.

## Requirements

- Android device with a built-in IR blaster (the app still launches in preview mode on devices/emulators without one)
- Flutter SDK (`>=3.47.0`) and Dart SDK (`^3.14.3`)
- Android SDK / JDK 17+ (built with JDK 21)
- Python 3 (only needed to re-run `tool/fetch_codes.py`)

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

- **Panasonic / non-slot frequencies showing "Out of range" on some phones**: Some Android IR blasters report discrete carrier frequency slots (e.g., `30, 33, 36, 38, 40, 56 kHz`) without a `37 kHz` slot (or rarer carrier frequencies from `WORLD_IR_CODES.h` like `41.7 kHz` / `45.5 kHz`). `IrController` strictly filters against the ranges returned by `getCarrierFrequencies()`.
- **Regional Indian brands & Bluetooth remotes**: Brands without verified dedicated public TV power entries in Flipper-IRDB or `probonopd/irdb` (e.g., `Micromax`, `Videocon`, `Onida`, `BPL`, `Sansui`, `Kodak`, `Realme`, `Motorola`, `Nokia`) aren't given fabricated hex codes; use the **Full Universal Sweep** or **TV-B-Gone (NA/Asia)** / **EU** groups for them. Many newer smart TVs also ship Bluetooth-first remotes with varying IR receiver support.
