import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

// ---------------------------------------------------------------------------
// Top-level isolate JSON decoders (used via compute())
// ---------------------------------------------------------------------------

List<IrCategorySummary> _parseIndexJson(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('IR index root must be a JSON object.');
  }
  final rawCategories = decoded['categories'];
  if (rawCategories is! List) {
    throw const FormatException('IR index must contain a categories list.');
  }
  return List<IrCategorySummary>.unmodifiable(
    rawCategories.map((dynamic entry) {
      if (entry is! Map<String, dynamic>) {
        throw const FormatException('Category summary must be a JSON object.');
      }
      return IrCategorySummary.fromJson(entry);
    }),
  );
}

List<IrSweepEntry> _parsePowerSweepJson(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! List) {
    throw const FormatException('Power sweep root must be a JSON array.');
  }
  return List<IrSweepEntry>.unmodifiable(
    decoded.map((dynamic entry) {
      if (entry is! Map<String, dynamic>) {
        throw const FormatException('Power sweep entry must be a JSON object.');
      }
      return IrSweepEntry.fromJson(entry);
    }),
  );
}

IrCategoryData _parseCategoryJson(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Category file root must be a JSON object.');
  }

  final categoryId = decoded['category'] as String? ?? '';
  final categoryName = decoded['name'] as String? ?? categoryId;

  final rawPatterns = decoded['patterns'];
  if (rawPatterns is! List) {
    throw const FormatException('Category file must contain a patterns list.');
  }
  final patternPool = List<List<int>>.generate(rawPatterns.length, (i) {
    final row = rawPatterns[i];
    if (row is! List) {
      throw const FormatException('Each pattern pool entry must be a list.');
    }
    return List<int>.unmodifiable(row.cast<int>());
  }, growable: false);

  final rawBrands = decoded['brands'];
  if (rawBrands is! List) {
    throw const FormatException('Category file must contain a brands list.');
  }

  final brands = <IrBrandGroup>[];
  for (final dynamic b in rawBrands) {
    if (b is! Map<String, dynamic>) continue;
    final brandName = b['name'] as String? ?? 'Unknown';
    final rawModels = b['models'];
    if (rawModels is! List) continue;

    final models = <IrDeviceModel>[];
    for (final dynamic m in rawModels) {
      if (m is! Map<String, dynamic>) continue;
      final modelName = m['name'] as String? ?? 'Unnamed';
      final rawCmds = m['commands'];
      if (rawCmds is! List) continue;

      final commands = <IrCommand>[];
      for (final dynamic c in rawCmds) {
        if (c is! Map<String, dynamic>) continue;
        final pid = c['patternId'];
        if (pid is! int || pid < 0 || pid >= patternPool.length) continue;
        final freq = c['frequencyHz'];
        if (freq is! int || freq <= 0) continue;
        commands.add(
          IrCommand(
            name: c['name'] as String? ?? 'Key',
            protocol: c['protocol'] as String? ?? 'RAW',
            frequencyHz: freq,
            pattern: patternPool[pid],
          ),
        );
      }
      if (commands.isNotEmpty) {
        models.add(
          IrDeviceModel(
            name: modelName,
            commands: List<IrCommand>.unmodifiable(commands),
          ),
        );
      }
    }
    if (models.isNotEmpty) {
      brands.add(
        IrBrandGroup(
          name: brandName,
          models: List<IrDeviceModel>.unmodifiable(models),
        ),
      );
    }
  }

  return IrCategoryData(
    categoryId: categoryId,
    name: categoryName,
    brands: List<IrBrandGroup>.unmodifiable(brands),
  );
}

// ---------------------------------------------------------------------------
// Immutable models
// ---------------------------------------------------------------------------

String _formatKhz(int hz) {
  final khz = hz / 1000.0;
  return khz == khz.roundToDouble()
      ? '${khz.round()} kHz'
      : '${khz.toStringAsFixed(1)} kHz';
}

final RegExp _powerNameRe = RegExp(
  r'(power|pwr|standby|on/off|off/on)',
  caseSensitive: false,
);
final RegExp _powerOnOnlyRe = RegExp(
  r'(?:power|pwr)[_\s-]*on(?![a-z])',
  caseSensitive: false,
);

