# TV-B-Gone (Android)

A Flutter Android app that acts as a universal TV-B-Gone using a phone's built-in IR blaster via Android's native [`ConsumerIrManager`](https://developer.android.com/reference/android/hardware/ConsumerIrManager) — no third-party IR plugins required.

## Features

- **Native Kotlin IR Bridge (`com.tvbgone/ir`)**: Talks directly to `ConsumerIrManager` from `MainActivity.kt` with input/duration validation and off-main-thread transmission so the UI stays responsive.
- **Hardware Capability Detection**: Checks `hasIrEmitter()` and queries supported carrier frequency ranges at startup, automatically filtering out codes outside what the hardware reports.
- **Cancellable Power Sweep**: Cycles through supported TV power codes with a `150 ms` gap between frames, animated progress ring, live brand/index/elapsed readout, instant cancellation, and optional haptic feedback per pulse.
- **One-Tap Quick Fire**: Trigger any individual brand immediately from the chip grid, or switch to **Details** view to inspect exact protocols, hex codes, and carrier frequencies.
- **Dark Material 3 UI**: Single-screen interface with status banner (emitter state, reported kHz ranges, filtered count) and custom Android legacy + adaptive launcher icons.

## Supported TV Brands & Protocols

Defined in [`assets/tv_codes.json`](assets/tv_codes.json) (18 codes across 11 brands):

| Brand | Protocol | Carrier | Codes Included |
| --- | --- | --- | --- |
| Samsung | NECx2 | 38 kHz | Power Toggle (`0xE0E040BF`), Power Off (`0xE0E019E6`) |
| LG | NEC | 38 kHz | Power Toggle (`0x20DF10EF`), Power Off (`0x20DFA35C`) |
| Sony | SIRC 12-bit (2-frame burst) | 40 kHz | Power Toggle (`0xA90`), Power Off (`0xF50`) |
| Xiaomi / Mi | NEC | 38 kHz | Power Toggle (`0x40BF10EF`) |
| Redmi TV | NEC | 38 kHz | Power Toggle (`0x00FF08F7`) |
| OnePlus TV | NEC | 38 kHz | Power Toggle (`0x00FF45BA`) |
| TCL | NEC | 38 kHz | Power Toggle (`0x57E318E7`), Power Off (`0x57E3E817`) |
| Hisense | NEC | 38 kHz | Power Toggle (`0x04FB708F`), Power Off (`0x04FB728D`) |
| Vu | NEC | 38 kHz | Power Toggle (`0x10EFEB14`) |
| Panasonic | Panasonic 48-bit (Kaseikyo) | 37 kHz | Power Toggle (`0x40040100BCBD`), Power Off (`0x40040100FCFD`) |
| Philips | RC5 / RC6 Mode 0 | 36 kHz | RC5 Power Toggle (`0x0C`), RC6 Power Toggle (`0x0C`) |

## Architecture

- [`android/app/src/main/AndroidManifest.xml`](android/app/src/main/AndroidManifest.xml): Declares `android.permission.TRANSMIT_IR` and optional `android.hardware.consumerir` (`required="false"`).
- [`android/app/src/main/kotlin/com/example/antvbgone/MainActivity.kt`](android/app/src/main/kotlin/com/example/antvbgone/MainActivity.kt): `MethodChannel("com.tvbgone/ir")` exposing:
  - `hasIrEmitter` -> `Boolean`
  - `getCarrierFrequencies` -> `List<List<Int>>` (`[minHz, maxHz]` pairs)
  - `transmit` -> accepts `frequency` (`Int`) and `pattern` (`IntArray` of alternating ON/OFF microsecond durations; also accepts `List<*>`)
- [`assets/tv_codes.json`](assets/tv_codes.json): Raw microsecond ON/OFF pulse arrays (even length, ending on an OFF space) and carrier frequencies.
- [`lib/services/ir_controller.dart`](lib/services/ir_controller.dart): `IrController` (`ChangeNotifier`) handling asset loading, hardware checks, frequency-range filtering, cancellable sweep & quick-fire execution, elapsed timing, and haptic callbacks.
- [`lib/main.dart`](lib/main.dart): Dark-mode Material 3 single-screen UI (uses `package:material_ui/material_ui.dart`).
- [`test/widget_test.dart`](test/widget_test.dart): Unit and widget tests covering frequency filtering, sweep order/haptics, cancellation, quick-fire, bundled JSON validation, and UI state updates.

## Requirements

- Android device with a built-in IR blaster (the app still launches in preview mode on devices/emulators without one)
- Flutter SDK (`>=3.47.0`) and Dart SDK (`^3.14.3`)
- Android SDK / JDK 17+ (built with JDK 21)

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

- **Panasonic showing "Out of range" on some phones**: Some Android IR blasters report discrete carrier frequency slots (e.g., `30, 33, 36, 38, 40, 56 kHz`) without a `37 kHz` slot. Because `IrController` strictly filters against the ranges returned by `getCarrierFrequencies()`, Panasonic (`37000 Hz`) is hidden/disabled on those devices.
- **Smart TVs with Bluetooth remotes**: Many newer Xiaomi, Redmi, and OnePlus TVs ship Bluetooth-first remotes and may vary in IR receiver behavior or use alternate OEM code sets across chassis revisions.
