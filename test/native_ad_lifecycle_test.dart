import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_admob_native_ads/flutter_admob_native_ads.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_admob_native_ads');
  late List<String> requests;
  late List<String?> loadIds;
  late NativeAdController controller;

  setUp(() {
    requests = [];
    loadIds = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          requests.add(call.method);
          if (call.method == 'loadAd') {
            loadIds.add(call.arguments['diagnosticRequestId'] as String?);
          }
          return null;
        });
    controller = NativeAdController(
      options: NativeAdOptions(adUnitId: 'test-native'),
    );
  });

  test('native requests preserve the legacy landscape preference', () async {
    expect(controller.options.toMap()['mediaAspectRatio'], 'landscape');
  });

  for (final ratio in NativeMediaAspectRatio.values) {
    test('${ratio.name} survives copying, loading and reloading', () async {
      final options = controller.options.copyWith(mediaAspectRatio: ratio);
      expect(options.copyWith().mediaAspectRatio, ratio);
      expect(
        options == controller.options,
        ratio == NativeMediaAspectRatio.landscape,
      );
      await controller.dispose();
      controller = NativeAdController(options: options);
      final sent = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'loadAd' || call.method == 'reloadAd') {
              sent.add('${call.method}:${call.arguments['mediaAspectRatio']}');
            }
            return null;
          });
      await controller.loadAd();
      await controller.handleMethodCall(const MethodCall('onAdLoaded'));
      await controller.reload();
      expect(sent, ['loadAd:${ratio.name}', 'reloadAd:${ratio.name}']);
    });
  }

  test('cached ad must match the requested ratio', () async {
    final cached = NativeAdController(
      options: controller.options.copyWith(
        mediaAspectRatio: NativeMediaAspectRatio.square,
      ),
    )..state = NativeAdState.loaded;
    addTearDown(cached.dispose);
    controller.setPreloadedAdController(cached);
    expect(controller.checkCachedAd(), isFalse);
  });

  test('load request includes diagnostic placement when configured', () async {
    Map<dynamic, dynamic>? arguments;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'loadAd') arguments = call.arguments as Map;
          return null;
        });
    await controller.dispose();
    controller = NativeAdController(
      options: NativeAdOptions(
        adUnitId: 'test-native',
        diagnosticPlacement: 'albumListNative',
      ),
    );

    await controller.loadAd();

    expect(arguments?['diagnosticPlacement'], 'albumListNative');
  });

  test(
    'controllers send distinct IDs without duplicate Dart diagnostics',
    () async {
      final messages = <String>[];
      final previous = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('AdMediation') == true) messages.add(message!);
      };
      addTearDown(() => debugPrint = previous);
      final other = NativeAdController(
        options: NativeAdOptions(adUnitId: 'test-native'),
      );
      addTearDown(other.dispose);
      await controller.loadAd();
      await other.loadAd();
      expect(loadIds, everyElement(isA<String>()));
      expect(loadIds.toSet(), hasLength(2));
      await controller.handleMethodCall(
        MethodCall('onAdLoaded', {
          'controllerId': controller.id,
          'diagnosticRequestId': loadIds.first,
        }),
      );
      expect(messages, isEmpty);
    },
  );

  tearDown(() async {
    await controller.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('load request omits placement when unset for compatibility', () async {
    final sent = <Map<dynamic, dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'loadAd') sent.add(call.arguments as Map);
          return null;
        });
    await controller.loadAd();
    expect(sent.single.containsKey('diagnosticPlacement'), isFalse);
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
