import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Top-level JSON decoder executed inside a Dart isolate via [compute].
List<IrCode> _parseIrCodesJson(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! List) {
    throw const FormatException('IR database root must be a JSON array.');
  }
  return List<IrCode>.unmodifiable(
    decoded.map((dynamic item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException(
          'Each IR database entry must be a JSON object.',
        );
      }
      return IrCode.fromJson(item);
    }),
  );
}

/// Sweep coverage mode for [IrController].
enum IrSweepMode {
  /// First supported power code from each of the top 25 priority brands.
  quickTop25,

  /// Every hardware-supported unique code in the full database.
  fullUniversal,
}

/// A single infrared power code entry loaded from `assets/tv_codes.json`.
@immutable
class IrCode {
  const IrCode({
    required this.brand,
    required this.protocol,
    required this.frequencyHz,
    required this.pattern,
  });

  factory IrCode.fromJson(Map<String, dynamic> json) {
    final brand = json['brand'];
    final protocol = json['protocol'];
    final frequencyHz = json['frequencyHz'];
    final rawPattern = json['pattern'];

    if (brand is! String || brand.isEmpty) {
      throw const FormatException('Each IR code must have a non-empty brand.');
    }
    if (protocol is! String || protocol.isEmpty) {
      throw const FormatException(
        'Each IR code must have a non-empty protocol.',
      );
    }
    if (frequencyHz is! int || frequencyHz <= 0) {
      throw const FormatException(
        'Each IR code must have a positive integer frequencyHz.',
      );
    }
    if (rawPattern is! List || rawPattern.isEmpty) {
      throw const FormatException(
        'Each IR code must have a non-empty pattern list.',
      );
    }

    final pattern = List<int>.unmodifiable(
      rawPattern.map((dynamic value) {
        if (value is! int || value <= 0) {
          throw const FormatException(
            'IR pattern entries must be positive integers (microseconds).',
          );
        }
        return value;
      }),
    );

    return IrCode(
      brand: brand,
      protocol: protocol,
      frequencyHz: frequencyHz,
      pattern: pattern,
    );
  }

  final String brand;
  final String protocol;
  final int frequencyHz;
  final List<int> pattern;

  double get frequencyKhz => frequencyHz / 1000.0;

  int get totalDurationUs => pattern.fold(0, (sum, value) => sum + value);

  String get shortProtocol {
    final divider = protocol.indexOf('·');
    return (divider == -1 ? protocol : protocol.substring(0, divider)).trim();
  }

  String get formattedKhz {
    final khz = frequencyKhz;
    if (khz == khz.roundToDouble()) {
      return '${khz.round()} kHz';
    }
    return '${khz.toStringAsFixed(1)} kHz';
  }
}

/// Carrier frequency range (inclusive) reported by Android's `ConsumerIrManager`.
@immutable
class CarrierFrequencyRange {
  const CarrierFrequencyRange({required this.minHz, required this.maxHz});

  final int minHz;
  final int maxHz;

  bool contains(int frequencyHz) =>
      frequencyHz >= minHz && frequencyHz <= maxHz;

  String get formattedKhz {
    final minLabel = _formatKhzValue(minHz);
    final maxLabel = _formatKhzValue(maxHz);
    return minHz == maxHz ? '$minLabel kHz' : '$minLabel–$maxLabel kHz';
  }

  static String _formatKhzValue(int hz) {
    final khz = hz / 1000.0;
    return khz == khz.roundToDouble()
        ? khz.round().toString()
        : khz.toStringAsFixed(1);
  }
}

/// High-level lifecycle and transmission status of [IrController].
enum IrStatus {
  initializing,
  idle,
  sweeping,
  quickFiring,
  completed,
  error,
}

