import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_admob_native_ads/flutter_admob_native_ads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native test ad uses scoped dark style in a light app', (
    tester,
  ) async {
    final controller = NativeAdController(
      options: NativeAdOptions(
        adUnitId: Platform.isAndroid
            ? 'ca-app-pub-3940256099942544/2247696110'
            : 'ca-app-pub-3940256099942544/3986624511',
        layoutType: NativeAdLayoutType.form2,
      ),
    );
    addTearDown(controller.dispose);
    var impressions = 0;
    String? failure;
    final style = NativeAdStyle.dark();
    await tester.pumpWidget(
      NativeAdTheme(
        style: style,
        child: MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: Center(
              child: NativeAdWidget(
                height: 320,
                controller: controller,
                onAdImpression: () => impressions++,
                onAdFailed: (message) => failure = message,
              ),
            ),
          ),
        ),
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (impressions == 0 &&
        failure == null &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 200));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(failure, isNull);
    expect(impressions, 1);
    final params = Platform.isAndroid
        ? tester.widget<AndroidView>(find.byType(AndroidView)).creationParams
        : tester.widget<UiKitView>(find.byType(UiKitView)).creationParams;
    expect((params as Map)['style'], style.toMap());
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isAndroid && !Platform.isIOS);
}
