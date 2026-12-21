import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:antvbgone/main.dart';
import 'package:antvbgone/services/ir_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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
      expect(controller.state.allCodes, hasLength(3));
      expect(controller.state.supportedCodes, hasLength(1));
      expect(controller.state.supportedCodes.single.brand, 'Samsung');
      expect(controller.state.filteredOutCount, 2);
      expect(controller.state.formattedFrequencyRanges, '37.5–38.5 kHz');
    });

    test('startSweep transmits codes in order with haptic callbacks', () async {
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
      await controller.startSweep();

      expect(transmitted, hasLength(3));
      expect(transmitted[0]['frequency'], 38000);
      expect(transmitted[0]['pattern'], isA<Int32List>());
      expect(transmitted[1]['frequency'], 40000);
      expect(transmitted[2]['frequency'], 36000);
      expect(hapticCount, 3);
      expect(controller.state.status, IrStatus.completed);
      expect(controller.state.currentIndex, 3);
    });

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

    test('loads and validates the bundled assets/tv_codes.json database', () async {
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

      final brands = controller.state.uniqueBrands;
      expect(controller.state.lastError, isNull);
      expect(controller.state.allCodes.length, 18);
      expect(controller.state.supportedCodes.length, 18);
      expect(
        brands,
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
        ]),
      );
      for (final code in controller.state.allCodes) {
        expect(code.pattern.length.isEven, isTrue);
        expect(code.pattern.every((duration) => duration > 0), isTrue);
      }
    });
  });

  testWidgets('displays IR banner, power sweep button, and brand chips', (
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
    await controller.initialize();

    await tester.pumpWidget(TvBGoneApp(controller: controller));
    await tester.pump();

    expect(find.text('IR Emitter Detected'), findsOneWidget);
    expect(find.text('POWER SWEEP'), findsOneWidget);
    expect(find.text('Samsung'), findsOneWidget);
    expect(find.text('Sony'), findsOneWidget);
    expect(find.text('Philips'), findsOneWidget);

    await tester.tap(find.text('POWER SWEEP'));
    await tester.pump();

    expect(find.text('STOP SWEEP'), findsOneWidget);
    expect(find.text('Transmitting: Samsung (1/3)'), findsOneWidget);

    await tester.tap(find.text('STOP SWEEP'));
    firstTransmitGate.complete();
    await tester.pump();

    expect(find.text('POWER SWEEP'), findsOneWidget);
  });
}