/// Immutable UI snapshot emitted by [IrController].
@immutable
class IrSweepState {
  const IrSweepState({
    required this.status,
    required this.isInitialized,
    required this.hasEmitter,
    required this.sweepMode,
    required this.supportedRanges,
    required this.allCodes,
    required this.supportedCodes,
    required this.currentIndex,
    required this.totalCount,
    required this.currentCode,
    required this.elapsed,
    required this.hapticsEnabled,
    this.interTransmitDelay = const Duration(milliseconds: 150),
    this.lastError,
    this.lastQuickFireBrand,
    this.activeSweepMode,
  });

  const IrSweepState.initial()
    : status = IrStatus.initializing,
      isInitialized = false,
      hasEmitter = false,
      sweepMode = IrSweepMode.quickTop25,
      supportedRanges = const [],
      allCodes = const [],
      supportedCodes = const [],
      currentIndex = 0,
      totalCount = 0,
      currentCode = null,
      elapsed = Duration.zero,
      hapticsEnabled = true,
      interTransmitDelay = const Duration(milliseconds: 150),
      lastError = null,
      lastQuickFireBrand = null,
      activeSweepMode = null;

  /// Brands whose verified Flipper-IRDB power code is pulse-identical to
  /// another brand already kept after global deduplication.
  static const Map<String, String> verifiedSharedAliases = {
    'Haier': 'LG',
    'Thomson': 'TCL',
  };

  final IrStatus status;
  final bool isInitialized;
  final bool hasEmitter;
  final IrSweepMode sweepMode;
  final List<CarrierFrequencyRange> supportedRanges;
  final List<IrCode> allCodes;
  final List<IrCode> supportedCodes;

  /// 1-based index of the code currently being transmitted (0 when idle).
  final int currentIndex;
  final int totalCount;
  final IrCode? currentCode;
  final Duration elapsed;
  final bool hapticsEnabled;
  final Duration interTransmitDelay;
  final String? lastError;
  final String? lastQuickFireBrand;
  final IrSweepMode? activeSweepMode;

  bool get isActive =>
      status == IrStatus.sweeping || status == IrStatus.quickFiring;

  bool get isSweeping => status == IrStatus.sweeping;

  bool get isQuickFiring => status == IrStatus.quickFiring;

  String? get currentBrand => currentCode?.brand;

  int get filteredOutCount => allCodes.length - supportedCodes.length;

  /// Up to 25 codes: 1 primary supported code per distinct brand in priority order.
  List<IrCode> get quickSweepCodes {
    const maxQuickCodes = 25;
    final picked = <IrCode>[];
    final seenBrands = <String>{};

    for (final code in supportedCodes) {
      if (code.brand.startsWith('TV-B-Gone')) continue;
      if (seenBrands.add(code.brand)) {
        picked.add(code);
        if (picked.length == maxQuickCodes) {
          return List<IrCode>.unmodifiable(picked);
        }
      }
    }

    if (picked.length < maxQuickCodes) {
      for (final code in supportedCodes) {
        if (!code.brand.startsWith('TV-B-Gone') || picked.contains(code)) {
          continue;
        }
        picked.add(code);
        if (picked.length == maxQuickCodes) break;
      }
    }
    return List<IrCode>.unmodifiable(picked);
  }

  List<IrCode> codesForMode(IrSweepMode mode) =>
      mode == IrSweepMode.quickTop25 ? quickSweepCodes : supportedCodes;

  List<IrCode> get activeModeCodes => codesForMode(sweepMode);

  int estimatedSecondsForMode(IrSweepMode mode) {
    final codes = codesForMode(mode);
    if (codes.isEmpty) return 0;
    final frameUs = codes.fold<int>(0, (sum, c) => sum + c.totalDurationUs);
    final delayMs = (codes.length - 1) * interTransmitDelay.inMilliseconds;
    final totalMs = (frameUs / 1000.0) + delayMs;
    return (totalMs / 1000.0).ceil();
  }

  double get progress {
    if (totalCount <= 0) return 0.0;
    return (currentIndex / totalCount).clamp(0.0, 1.0);
  }

