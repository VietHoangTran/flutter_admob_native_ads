import 'package:flutter/widgets.dart';

import '../models/native_ad_style.dart';

/// Supplies the default style for native ads in a subtree.
///
/// A style explicitly set on an ad takes precedence over this theme.
class NativeAdTheme extends InheritedWidget {
  const NativeAdTheme({super.key, required this.style, required super.child});

  final NativeAdStyle style;

  /// Returns the nearest native ad theme, if one exists.
  static NativeAdTheme? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeAdTheme>();

  @override
  bool updateShouldNotify(NativeAdTheme oldWidget) =>
      !identical(style, oldWidget.style);
}