bool _isPowerCommandName(String name, String categoryId) {
  if (_powerNameRe.hasMatch(name)) {
    return !(_powerOnOnlyRe.hasMatch(name) &&
        !name.toLowerCase().contains('off'));
  }
  final lower = name.toLowerCase().trim();
  if (lower == 'off' ||
      lower == 'turn off' ||
      lower == 'power off' ||
      lower == 'sleep' ||
      lower == 'shut down' ||
      lower == 'shutdown') {
    return true;
  }
  return categoryId == 'tvs' && lower == 'open';
}

String _patternSignature(int frequencyHz, List<int> pattern) {
  final bodyLen = pattern.length >= 2 ? pattern.length - 1 : pattern.length;
  final buffer = StringBuffer('$frequencyHz:');
  for (var i = 0; i < bodyLen; i++) {
    if (i > 0) buffer.write(',');
    final q = (pattern[i] / 50).round();
    buffer.write(q < 1 ? 1 : q);
  }
  return buffer.toString();
}

/// Lightweight manifest entry loaded from `assets/ir_db/index.json`.
@immutable
class IrCategorySummary {
  const IrCategorySummary({
    required this.id,
    required this.name,
    required this.icon,
    required this.deviceCount,
    required this.brandCount,
    required this.commandCount,
    required this.uniquePatterns,
    required this.powerSweepCount,
    required this.brands,
  });

  factory IrCategorySummary.fromJson(Map<String, dynamic> json) {
    final rawBrands = json['brands'];
    return IrCategorySummary(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      icon: json['icon'] as String? ?? 'devices_other',
      deviceCount: json['deviceCount'] as int? ?? 0,
      brandCount: json['brandCount'] as int? ?? 0,
      commandCount: json['commandCount'] as int? ?? 0,
      uniquePatterns: json['uniquePatterns'] as int? ?? 0,
      powerSweepCount: json['powerSweepCount'] as int? ?? 0,
      brands: rawBrands is List
          ? List<String>.unmodifiable(rawBrands.whereType<String>())
          : const [],
    );
  }

  final String id;
  final String name;
  final String icon;
  final int deviceCount;
  final int brandCount;
  final int commandCount;
  final int uniquePatterns;
  final int powerSweepCount;
  final List<String> brands;

  String get categoryAssetPath => 'assets/ir_db/categories/$id.json';
  String get powerSweepAssetPath => 'assets/ir_db/power_sweeps/$id.json';
}

/// A single compiled remote button command ready for `ConsumerIrManager`.
@immutable
class IrCommand {
  const IrCommand({
    required this.name,
    required this.protocol,
    required this.frequencyHz,
    required this.pattern,
  });

  final String name;
  final String protocol;
  final int frequencyHz;
  final List<int> pattern;

  String get formattedKhz => _formatKhz(frequencyHz);
  int get totalDurationUs => pattern.fold(0, (sum, v) => sum + v);
}

/// A single remote model inside a brand.
@immutable
class IrDeviceModel {
  const IrDeviceModel({required this.name, required this.commands});

  final String name;
  final List<IrCommand> commands;
}

/// All compiled models belonging to one brand inside a category.
@immutable
class IrBrandGroup {
  const IrBrandGroup({required this.name, required this.models});

  final String name;
  final List<IrDeviceModel> models;

  int get commandCount => models.fold(0, (sum, m) => sum + m.commands.length);

  /// Returns deduplicated power/off entries across every model of this brand,
  /// falling back to all unique commands if none are named like a power key.
  List<IrSweepEntry> uniqueSweepEntries({required String categoryId}) {
    final powerCandidates = <IrSweepEntry>[];
    final allCandidates = <IrSweepEntry>[];

    for (final model in models) {
      for (final cmd in model.commands) {
        final entry = IrSweepEntry(
          brand: name,
          model: model.name,
          name: cmd.name,
          protocol: cmd.protocol,
          frequencyHz: cmd.frequencyHz,
          pattern: cmd.pattern,
        );
        allCandidates.add(entry);
        if (_isPowerCommandName(cmd.name, categoryId)) {
          powerCandidates.add(entry);
        }
      }
    }

    final pool = powerCandidates.isNotEmpty ? powerCandidates : allCandidates;
    pool.sort((a, b) {
      int rank(IrSweepEntry e) {
        final l = e.name.toLowerCase();
        if (l.contains('off') && !l.contains('on')) return 0;
        if (l == 'power') return 1;
        return 2;
      }

      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return a.model.toLowerCase().compareTo(b.model.toLowerCase());
    });

    final seen = <String>{};
    final result = <IrSweepEntry>[];
    for (final entry in pool) {
      final sig = _patternSignature(entry.frequencyHz, entry.pattern);
      if (seen.add(sig)) {
        result.add(entry);
      }
    }
    return List<IrSweepEntry>.unmodifiable(result);
  }
}