  List<String> get uniqueBrands {
    final seen = <String>{};
    final ordered = <String>[];
    for (final code in allCodes) {
      if (seen.add(code.brand)) {
        ordered.add(code.brand);
      }
    }
    return List<String>.unmodifiable(ordered);
  }

  /// Filters brands by name, protocol text, or verified shared-code alias.
  List<String> filterBrands(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return uniqueBrands;

    final aliasTargets = <String>{};
    for (final entry in verifiedSharedAliases.entries) {
      if (entry.key.toLowerCase().contains(trimmed)) {
        aliasTargets.add(entry.value);
      }
    }

    return uniqueBrands
        .where((brand) {
          if (brand.toLowerCase().contains(trimmed)) return true;
          if (aliasTargets.contains(brand)) return true;
          return allCodes.any(
            (c) =>
                c.brand == brand && c.protocol.toLowerCase().contains(trimmed),
          );
        })
        .toList(growable: false);
  }

  /// Returns the alias label if [query] matched [brand] through a shared code.
  String? matchedAliasFor(String brand, String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty || brand.toLowerCase().contains(trimmed)) return null;
    for (final entry in verifiedSharedAliases.entries) {
      if (entry.value == brand && entry.key.toLowerCase().contains(trimmed)) {
        return entry.key;
      }
    }
    return null;
  }

  List<IrCode> allCodesForBrand(String brand) =>
      allCodes.where((c) => c.brand == brand).toList(growable: false);

  List<IrCode> supportedCodesForBrand(String brand) =>
      supportedCodes.where((c) => c.brand == brand).toList(growable: false);

  String get formattedFrequencyRanges {
    if (supportedRanges.isEmpty) {
      return hasEmitter ? 'Range not reported by hardware' : 'Unavailable';
    }
    return supportedRanges.map((r) => r.formattedKhz).join(' · ');
  }

  String get formattedElapsed {
    final totalTenths = elapsed.inMilliseconds ~/ 100;
    final tenths = totalTenths % 10;
    final totalSeconds = totalTenths ~/ 10;
    final seconds = totalSeconds % 60;
    final minutes = totalSeconds ~/ 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return '$mm:$ss.$tenths';
  }

  IrSweepState copyWith({
    IrStatus? status,
    bool? isInitialized,
    bool? hasEmitter,
    IrSweepMode? sweepMode,
    List<CarrierFrequencyRange>? supportedRanges,
    List<IrCode>? allCodes,
    List<IrCode>? supportedCodes,
    int? currentIndex,
    int? totalCount,
    IrCode? currentCode,
    bool clearCurrentCode = false,
    Duration? elapsed,
    bool? hapticsEnabled,
    Duration? interTransmitDelay,
    String? lastError,
    bool clearLastError = false,
    String? lastQuickFireBrand,
    bool clearLastQuickFireBrand = false,
    IrSweepMode? activeSweepMode,
    bool clearActiveSweepMode = false,
  }) {
    return IrSweepState(
      status: status ?? this.status,
      isInitialized: isInitialized ?? this.isInitialized,
      hasEmitter: hasEmitter ?? this.hasEmitter,
      sweepMode: sweepMode ?? this.sweepMode,
      supportedRanges: supportedRanges ?? this.supportedRanges,
      allCodes: allCodes ?? this.allCodes,
      supportedCodes: supportedCodes ?? this.supportedCodes,
      currentIndex: currentIndex ?? this.currentIndex,
      totalCount: totalCount ?? this.totalCount,
      currentCode: clearCurrentCode ? null : (currentCode ?? this.currentCode),
      elapsed: elapsed ?? this.elapsed,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      interTransmitDelay: interTransmitDelay ?? this.interTransmitDelay,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      lastQuickFireBrand: clearLastQuickFireBrand
          ? null
          : (lastQuickFireBrand ?? this.lastQuickFireBrand),
      activeSweepMode: clearActiveSweepMode
          ? null
          : (activeSweepMode ?? this.activeSweepMode),
    );
  }
}

