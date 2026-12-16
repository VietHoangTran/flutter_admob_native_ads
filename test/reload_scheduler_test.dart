import 'package:flutter_admob_native_ads/flutter_admob_native_ads.dart';
import 'package:flutter_test/flutter_test.dart';

class _OnlineNetwork extends NetworkConnectivityManager {
  @override
  bool get isConnected => true;
}

void main() {
  testWidgets('smart reload backs off, stops, and allows a new manual cycle', (
    tester,
  ) async {
    final lifecycle = AppLifecycleManager();
    final network = _OnlineNetwork();
    var requests = 0;
    late final ReloadScheduler scheduler;
    scheduler = ReloadScheduler(
      lifecycleManager: lifecycle,
      networkManager: network,
      reloadCallback: () async {
        requests++;
        scheduler.onReloadFailed();
      },
      cacheCheckCallback: () => false,
      showCachedAdCallback: () async {},
      preloadTriggerCallback: () async {},
      reloadIntervalSeconds: 1,
    );
    scheduler.initialize();
    scheduler.updateAdVisibility(true);
    try {
      scheduler.onReloadFailed();
      scheduler.triggerReload();
      expect(requests, 1);

      for (final (index, seconds) in [12, 24, 48].indexed) {
        await tester.pump(Duration(seconds: seconds - 1));
        scheduler.triggerReload();
        expect(requests, index + 1);
        await tester.pump(const Duration(seconds: 1));
        expect(requests, index + 2);
      }

      await tester.pump(const Duration(minutes: 5));
      expect(requests, 4);
      scheduler.triggerReload();
      expect(requests, 5);
      await tester.pump(const Duration(seconds: 12));
      expect(requests, 6);
    } finally {
      scheduler.dispose();
      lifecycle.dispose();
      network.dispose();
    }
  });
}