/// Lazy-loaded full category payload containing brand -> model -> command maps.
@immutable
class IrCategoryData {
  const IrCategoryData({
    required this.categoryId,
    required this.name,
    required this.brands,
  });

  final String categoryId;
  final String name;
  final List<IrBrandGroup> brands;

  /// Filters brands and nested models matching [query] (brand or model name).
  List<IrBrandGroup> filterBrands(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return brands;

    final matched = <IrBrandGroup>[];
    for (final brand in brands) {
      if (brand.name.toLowerCase().contains(trimmed)) {
        matched.add(brand);
        continue;
      }
      final matchingModels = brand.models
          .where((m) => m.name.toLowerCase().contains(trimmed))
          .toList(growable: false);
      if (matchingModels.isNotEmpty) {
        matched.add(IrBrandGroup(name: brand.name, models: matchingModels));
      }
    }
    return matched;
  }
}

/// A single power/off code inside `assets/ir_db/power_sweeps/<category>.json`.
@immutable
class IrSweepEntry {
  const IrSweepEntry({
    required this.brand,
    required this.model,
    required this.name,
    required this.protocol,
    required this.frequencyHz,
    required this.pattern,
  });

  factory IrSweepEntry.fromJson(Map<String, dynamic> json) {
    final rawPattern = json['pattern'];
    if (rawPattern is! List || rawPattern.isEmpty) {
      throw const FormatException('Sweep entry pattern must be non-empty.');
    }
    return IrSweepEntry(
      brand: json['brand'] as String? ?? 'Unknown',
      model: json['model'] as String? ?? '',
      name: json['name'] as String? ?? 'Power',
      protocol: json['protocol'] as String? ?? 'RAW',
      frequencyHz: json['frequencyHz'] as int? ?? 38000,
      pattern: List<int>.unmodifiable(rawPattern.cast<int>()),
    );
  }

  final String brand;
  final String model;
  final String name;
  final String protocol;
  final int frequencyHz;
  final List<int> pattern;

  String get formattedKhz => _formatKhz(frequencyHz);
}

/// Inclusive carrier frequency range reported by Android's `ConsumerIrManager`.
@immutable
class CarrierFrequencyRange {
  const CarrierFrequencyRange({required this.minHz, required this.maxHz});

  final int minHz;
  final int maxHz;

  bool contains(int frequencyHz) =>
      frequencyHz >= minHz && frequencyHz <= maxHz;

  String get formattedKhz {
    final minText = _formatKhz(minHz).replaceFirst(' kHz', '');
    final maxText = _formatKhz(maxHz);
    return minHz == maxHz ? maxText : '$minText–$maxText';
  }
}

/// Lifecycle and transmission status of [IrController].
enum IrStatus { initializing, idle, sweeping, completed, error }

/// Inter-transmission delay preset for category and brand power sweeps.
enum IrSweepSpeed {
  fast(Duration(milliseconds: 70), 'Fast'),
  safe(Duration(milliseconds: 150), 'Safe');

  const IrSweepSpeed(this.delay, this.label);

  final Duration delay;
  final String label;
}

/// Immutable UI snapshot emitted by [IrController].
@immutable
class IrState {
  const IrState({
    required this.status,
    required this.isInitialized,
    required this.hasEmitter,
    required this.supportedRanges,
    required this.categories,
    required this.currentIndex,
    required this.totalCount,
    required this.filteredOutCount,
    required this.elapsed,
    required this.hapticsEnabled,
    required this.sweepSpeed,
    this.activeCategoryId,
    this.activeCategoryName,
    this.activeBrandName,
    this.currentEntry,
    this.lastSentLabel,
    this.lastError,
  });

