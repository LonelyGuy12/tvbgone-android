import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:antvbgone/main.dart';
import 'package:antvbgone/services/ir_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeMultiAssetBundle extends CachingAssetBundle {
  _FakeMultiAssetBundle(this.files);

  final Map<String, String> files;

  @override
  Future<ByteData> load(String key) async {
    final content = files[key];
    if (content == null) {
      throw FlutterError('Missing fake asset: $key');
    }
    final bytes = utf8.encode(content);
    return ByteData.sublistView(Uint8List.fromList(bytes));
  }
}

const Map<String, String> _sampleAssets = {
  'assets/ir_db/index.json': '''
{
  "version": 1,
  "categories": [
    {
      "id": "tvs",
      "name": "TVs",
      "icon": "tv",
      "deviceCount": 2,
      "brandCount": 2,
      "commandCount": 3,
      "uniquePatterns": 3,
      "powerSweepCount": 2,
      "brands": ["Samsung", "Sony"]
    },
    {
      "id": "projectors",
      "name": "Projectors",
      "icon": "videocam",
      "deviceCount": 1,
      "brandCount": 1,
      "commandCount": 1,
      "uniquePatterns": 1,
      "powerSweepCount": 1,
      "brands": ["Epson"]
    }
  ]
}
''',
  'assets/ir_db/power_sweeps/tvs.json': '''
[
  {
    "brand": "Samsung",
    "model": "UN55",
    "name": "Power",
    "protocol": "Samsung32",
    "frequencyHz": 38000,
    "pattern": [4500, 4500, 560, 1690, 560, 40000]
  },
  {
    "brand": "Sony",
    "model": "Bravia",
    "name": "PowerOff",
    "protocol": "SIRC",
    "frequencyHz": 40000,
    "pattern": [2400, 600, 1200, 600, 600, 20000]
  }
]
''',
  'assets/ir_db/categories/tvs.json': '''
{
  "category": "tvs",
  "name": "TVs",
  "patterns": [
    [4500, 4500, 560, 1690, 560, 40000],
    [4500, 4500, 560, 560, 560, 40000],
    [2400, 600, 1200, 600, 600, 20000]
  ],
  "brands": [
    {
      "name": "Samsung",
      "models": [
        {
          "name": "UN55",
          "commands": [
            {"name": "Power", "protocol": "Samsung32", "frequencyHz": 38000, "patternId": 0},
            {"name": "Mute", "protocol": "Samsung32", "frequencyHz": 38000, "patternId": 1}
          ]
        }
      ]
    },
    {
      "name": "Sony",
      "models": [
        {
          "name": "Bravia",
          "commands": [
            {"name": "PowerOff", "protocol": "SIRC", "frequencyHz": 40000, "patternId": 2}
          ]
        }
      ]
    }
  ]
}
''',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.tvbgone/ir');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('IrController', () {
    test('loads index.json lazily and filters unsupported frequencies', () async {
      final transmitted = <Map<String, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            switch (call.method) {
              case 'hasIrEmitter':
                return true;
              case 'getCarrierFrequencies':
                return [
                  [37500, 38500],
                ];
              case 'transmit':
                transmitted.add(
                  Map<String, Object?>.from(call.arguments as Map),
                );
                return true;
              default:
                return null;
            }
          });

      final controller = IrController(
        channel: channel,
        assetBundle: _FakeMultiAssetBundle(_sampleAssets),
        interTransmitDelay: Duration.zero,
        hapticCallback: () async {},
      );
      addTearDown(controller.dispose);

      await controller.initialize();

      expect(controller.state.categories, hasLength(2));
      expect(controller.cachedCategory('tvs'), isNull);
      expect(controller.isFrequencySupported(38000), isTrue);
      expect(controller.isFrequencySupported(40000), isFalse);

      await controller.startCategorySweep('tvs');
      expect(transmitted, hasLength(1));
      expect(transmitted.single['frequency'], 38000);
      expect(transmitted.single['pattern'], isA<Int32List>());
      expect(controller.state.filteredOutCount, 1);
      expect(controller.state.status, IrStatus.completed);
    });

    test('transmitCommand sends a single button with haptics', () async {
      var haptics = 0;
      final transmitted = <Map<String, Object?>>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            switch (call.method) {
              case 'hasIrEmitter':
                return true;
              case 'getCarrierFrequencies':
                return [
                  [30000, 60000],
                ];
              case 'transmit':
                transmitted.add(
                  Map<String, Object?>.from(call.arguments as Map),
                );
                return true;
              default:
                return null;
            }
          });

      final controller = IrController(
        channel: channel,
        assetBundle: _FakeMultiAssetBundle(_sampleAssets),
        hapticCallback: () async => haptics++,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      final ok = await controller.transmitCommand(38000, const [
        9000,
        4500,
        560,
        40000,
      ], label: 'Power');

      expect(ok, isTrue);
      expect(haptics, 1);
      expect(transmitted, hasLength(1));
      expect(controller.state.lastSentLabel, 'Power · 38 kHz');
    });

    test('stopSweep cancels an active category sweep immediately', () async {
      final freqs = <int>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            switch (call.method) {
              case 'hasIrEmitter':
                return true;
              case 'getCarrierFrequencies':
                return [
                  [30000, 60000],
                ];
              case 'transmit':
                freqs.add((call.arguments as Map)['frequency'] as int);
                return true;
              default:
                return null;
            }
          });

      final controller = IrController(
        channel: channel,
        assetBundle: _FakeMultiAssetBundle(_sampleAssets),
        interTransmitDelay: const Duration(seconds: 5),
        hapticCallback: () async {},
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      final future = controller.startCategorySweep('tvs');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(controller.state.isSweepingCategory('tvs'), isTrue);
      expect(freqs, [38000]);

      controller.stopSweep();
      await future;

      expect(controller.state.status, IrStatus.idle);
      expect(freqs, [38000]);
    });

    test('loads compiled real assets/ir_db index, TVs, and sweep', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            switch (call.method) {
              case 'hasIrEmitter':
                return true;
              case 'getCarrierFrequencies':
                return [
                  [30000, 60000],
                ];
              default:
                return null;
            }
          });

      final controller = IrController(channel: channel);
      addTearDown(controller.dispose);

      await controller.initialize();

      final ids = controller.state.categories.map((c) => c.id).toList();
      expect(
        ids,
        containsAll([
          'tvs',
          'acs',
          'projectors',
          'audio',
          'fans',
          'led_lighting',
          'cable_boxes',
          'dvd_bluray',
          'cameras',
        ]),
      );
      expect(controller.state.totalDeviceCount, greaterThan(1500));

      final tvs = await controller.loadCategory('tvs');
      expect(tvs.brands, isNotEmpty);
      expect(controller.cachedCategory('tvs'), same(tvs));

      final tvSweep = await controller.loadPowerSweep('tvs');
      expect(tvSweep.length, greaterThan(100));
      for (final entry in tvSweep) {
        expect(entry.pattern.length.isEven, isTrue);
        expect(entry.pattern.every((v) => v > 0), isTrue);
      }
    });

    test('startBrandSweep fires only deduplicated power codes for that brand', () async {
      final transmitted = <Map<String, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            switch (call.method) {
              case 'hasIrEmitter':
                return true;
              case 'getCarrierFrequencies':
                return [
                  [30000, 60000],
                ];
              case 'transmit':
                transmitted.add(
                  Map<String, Object?>.from(call.arguments as Map),
                );
                return true;
              default:
                return null;
            }
          });

      final controller = IrController(
        channel: channel,
        assetBundle: _FakeMultiAssetBundle(_sampleAssets),
        interTransmitDelay: Duration.zero,
        hapticCallback: () async {},
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      final tvs = await controller.loadCategory('tvs');
      final samsung = tvs.brands.firstWhere((b) => b.name == 'Samsung');

      await controller.startBrandSweep(
        categoryId: 'tvs',
        categoryName: 'TVs',
        brand: samsung,
      );

      expect(transmitted, hasLength(1));
      expect(transmitted.single['frequency'], 38000);
      expect(controller.state.activeBrandName, 'Samsung');
      expect(controller.state.status, IrStatus.completed);
    });

    test('toggles sweepSpeed between safe (150ms) and fast (70ms)', () {
      final controller = IrController(channel: channel);
      addTearDown(controller.dispose);

      expect(controller.state.sweepSpeed, IrSweepSpeed.safe);
      expect(controller.state.sweepSpeed.delay, const Duration(milliseconds: 150));

      controller.setSweepSpeed(IrSweepSpeed.fast);
      expect(controller.state.sweepSpeed, IrSweepSpeed.fast);
      expect(controller.state.sweepSpeed.delay, const Duration(milliseconds: 70));

      controller.setSweepSpeed(IrSweepSpeed.safe);
      expect(controller.state.sweepSpeed, IrSweepSpeed.safe);
    });
  });

  testWidgets('navigates Home -> Category -> Remote and sweeps/stops', (
    WidgetTester tester,
  ) async {
    final firstTransmitGate = Completer<void>();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          switch (call.method) {
            case 'hasIrEmitter':
              return true;
            case 'getCarrierFrequencies':
              return [
                [30000, 60000],
              ];
            case 'transmit':
              await firstTransmitGate.future;
              return true;
            default:
              return null;
          }
        });

    final controller = IrController(
      channel: channel,
      assetBundle: _FakeMultiAssetBundle(_sampleAssets),
      interTransmitDelay: const Duration(milliseconds: 150),
      hapticCallback: () async {},
    );
    addTearDown(controller.dispose);
    await tester.runAsync(controller.initialize);

    await tester.pumpWidget(UniversalIrApp(controller: controller));
    await tester.pump();

    expect(find.text('Universal IR'), findsOneWidget);
    expect(find.text('TVs'), findsOneWidget);
    expect(find.text('Projectors'), findsOneWidget);

    // Preload category & sweep outside FakeAsync so compute() isolates complete.
    await tester.runAsync(() => controller.loadCategory('tvs'));
    await tester.runAsync(() => controller.loadPowerSweep('tvs'));

    await tester.tap(find.text('TVs'));
    await tester.pumpAndSettle();

    expect(find.text('SWEEP ALL TVS POWER'), findsOneWidget);
    expect(find.text('Fast 70ms'), findsOneWidget);
    expect(find.text('Safe 150ms'), findsOneWidget);
    expect(find.textContaining('150 ms interval'), findsOneWidget);

    await tester.tap(find.text('Fast 70ms'));
    await tester.pump();
    expect(controller.state.sweepSpeed, IrSweepSpeed.fast);
    expect(find.textContaining('70 ms interval'), findsOneWidget);

    expect(find.text('Samsung'), findsOneWidget);
    expect(find.text('Sony'), findsOneWidget);
    expect(find.text('Sweep'), findsNWidgets(2));

    await tester.tap(find.text('Sweep').first);
    await tester.pump();
    expect(find.text('Stop'), findsOneWidget);
    expect(controller.state.isSweepingBrand('tvs', 'Samsung'), isTrue);

    await tester.tap(find.text('Stop'));
    firstTransmitGate.complete();
    await tester.pump();
    expect(controller.state.isSweeping, isFalse);

    await tester.tap(find.text('Samsung'));
    await tester.pumpAndSettle();
    expect(find.text('UN55'), findsOneWidget);

    await tester.tap(find.text('UN55'));
    await tester.pumpAndSettle();
    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Power'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('SWEEP ALL TVS POWER'));
    await tester.pump();
    expect(find.textContaining('STOP SWEEP'), findsOneWidget);

    await tester.tap(find.textContaining('STOP SWEEP'));
    await tester.pump();
    expect(find.text('SWEEP ALL TVS POWER'), findsOneWidget);
  });
}