/// Manages native IR emitter checks, frequency filtering, and cancellable sweeps.
class IrController extends ChangeNotifier {
  IrController({
    MethodChannel? channel,
    AssetBundle? assetBundle,
    Duration interTransmitDelay = const Duration(milliseconds: 150),
    Future<void> Function()? hapticCallback,
    String codesAssetPath = 'assets/tv_codes.json',
  }) : _channel = channel ?? const MethodChannel(channelName),
       _assetBundle = assetBundle ?? rootBundle,
       _hapticCallback = hapticCallback ?? HapticFeedback.lightImpact,
       // ignore: prefer_initializing_formals
       _interTransmitDelay = interTransmitDelay,
       // ignore: prefer_initializing_formals
       _codesAssetPath = codesAssetPath;

  static const String channelName = 'com.tvbgone/ir';

  final MethodChannel _channel;
  final AssetBundle _assetBundle;
  final Duration _interTransmitDelay;
  final Future<void> Function() _hapticCallback;
  final String _codesAssetPath;

  IrSweepState _state = const IrSweepState.initial();
  IrSweepState get state => _state;

  int _runId = 0;
  bool _disposed = false;
  Stopwatch? _stopwatch;
  Timer? _elapsedTimer;
  Timer? _delayTimer;
  Completer<void>? _delayCompleter;

  /// Loads `assets/tv_codes.json` in an isolate, checks hardware IR support,
  /// and filters codes against reported carrier frequencies.
  Future<void> initialize() async {
    _emit(
      _state.copyWith(
        status: IrStatus.initializing,
        clearLastError: true,
        clearCurrentCode: true,
        clearLastQuickFireBrand: true,
        clearActiveSweepMode: true,
        currentIndex: 0,
        totalCount: 0,
        elapsed: Duration.zero,
        interTransmitDelay: _interTransmitDelay,
      ),
    );

    List<IrCode> loadedCodes = const [];
    String? loadError;

    try {
      final rawJson = await _assetBundle.loadString(_codesAssetPath);
      loadedCodes = await compute(_parseIrCodesJson, rawJson);
    } catch (e) {
      loadError = 'Failed to load TV IR database: $e';
    }

    var hasEmitter = false;
    var ranges = const <CarrierFrequencyRange>[];
    String? hardwareError;

    try {
      hasEmitter = (await _channel.invokeMethod<bool>('hasIrEmitter')) ?? false;
      if (hasEmitter) {
        ranges = await _queryCarrierFrequencies();
      }
    } on MissingPluginException {
      hasEmitter = false;
      ranges = const [];
    } on PlatformException catch (e) {
      hasEmitter = false;
      ranges = const [];
      hardwareError = e.message ?? 'Unable to query Android IR hardware.';
    } catch (e) {
      hasEmitter = false;
      ranges = const [];
      hardwareError = 'Unable to query Android IR hardware: $e';
    }

    final filteredCodes = _filterCodesByRanges(loadedCodes, ranges);
    final combinedError = loadError ?? hardwareError;
    final nextState = _state.copyWith(
      status: loadError != null ? IrStatus.error : IrStatus.idle,
      isInitialized: true,
      hasEmitter: hasEmitter,
      supportedRanges: ranges,
      allCodes: loadedCodes,
      supportedCodes: filteredCodes,
      currentIndex: 0,
      clearCurrentCode: true,
      elapsed: Duration.zero,
      interTransmitDelay: _interTransmitDelay,
      lastError: combinedError,
      clearLastError: combinedError == null,
    );

    _emit(nextState.copyWith(totalCount: nextState.activeModeCodes.length));
  }

