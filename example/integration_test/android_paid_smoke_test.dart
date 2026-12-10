import 'package:flutter/material.dart';
import 'package:flutter_admob_native_ads/flutter_admob_native_ads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android test ad emits detailed revenue', (tester) async {
    const epoch = 'android-smoke';
    await setNativePaidReportingEpoch(epoch);
    addTearDown(() => setNativePaidReportingEpoch(null));
    final events = <NativeAdPaidEvent>[];
    var impressions = 0;
    var legacyEvents = 0;
    final controller = NativeAdController(
      options: NativeAdOptions(
        adUnitId: 'ca-app-pub-3940256099942544/2247696110',
        layoutType: NativeAdLayoutType.form2,
        enableDebugLogs: true,
      ),
    );
    addTearDown(controller.dispose);
    String? failure;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: NativeAdWidget(
              height: 320,
              controller: controller,
              onAdPaid: (_, _) => legacyEvents++,
              onAdImpression: () => impressions++,
              onAdFailed: (message) => failure = message,
              onAdPaidDetailed: events.add,
            ),
          ),
        ),
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while ((events.isEmpty || impressions == 0) &&
        failure == null &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 200));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    debugPrint(
      'PAID_SMOKE impressions=$impressions events=${events.length} failure=$failure',
    );
    expect(failure, isNull);
    expect(impressions, 1);
    expect(events, hasLength(1));
    final event = events.single;
    debugPrint(
      'PAID_SMOKE micros=${event.valueMicros} currency=${event.currencyCode} epoch=${event.reportingEpoch} key=${event.impressionKey}',
    );
    expect(event.reportingEpoch, epoch);
    expect(event.impressionKey, isNotEmpty);
    expect(event.currencyCode, matches(RegExp(r'^[A-Z]{3}$')));
    expect(event.valueMicros, greaterThanOrEqualTo(0));
    Future<void> waitForAd(int count, int detailedCount) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while ((impressions < count ||
              legacyEvents < count ||
              events.length < detailedCount) &&
          failure == null &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 200));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      debugPrint(
        'PAID_SMOKE impressions=$impressions legacy=$legacyEvents detailed=${events.length}',
      );
      expect(failure, isNull);
      expect(impressions, count);
      expect(legacyEvents, count);
      expect(events, hasLength(detailedCount));
    }

    await controller.reload();
    await waitForAd(2, 2);
    expect(events.last.reportingEpoch, epoch);
    expect(events.last.impressionKey, isNotEmpty);
    expect(events.last.impressionKey, isNot(event.impressionKey));

    await setNativePaidReportingEpoch(null);
    await controller.reload();
    await waitForAd(3, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
