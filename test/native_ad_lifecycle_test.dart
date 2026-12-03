import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_admob_native_ads/flutter_admob_native_ads.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_admob_native_ads');
  late List<String> requests;
  late NativeAdController controller;

  setUp(() {
    requests = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          requests.add(call.method);
          return null;
        });
    controller = NativeAdController(
      options: NativeAdOptions(adUnitId: 'test-native'),
    );
  });

  tearDown(() async {
    await controller.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('native load failure is error, never ready or shown', () async {
    await controller.loadAd();
    await controller.handleMethodCall(
      const MethodCall('onAdFailedToLoad', {
        'error': 'no fill',
        'errorCode': 3,
      }),
    );
    expect(controller.state, NativeAdState.error);
    expect(controller.isLoaded, isFalse);
    expect(controller.errorCode, 3);
  });

  test('platform reload failure is native error', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'reloadAd') {
            throw PlatformException(code: 'failed', message: 'reload failed');
          }
          return null;
        });
    await controller.reload();
    expect(controller.state, NativeAdState.error);
  });

  test('load and reload share one pending native request', () async {
    await controller.loadAd();
    controller.updateVisibility(false);
    controller.updateVisibility(true);
    await controller.reload();
    await controller.loadAd();
    expect(requests, ['loadAd']);
    await controller.handleMethodCall(const MethodCall('onAdLoaded'));
    await controller.reload();
    expect(requests, ['loadAd', 'reloadAd']);
  });

  test('a failed request releases the native request slot', () async {
    await controller.loadAd();
    await controller.handleMethodCall(
      const MethodCall('onAdFailedToLoad', {
        'error': 'no fill',
        'errorCode': 3,
      }),
    );
    await controller.reload();
    expect(requests, ['loadAd', 'reloadAd']);
  });

  test(
    'late platform failure after disposal does not write closed stream',
    () async {
      final response = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'loadAd') await response.future;
            return null;
          });
      final loading = controller.loadAd();
      await Future<void>.delayed(Duration.zero);
      await controller.dispose();
      response.completeError(PlatformException(code: 'late'));
      await expectLater(loading, completes);
    },
  );

  test('callbacks after disposal cannot make the controller ready', () async {
    await controller.loadAd();
    await controller.dispose();
    await controller.handleMethodCall(const MethodCall('onAdLoaded'));
    expect(controller.isLoaded, isFalse);
  });

  test('native expiry invalidates readiness without a new request', () async {
    await controller.handleMethodCall(const MethodCall('onAdLoaded'));
    controller.isPreloaded = true;
    await controller.handleMethodCall(const MethodCall('onAdExpired'));
    expect(controller.isLoaded, isFalse);
    expect(controller.isPreloaded, isFalse);
    expect(requests, isEmpty);
  });

  test('banner failure retains existing error mapping', () async {
    const bannerChannel = MethodChannel('flutter_admob_banner_ads');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bannerChannel, (_) async => null);
    final banner = BannerAdController(
      options: BannerAdOptions(adUnitId: 'test-banner'),
    );
    await banner.handleMethodCall(
      const MethodCall('onAdFailedToLoad', {
        'error': 'no fill',
        'errorCode': 3,
      }),
    );
    expect(banner.state, BannerAdState.error);
    await banner.dispose();
  });
}