  /// Selects between [IrSweepMode.quickTop25] and [IrSweepMode.fullUniversal].
  void setSweepMode(IrSweepMode mode) {
    if (_state.isActive || _state.sweepMode == mode) return;
    final next = _state.copyWith(sweepMode: mode);
    _emit(
      next.copyWith(
        totalCount: next.activeModeCodes.length,
        currentIndex: 0,
        clearCurrentCode: true,
        clearLastQuickFireBrand: true,
        clearActiveSweepMode: true,
        status: next.status == IrStatus.completed ? IrStatus.idle : next.status,
        elapsed: Duration.zero,
      ),
    );
  }

  /// Toggles haptic feedback triggered on each IR pulse.
  void setHapticsEnabled(bool enabled) {
    if (_state.hapticsEnabled == enabled) return;
    _emit(_state.copyWith(hapticsEnabled: enabled));
  }

  /// Starts a cancellable sweep using [mode] (defaults to current `sweepMode`).
  Future<void> startSweep({IrSweepMode? mode}) async {
    if (!_state.isInitialized || _state.isActive) return;

    if (!_state.hasEmitter) {
      _emit(
        _state.copyWith(
          status: IrStatus.error,
          lastError: 'No built-in IR emitter detected on this device.',
        ),
      );
      return;
    }

    final targetMode = mode ?? _state.sweepMode;
    final codes = _state.codesForMode(targetMode);
    if (codes.isEmpty) {
      _emit(
        _state.copyWith(
          status: IrStatus.error,
          lastError: 'No IR codes match this device\'s carrier frequency range.',
        ),
      );
      return;
    }

    await _runSequence(
      codes: codes,
      mode: IrStatus.sweeping,
      sweepModeUsed: targetMode,
      quickFireBrandLabel: null,
    );
  }

  /// Immediately fires all supported power codes for a single [brand].
  Future<void> quickFireBrand(String brand) async {
    if (!_state.isInitialized) return;

    if (!_state.hasEmitter) {
      _emit(
        _state.copyWith(
          status: IrStatus.error,
          lastError: 'No built-in IR emitter detected on this device.',
        ),
      );
      return;
    }

    final codes = _state.supportedCodesForBrand(brand);
    if (codes.isEmpty) {
      _emit(
        _state.copyWith(
          status: IrStatus.error,
          lastError:
              '$brand codes are outside this device\'s supported kHz range.',
        ),
      );
      return;
    }

    if (_state.isActive) {
      _cancelPendingRun();
    }

    await _runSequence(
      codes: codes,
      mode: IrStatus.quickFiring,
      sweepModeUsed: null,
      quickFireBrandLabel: brand,
    );
  }

  /// Immediately cancels any running sweep or quick-fire transmission.
  void stopSweep() {
    if (!_state.isActive) return;
    _cancelPendingRun();

    _emit(
      _state.copyWith(
        status: IrStatus.idle,
        currentIndex: 0,
        totalCount: _state.activeModeCodes.length,
        clearCurrentCode: true,
        clearLastQuickFireBrand: true,
        clearActiveSweepMode: true,
        elapsed: Duration.zero,
      ),
    );
  }