  const IrState.initial()
    : status = IrStatus.initializing,
      isInitialized = false,
      hasEmitter = false,
      supportedRanges = const [],
      categories = const [],
      currentIndex = 0,
      totalCount = 0,
      filteredOutCount = 0,
      elapsed = Duration.zero,
      hapticsEnabled = true,
      sweepSpeed = IrSweepSpeed.safe,
      activeCategoryId = null,
      activeCategoryName = null,
      activeBrandName = null,
      currentEntry = null,
      lastSentLabel = null,
      lastError = null;

  final IrStatus status;
  final bool isInitialized;
  final bool hasEmitter;
  final List<CarrierFrequencyRange> supportedRanges;
  final List<IrCategorySummary> categories;

  final String? activeCategoryId;
  final String? activeCategoryName;
  final String? activeBrandName;
  final int currentIndex;
  final int totalCount;
  final int filteredOutCount;
  final IrSweepEntry? currentEntry;
  final Duration elapsed;
  final bool hapticsEnabled;
  final IrSweepSpeed sweepSpeed;
  final String? lastSentLabel;
  final String? lastError;

  bool get isSweeping => status == IrStatus.sweeping;

  bool isSweepingCategory(String categoryId) =>
      isSweeping && activeCategoryId == categoryId;

  bool isSweepingBrand(String categoryId, String brandName) =>
      isSweeping &&
      activeCategoryId == categoryId &&
      activeBrandName == brandName;

  int get totalDeviceCount =>
      categories.fold(0, (sum, c) => sum + c.deviceCount);

  int get totalCommandCount =>
      categories.fold(0, (sum, c) => sum + c.commandCount);

  double get progress =>
      totalCount <= 0 ? 0.0 : (currentIndex / totalCount).clamp(0.0, 1.0);

