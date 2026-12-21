import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:antvbgone/main.dart';
import 'package:antvbgone/services/ir_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAssetBundle extends CachingAssetBundle {
  _FakeAssetBundle(this.payload);

  final String payload;

  @override
  Future<ByteData> load(String key) async {
    final bytes = utf8.encode(payload);
    return ByteData.sublistView(Uint8List.fromList(bytes));
  }
}

const String _sampleCodesJson = '''
[
  {
    "brand": "Samsung",
    "protocol": "NECx2 · Power Toggle (0xE0E040BF)",
    "frequencyHz": 38000,
    "pattern": [4500, 4500, 560, 1690, 560, 40000]
  },
  {
    "brand": "LG",
    "protocol": "NEC · Power Toggle (0x20DF10EF)",
    "frequencyHz": 38000,
    "pattern": [9000, 4500, 562, 1687, 562, 40000]
  },
  {
    "brand": "Sony",
    "protocol": "SIRC 12-bit · Power Toggle (0xA90)",
    "frequencyHz": 40000,
    "pattern": [2400, 600, 1200, 600, 600, 20000]
  },
  {
    "brand": "Philips",
    "protocol": "RC5 · Power Toggle (0x0C)",
    "frequencyHz": 36000,
    "pattern": [889, 889, 1778, 40000]
  },
  {
    "brand": "Samsung",
    "protocol": "NECx2 · Power Off (0xE0E019E6)",
    "frequencyHz": 38000,
    "pattern": [4500, 4500, 560, 560, 560, 40000]
  }
]
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.tvbgone/ir');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('IrController', () {
    test('filters out codes outside hardware carrier ranges', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            switch (call.method) {
              case 'hasIrEmitter':
                return true;
              case 'getCarrierFrequencies':
                return [
                  [37500, 38500],
                ];
              default:
                return null;
            }
          });

      final controller = IrController(
        channel: channel,
        assetBundle: _FakeAssetBundle(_sampleCodesJson),
      );
      addTearDown(controller.dispose);

      await controller.initialize();

      expect(controller.state.hasEmitter, isTrue);
      expect(controller.state.allCodes, hasLength(5));
      expect(controller.state.supportedCodes, hasLength(3));
      expect(controller.state.filteredOutCount, 2);
      expect(controller.state.formattedFrequencyRanges, '37.5–38.5 kHz');
    });

    test(
      'quick sweep sends 1 primary code per brand while full sweep sends all',
      () async {
        final transmitted = <Map<String, Object?>>[];
        var hapticCount = 0;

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
                  final args = Map<String, Object?>.from(call.arguments as Map);
                  transmitted.add(args);
                  return true;
                default:
                  return null;
              }
            });

        final controller = IrController(
          channel: channel,
          assetBundle: _FakeAssetBundle(_sampleCodesJson),
          interTransmitDelay: Duration.zero,
          hapticCallback: () async => hapticCount++,
        );
        addTearDown(controller.dispose);

        await controller.initialize();
        await controller.startSweep(mode: IrSweepMode.quickTop25);

        expect(transmitted, hasLength(4));
        expect(hapticCount, 4);
        expect(controller.state.activeSweepMode, IrSweepMode.quickTop25);

        transmitted.clear();
        hapticCount = 0;
        controller.setSweepMode(IrSweepMode.fullUniversal);
        await controller.startSweep();

        expect(transmitted, hasLength(5));
        expect(transmitted[0]['pattern'], isA<Int32List>());
        expect(hapticCount, 5);
        expect(controller.state.status, IrStatus.completed);
        expect(controller.state.activeSweepMode, IrSweepMode.fullUniversal);
      },
    );

    test('stopSweep cancels an in-progress sweep immediately', () async {
      final transmittedFrequencies = <int>[];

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
                final args = Map<String, Object?>.from(call.arguments as Map);
                transmittedFrequencies.add(args['frequency'] as int);
                return true;
              default:
                return null;
            }
          });

      final controller = IrController(
        channel: channel,
        assetBundle: _FakeAssetBundle(_sampleCodesJson),
        interTransmitDelay: const Duration(seconds: 5),
        hapticCallback: () async {},
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      final sweepFuture = controller.startSweep();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(controller.state.isSweeping, isTrue);
      expect(transmittedFrequencies, [38000]);

      controller.stopSweep();
      await sweepFuture;

      expect(controller.state.status, IrStatus.idle);
      expect(controller.state.currentIndex, 0);
      expect(transmittedFrequencies, [38000]);
    });

    test('quickFireBrand transmits only the requested brand', () async {
      final transmittedFrequencies = <int>[];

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
                final args = Map<String, Object?>.from(call.arguments as Map);
                transmittedFrequencies.add(args['frequency'] as int);
                return true;
              default:
                return null;
            }
          });

      final controller = IrController(
        channel: channel,
        assetBundle: _FakeAssetBundle(_sampleCodesJson),
        interTransmitDelay: Duration.zero,
        hapticCallback: () async {},
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      await controller.quickFireBrand('Sony');

      expect(transmittedFrequencies, [40000]);
      expect(controller.state.status, IrStatus.completed);
      expect(controller.state.lastQuickFireBrand, 'Sony');
    });

    test('loads 200+ codes via isolate and supports alias search', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            switch (call.method) {
              case 'hasIrEmitter':
                return true;
              case 'getCarrierFrequencies':
                return [
                  [20000, 90000],
                ];
              default:
                return null;
            }
          });

      final controller = IrController(channel: channel);
      addTearDown(controller.dispose);

      await controller.initialize();

      expect(controller.state.lastError, isNull);
      expect(controller.state.allCodes.length, greaterThanOrEqualTo(200));
      expect(controller.state.quickSweepCodes, hasLength(25));
      expect(
        controller.state.quickSweepCodes.map((c) => c.brand).toSet(),
        hasLength(25),
      );
      expect(
        controller.state.uniqueBrands,
        containsAll([
          'Samsung',
          'LG',
          'Sony',
          'Xiaomi / Mi',
          'Redmi TV',
          'OnePlus TV',
          'TCL',
          'Hisense',
          'Vu',
          'Panasonic',
          'Philips',
          'Toshiba',
          'Sharp',
          'Vizio',
          'Acer',
          'TV-B-Gone (NA/Asia)',
          'TV-B-Gone (EU)',
        ]),
      );
      expect(controller.state.filterBrands('haier'), contains('LG'));
      expect(controller.state.matchedAliasFor('LG', 'haier'), 'Haier');
      expect(controller.state.filterBrands('thomson'), contains('TCL'));
      for (final code in controller.state.allCodes) {
        expect(code.pattern.length.isEven, isTrue);
        expect(code.pattern.every((duration) => duration > 0), isTrue);
      }
    });
  });

  testWidgets('supports mode switching, search filtering, and cancellation', (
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
      assetBundle: _FakeAssetBundle(_sampleCodesJson),
      interTransmitDelay: const Duration(milliseconds: 150),
      hapticCallback: () async {},
    );
    addTearDown(controller.dispose);
    await tester.runAsync(controller.initialize);

    await tester.pumpWidget(TvBGoneApp(controller: controller));
    await tester.pump();

    expect(find.text('IR Emitter Detected'), findsOneWidget);
    expect(find.text('Quick Sweep'), findsOneWidget);
    expect(find.text('Full Universal'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Samsung'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Samsung'), findsOneWidget);
    expect(find.text('Sony'), findsOneWidget);

    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'sony');
    await tester.pump();
    expect(find.text('Sony'), findsOneWidget);
    expect(find.text('Samsung'), findsNothing);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(find.text('Samsung'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Full Universal'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Full Universal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full Universal'));
    await tester.pump();
    expect(controller.state.sweepMode, IrSweepMode.fullUniversal);

    await tester.ensureVisible(find.text('POWER SWEEP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('POWER SWEEP'));
    await tester.pump();

    expect(find.text('STOP SWEEP'), findsOneWidget);
    expect(find.text('Transmitting: Samsung (1/5)'), findsOneWidget);

    await tester.tap(find.text('STOP SWEEP'));
    firstTransmitGate.complete();
    await tester.pump();

    expect(find.text('POWER SWEEP'), findsOneWidget);
  });
}