  Future<void> _runSequence({
    required List<IrCode> codes,
    required IrStatus mode,
    required IrSweepMode? sweepModeUsed,
    required String? quickFireBrandLabel,
  }) async {
    final runId = ++_runId;
    final stopwatch = Stopwatch()..start();
    _stopwatch = stopwatch;
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_isCancelled(runId)) return;
      _emit(_state.copyWith(elapsed: stopwatch.elapsed));
    });

    String? runError;
    var abortedByHardware = false;

    for (var i = 0; i < codes.length; i++) {
      if (_isCancelled(runId)) break;

      final code = codes[i];
      _emit(
        _state.copyWith(
          status: mode,
          sweepMode: sweepModeUsed ?? _state.sweepMode,
          activeSweepMode: sweepModeUsed,
          clearActiveSweepMode: sweepModeUsed == null,
          currentIndex: i + 1,
          totalCount: codes.length,
          currentCode: code,
          elapsed: stopwatch.elapsed,
          clearLastError: i == 0,
          lastQuickFireBrand: quickFireBrandLabel,
          clearLastQuickFireBrand: quickFireBrandLabel == null,
        ),
      );

      if (_state.hapticsEnabled) {
        unawaited(_triggerHapticSafely());
      }

      try {
        await _channel.invokeMethod<bool>('transmit', <String, Object>{
          'frequency': code.frequencyHz,
          'pattern': Int32List.fromList(code.pattern),
        });
      } on PlatformException catch (e) {
        runError = e.message ?? 'Transmit error (${e.code}).';
        if (e.code == 'NO_IR_EMITTER' || e.code == 'PERMISSION_DENIED') {
          abortedByHardware = true;
          break;
        }
      } on MissingPluginException {
        runError = 'IR platform channel is unavailable on this platform.';
        abortedByHardware = true;
        break;
      }

      if (_isCancelled(runId)) break;

      if (i < codes.length - 1) {
        await _cancellableDelay(_interTransmitDelay, runId);
      }
    }

    if (_isCancelled(runId)) return;

    stopwatch.stop();
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _stopwatch = null;

    _emit(
      _state.copyWith(
        status: abortedByHardware ? IrStatus.error : IrStatus.completed,
        elapsed: stopwatch.elapsed,
        clearCurrentCode: true,
        lastError: runError,
        clearLastError: runError == null,
        lastQuickFireBrand: quickFireBrandLabel,
        clearLastQuickFireBrand: quickFireBrandLabel == null,
        activeSweepMode: sweepModeUsed,
        clearActiveSweepMode: sweepModeUsed == null,
        currentIndex: abortedByHardware ? _state.currentIndex : codes.length,
        totalCount: codes.length,
      ),
    );
  }

  Future<List<CarrierFrequencyRange>> _queryCarrierFrequencies() async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
      'getCarrierFrequencies',
    );
    if (raw == null || raw.isEmpty) {
      return const [];
    }

    final ranges = <CarrierFrequencyRange>[];
    for (final entry in raw) {
      if (entry is List && entry.length >= 2) {
        final min = entry[0];
        final max = entry[1];
        if (min is int && max is int && min > 0 && max >= min) {
          ranges.add(CarrierFrequencyRange(minHz: min, maxHz: max));
        }
      }
    }
    return List<CarrierFrequencyRange>.unmodifiable(ranges);
  }

  List<IrCode> _filterCodesByRanges(
    List<IrCode> codes,
    List<CarrierFrequencyRange> ranges,
  ) {
    if (ranges.isEmpty) {
      return codes;
    }
    return List<IrCode>.unmodifiable(
      codes.where(
        (code) => ranges.any((range) => range.contains(code.frequencyHz)),
      ),
    );
  }

  Future<void> _cancellableDelay(Duration duration, int runId) {
    if (_isCancelled(runId) || duration <= Duration.zero) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _delayCompleter = completer;
    _delayTimer?.cancel();
    _delayTimer = Timer(duration, () {
      _delayTimer = null;
      if (!completer.isCompleted) {
        completer.complete();
      }
      if (identical(_delayCompleter, completer)) {
        _delayCompleter = null;
      }
    });
    return completer.future;
  }

  void _cancelPendingRun() {
    _runId++;
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _stopwatch?.stop();
    _stopwatch = null;
    _delayTimer?.cancel();
    _delayTimer = null;
    final completer = _delayCompleter;
    _delayCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<void> _triggerHapticSafely() async {
    try {
      await _hapticCallback();
    } catch (_) {
      // Ignore haptic failures on devices without vibrator support.
    }
  }

  bool _isCancelled(int runId) => _disposed || runId != _runId;

  void _emit(IrSweepState nextState) {
    if (_disposed) return;
    _state = nextState;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelPendingRun();
    super.dispose();
  }
}