  bool isFrequencySupported(int frequencyHz) {
    if (supportedRanges.isEmpty) return true;
    return supportedRanges.any((r) => r.contains(frequencyHz));
  }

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
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}.$tenths';
  }

  IrState copyWith({
    IrStatus? status,
    bool? isInitialized,
    bool? hasEmitter,
    List<CarrierFrequencyRange>? supportedRanges,
    List<IrCategorySummary>? categories,
    String? activeCategoryId,
    bool clearActiveCategory = false,
    String? activeCategoryName,
    String? activeBrandName,
    bool clearActiveBrandName = false,
    int? currentIndex,
    int? totalCount,
    int? filteredOutCount,
    IrSweepEntry? currentEntry,
    bool clearCurrentEntry = false,
    Duration? elapsed,
    bool? hapticsEnabled,
    IrSweepSpeed? sweepSpeed,
    String? lastSentLabel,
    bool clearLastSentLabel = false,
    String? lastError,
    bool clearLastError = false,
  }) {
    return IrState(
      status: status ?? this.status,
      isInitialized: isInitialized ?? this.isInitialized,
      hasEmitter: hasEmitter ?? this.hasEmitter,
      supportedRanges: supportedRanges ?? this.supportedRanges,
      categories: categories ?? this.categories,
      activeCategoryId: clearActiveCategory
          ? null
          : (activeCategoryId ?? this.activeCategoryId),
      activeCategoryName: clearActiveCategory
          ? null
          : (activeCategoryName ?? this.activeCategoryName),
      activeBrandName: clearActiveCategory || clearActiveBrandName
          ? null
          : (activeBrandName ?? this.activeBrandName),
      currentIndex: currentIndex ?? this.currentIndex,
      totalCount: totalCount ?? this.totalCount,
      filteredOutCount: filteredOutCount ?? this.filteredOutCount,
      currentEntry: clearCurrentEntry
          ? null
          : (currentEntry ?? this.currentEntry),
      elapsed: elapsed ?? this.elapsed,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      sweepSpeed: sweepSpeed ?? this.sweepSpeed,
      lastSentLabel: clearLastSentLabel
          ? null
          : (lastSentLabel ?? this.lastSentLabel),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Lazy-loading multi-device IR controller backed by `com.tvbgone/ir`.
class IrController extends ChangeNotifier {
  IrController({
    MethodChannel? channel,
    AssetBundle? assetBundle,
    Duration? interTransmitDelay,
    Future<void> Function()? hapticCallback,
    String indexAssetPath = 'assets/ir_db/index.json',
  }) : _channel = channel ?? const MethodChannel(channelName),
       _assetBundle = assetBundle ?? rootBundle,
       _hapticCallback = hapticCallback ?? HapticFeedback.lightImpact,
       _interTransmitDelayOverride = interTransmitDelay,
       // ignore: prefer_initializing_formals
       _indexAssetPath = indexAssetPath;

  static const String channelName = 'com.tvbgone/ir';

  final MethodChannel _channel;
  final AssetBundle _assetBundle;
  final Duration? _interTransmitDelayOverride;
  final Future<void> Function() _hapticCallback;
  final String _indexAssetPath;

  Duration get _effectiveDelay =>
      _interTransmitDelayOverride ?? _state.sweepSpeed.delay;

  IrState _state = const IrState.initial();
  IrState get state => _state;

  final Map<String, IrCategoryData> _categoryCache = {};
  final Map<String, Future<IrCategoryData>> _categoryLoading = {};
  final Map<String, List<IrSweepEntry>> _sweepCache = {};
  final Map<String, Future<List<IrSweepEntry>>> _sweepLoading = {};

  int _runId = 0;
  bool _disposed = false;
  Stopwatch? _stopwatch;
  Timer? _elapsedTimer;
  Timer? _delayTimer;
  Completer<void>? _delayCompleter;

  IrCategoryData? cachedCategory(String categoryId) =>
      _categoryCache[categoryId];

  List<IrSweepEntry>? cachedPowerSweep(String categoryId) =>
      _sweepCache[categoryId];

  bool isFrequencySupported(int frequencyHz) =>
      _state.isFrequencySupported(frequencyHz);

  /// Queries IR hardware and loads only `assets/ir_db/index.json` for fast launch.
  Future<void> initialize() async {
    _emit(
      _state.copyWith(
        status: IrStatus.initializing,
        clearLastError: true,
        clearCurrentEntry: true,
        clearActiveCategory: true,
        currentIndex: 0,
        totalCount: 0,
        filteredOutCount: 0,
        elapsed: Duration.zero,
      ),
    );

    List<IrCategorySummary> categories = const [];
    String? loadError;

    try {
      final rawIndex = await _assetBundle.loadString(_indexAssetPath);
      categories = await compute(_parseIndexJson, rawIndex);
    } catch (e) {
      loadError = 'Failed to load IR database index: $e';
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

    final combinedError = loadError ?? hardwareError;
    _emit(
      _state.copyWith(
        status: loadError != null ? IrStatus.error : IrStatus.idle,
        isInitialized: true,
        hasEmitter: hasEmitter,
        supportedRanges: ranges,
        categories: categories,
        lastError: combinedError,
        clearLastError: combinedError == null,
      ),
    );
  }

  /// Lazily parses and caches `assets/ir_db/categories/<categoryId>.json`.
  Future<IrCategoryData> loadCategory(String categoryId) {
    final cached = _categoryCache[categoryId];
    if (cached != null) return Future<IrCategoryData>.value(cached);

    final inFlight = _categoryLoading[categoryId];
    if (inFlight != null) return inFlight;

    final path = 'assets/ir_db/categories/$categoryId.json';
    final future = () async {
      try {
        final raw = await _assetBundle.loadString(path);
        final parsed = await compute(_parseCategoryJson, raw);
        _categoryCache[categoryId] = parsed;
        return parsed;
      } finally {
        _categoryLoading.remove(categoryId);
      }
    }();
    _categoryLoading[categoryId] = future;
    return future;
  }

  /// Lazily parses and caches `assets/ir_db/power_sweeps/<categoryId>.json`.
  Future<List<IrSweepEntry>> loadPowerSweep(String categoryId) {
    final cached = _sweepCache[categoryId];
    if (cached != null) return Future<List<IrSweepEntry>>.value(cached);

    final inFlight = _sweepLoading[categoryId];
    if (inFlight != null) return inFlight;

    final path = 'assets/ir_db/power_sweeps/$categoryId.json';
    final future = () async {
      try {
        final raw = await _assetBundle.loadString(path);
        final parsed = await compute(_parsePowerSweepJson, raw);
        _sweepCache[categoryId] = parsed;
        return parsed;
      } finally {
        _sweepLoading.remove(categoryId);
      }
    }();
    _sweepLoading[categoryId] = future;
    return future;
  }

  void setHapticsEnabled(bool enabled) {
    if (_state.hapticsEnabled == enabled) return;
    _emit(_state.copyWith(hapticsEnabled: enabled));
  }

  /// Switches sweep pacing between [IrSweepSpeed.fast] (70 ms) and [IrSweepSpeed.safe] (150 ms).
  void setSweepSpeed(IrSweepSpeed speed) {
    if (_state.sweepSpeed == speed) return;
    _emit(_state.copyWith(sweepSpeed: speed));
  }

  /// Mode 1: Rapidly cycles through deduplicated power codes for [categoryId].
  Future<void> startCategorySweep(String categoryId) async {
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

    if (_state.isSweeping) {
      _cancelPendingRun();
    }

    final summary = _state.categories
        .where((c) => c.id == categoryId)
        .firstOrNull;
    final categoryName = summary?.name ?? categoryId;

    List<IrSweepEntry> allEntries;
    try {
      allEntries = await loadPowerSweep(categoryId);
    } catch (e) {
      _emit(
        _state.copyWith(
          status: IrStatus.error,
          lastError: 'Failed to load $categoryName power sweep: $e',
        ),
      );
      return;
    }

    await _runSweepEntries(
      categoryId: categoryId,
      categoryName: categoryName,
      brandName: null,
      allEntries: allEntries,
    );
  }

  /// Rapidly cycles through all deduplicated power combinations for [brand].
  Future<void> startBrandSweep({
    required String categoryId,
    required String categoryName,
    required IrBrandGroup brand,
  }) async {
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

    if (_state.isSweeping) {
      _cancelPendingRun();
    }

    final allEntries = brand.uniqueSweepEntries(categoryId: categoryId);
    await _runSweepEntries(
      categoryId: categoryId,
      categoryName: categoryName,
      brandName: brand.name,
      allEntries: allEntries,
    );
  }

  Future<void> _runSweepEntries({
    required String categoryId,
    required String categoryName,
    required String? brandName,
    required List<IrSweepEntry> allEntries,
  }) async {
    final supportedEntries = allEntries
        .where((e) => _state.isFrequencySupported(e.frequencyHz))
        .toList(growable: false);
    final filteredOut = allEntries.length - supportedEntries.length;
    final targetLabel = brandName ?? categoryName;

    if (supportedEntries.isEmpty) {
      _emit(
        _state.copyWith(
          status: IrStatus.error,
          activeCategoryId: categoryId,
          activeCategoryName: categoryName,
          activeBrandName: brandName,
          clearActiveBrandName: brandName == null,
          filteredOutCount: filteredOut,
          lastError:
              'No $targetLabel power codes match this device\'s carrier kHz ranges.',
        ),
      );
      return;
    }

    final runId = ++_runId;
    final stopwatch = Stopwatch()..start();
    _stopwatch = stopwatch;
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_isCancelled(runId)) return;
      _emit(_state.copyWith(elapsed: stopwatch.elapsed));
    });

    String? runError;
    var aborted = false;

    for (var i = 0; i < supportedEntries.length; i++) {
      if (_isCancelled(runId)) break;

      final entry = supportedEntries[i];
      _emit(
        _state.copyWith(
          status: IrStatus.sweeping,
          activeCategoryId: categoryId,
          activeCategoryName: categoryName,
          activeBrandName: brandName,
          clearActiveBrandName: brandName == null,
          currentIndex: i + 1,
          totalCount: supportedEntries.length,
          filteredOutCount: filteredOut,
          currentEntry: entry,
          elapsed: stopwatch.elapsed,
          clearLastError: i == 0,
        ),
      );

      if (_state.hapticsEnabled) {
        unawaited(_triggerHapticSafely());
      }

      try {
        await _channel.invokeMethod<bool>('transmit', <String, Object>{
          'frequency': entry.frequencyHz,
          'pattern': Int32List.fromList(entry.pattern),
        });
      } on PlatformException catch (e) {
        runError = e.message ?? 'Transmit error (${e.code}).';
        if (e.code == 'NO_IR_EMITTER' || e.code == 'PERMISSION_DENIED') {
          aborted = true;
          break;
        }
      } on MissingPluginException {
        runError = 'IR platform channel is unavailable on this platform.';
        aborted = true;
        break;
      }

      if (_isCancelled(runId)) break;
      if (i < supportedEntries.length - 1) {
        await _cancellableDelay(_effectiveDelay, runId);
      }
    }

    if (_isCancelled(runId)) return;

    stopwatch.stop();
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _stopwatch = null;

    _emit(
      _state.copyWith(
        status: aborted ? IrStatus.error : IrStatus.completed,
        activeCategoryId: categoryId,
        activeCategoryName: categoryName,
        activeBrandName: brandName,
        clearActiveBrandName: brandName == null,
        elapsed: stopwatch.elapsed,
        clearCurrentEntry: true,
        lastError: runError,
        clearLastError: runError == null,
        currentIndex: aborted ? _state.currentIndex : supportedEntries.length,
        totalCount: supportedEntries.length,
        filteredOutCount: filteredOut,
      ),
    );
  }

  /// Mode 2: Fires a single remote button command with subtle haptic feedback.
  Future<bool> transmitCommand(
    int frequencyHz,
    List<int> pattern, {
    String? label,
  }) async {
    if (!_state.hasEmitter) {
      _emit(
        _state.copyWith(
          lastError: 'No built-in IR emitter detected on this device.',
        ),
      );
      return false;
    }
    if (frequencyHz <= 0 || pattern.isEmpty) {
      _emit(_state.copyWith(lastError: 'Invalid IR frequency or pattern.'));
      return false;
    }
    if (!_state.isFrequencySupported(frequencyHz)) {
      _emit(
        _state.copyWith(
          lastError:
              '${_formatKhz(frequencyHz)} is outside this device\'s supported kHz ranges.',
        ),
      );
      return false;
    }

    if (_state.hapticsEnabled) {
      unawaited(_triggerHapticSafely());
    }

    try {
      final ok =
          await _channel.invokeMethod<bool>('transmit', <String, Object>{
            'frequency': frequencyHz,
            'pattern': Int32List.fromList(pattern),
          }) ??
          false;
      if (ok) {
        _emit(
          _state.copyWith(
            lastSentLabel: label != null
                ? '$label · ${_formatKhz(frequencyHz)}'
                : _formatKhz(frequencyHz),
            clearLastError: true,
          ),
        );
      }
      return ok;
    } on PlatformException catch (e) {
      _emit(
        _state.copyWith(lastError: e.message ?? 'Transmit error (${e.code}).'),
      );
      return false;
    } on MissingPluginException {
      _emit(
        _state.copyWith(
          lastError: 'IR platform channel is unavailable on this platform.',
        ),
      );
      return false;
    }
  }

  /// Cancels any active category or brand power sweep immediately.
  void stopSweep() {
    if (!_state.isSweeping) return;
    _cancelPendingRun();
    _emit(
      _state.copyWith(
        status: IrStatus.idle,
        clearActiveBrandName: true,
        currentIndex: 0,
        totalCount: 0,
        clearCurrentEntry: true,
        elapsed: Duration.zero,
      ),
    );
  }

  Future<List<CarrierFrequencyRange>> _queryCarrierFrequencies() async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
      'getCarrierFrequencies',
    );
    if (raw == null || raw.isEmpty) return const [];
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

  Future<void> _cancellableDelay(Duration duration, int runId) {
    if (_isCancelled(runId) || duration <= Duration.zero) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _delayCompleter = completer;
    _delayTimer?.cancel();
    _delayTimer = Timer(duration, () {
      _delayTimer = null;
      if (!completer.isCompleted) completer.complete();
      if (identical(_delayCompleter, completer)) _delayCompleter = null;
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
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  Future<void> _triggerHapticSafely() async {
    try {
      await _hapticCallback();
    } catch (_) {
      // Ignore haptic failures on devices without vibrator support.
    }
  }

  bool _isCancelled(int runId) => _disposed || runId != _runId;

  void _emit(IrState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelPendingRun();
    super.dispose();
  }
}
