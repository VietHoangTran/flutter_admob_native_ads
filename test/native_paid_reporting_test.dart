import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_admob_native_ads/flutter_admob_native_ads.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_admob_native_ads');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
    'filters detailed events without changing the legacy callback',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      final legacy = <(double, String)>[];
      final detailed = <NativeAdPaidEvent>[];
      final controller = NativeAdController(
        options: NativeAdOptions(adUnitId: 'test'),
        events: NativeAdEvents(
          onAdPaid: (value, currency) => legacy.add((value, currency)),
          onAdPaidDetailed: detailed.add,
        ),
      );
      addTearDown(() async {
        controller.dispose();
        await setNativePaidReportingEpoch(null);
        messenger.setMockMethodCallHandler(channel, null);
      });
      Future<void> send(String method, Map<String, Object?> args) async {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, {'controllerId': controller.id, ...args}),
          ),
          (_) {},
        );
      }

      const payload = {
        'impressionKey': 'first',
        'reportingEpoch': 'A',
        'valueMicros': 125000,
        'currencyCode': 'USD',
      };
      await send('onAdPaidDetailed', payload);
      expect(detailed, isEmpty);
      await setNativePaidReportingEpoch('A');
      await send('onAdPaid', {'value': 0.125, 'currencyCode': 'USD'});
      for (final invalid in [
        {'valueMicros': -1},
        {'valueMicros': 125000.0},
        {'currencyCode': 'usd'},
        {'impressionKey': ''},
        {'reportingEpoch': ''},
        {'controllerId': 42},
      ]) {
        await send('onAdPaidDetailed', {...payload, ...invalid});
      }
      expect(detailed, isEmpty);
      await send('onAdPaidDetailed', payload);
      await send('onAdPaidDetailed', payload);
      await send('onAdPaidDetailed', {...payload, 'impressionKey': 'second'});
      final seen = <String>{};
      final deduped = detailed
          .where((event) => seen.add(event.impressionKey))
          .toList();
      expect(deduped, hasLength(2));
      expect(deduped.first.valueMicros / 1000000, 0.125);
      expect(legacy, [(0.125, 'USD')]);
      final revoke = setNativePaidReportingEpoch(null);
      await send('onAdPaidDetailed', payload);
      await revoke;
      await setNativePaidReportingEpoch('B');
      await send('onAdPaidDetailed', payload);
      expect(detailed, hasLength(3));
    },
  );

  test('setter serializes requests and exposes native failure', () async {
    final first = Completer<void>();
    final started = Completer<void>();
    final calls = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'setNativePaidReportingEpoch');
      calls.add(call.arguments);
      if (call.arguments == 'A') {
        started.complete();
        await first.future;
      }
      if (call.arguments == 'B') throw PlatformException(code: 'failed');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final a = setNativePaidReportingEpoch('A');
    await started.future;
    final b = setNativePaidReportingEpoch('B');
    final failed = expectLater(b, throwsA(isA<PlatformException>()));
    expect(calls, ['A']);
    first.complete();
    await a;
    await failed;
    await setNativePaidReportingEpoch(null);
    expect(calls, ['A', 'B', null]);
  });
}
