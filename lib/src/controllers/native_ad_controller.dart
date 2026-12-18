import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/ad_state_base.dart';
import '../models/native_ad_events.dart';
import '../models/native_ad_options.dart';
import '../services/app_lifecycle_manager.dart';
import '../services/network_connectivity_manager.dart';
import '../services/preload_scheduler.dart';
import '../services/reload_scheduler.dart';
import 'ad_controller_mixin.dart';

export 'native_ad_controller.dart' show NativeAdState;

const _nativeChannel = MethodChannel('flutter_admob_native_ads');
final _currencyPattern = RegExp(r'^[A-Z]{3}$');
String? _activePaidEpoch;
Object? _latestPaidRequest;
Future<void> _paidUpdateTail = Future<void>.value();

/// Enables detailed native paid events with a fresh opaque [epoch].
/// Pass null to disable immediately. Native errors are returned to the caller
/// and leave detailed reporting disabled for that request.
Future<void> setNativePaidReportingEpoch(String? epoch) {
  if (epoch != null && epoch.isEmpty) {
    throw ArgumentError.value(epoch, 'epoch', 'Must not be empty');
  }
  final request = Object();
  _latestPaidRequest = request;
  _activePaidEpoch = null;
  final update = _paidUpdateTail.then((_) async {
    await _nativeChannel.invokeMethod<void>(
      'setNativePaidReportingEpoch',
      epoch,
    );
    if (identical(request, _latestPaidRequest)) _activePaidEpoch = epoch;
  });
  _paidUpdateTail = update.then<void>(
    (_) {},
    onError: (Object _, StackTrace _) {},
  );
  return update;
}

/// Global registry of all active controllers for method call dispatching.
/// Changed from List to Map for O(1) lookup performance (audit fix #9).
final _controllerRegistry = <String, NativeAdController>{};

/// Global method call handler that dispatches events to the target controller.
/// Changed from O(N) iteration to O(1) direct lookup (audit fix #9).
Future<dynamic> _globalMethodCallHandler(MethodCall call) async {
  // Extract controllerId from arguments for direct lookup
  final args = call.arguments;
  final controllerId = args is Map ? args['controllerId'] : null;

  if (controllerId is String) {
    final controller = _controllerRegistry[controllerId];
    if (controller != null) {
      await controller.handleMethodCall(call);
    }
  }
}

bool _globalHandlerInitialized = false;

/// Controller for managing native ad lifecycle and state.
///
/// This controller handles communication with the native platform,
/// manages ad loading state, and routes callbacks from the native SDK
/// to Flutter.
///
/// Example:
/// ```dart
/// final controller = NativeAdController(
///   options: NativeAdOptions(adUnitId: 'xxx'),
///   events: NativeAdEvents(
///     onAdLoaded: () => print('Loaded'),
///     onAdFailed: (error, code) => print('Failed: $error'),
///   ),
/// );
///
/// await controller.loadAd();
/// // ... use controller
/// controller.dispose();
/// ```
class NativeAdController extends Object with AdControllerMixin<NativeAdState> {
  /// Creates a [NativeAdController] with the given options and events.
  NativeAdController({
    required this.options,
    this.events = const NativeAdEvents(),
  }) : _id = _generateId(),
       _state = NativeAdState.initial {
    // Register controller in global registry for method call dispatching
    // Changed from List.add to Map assignment for O(1) performance
    _controllerRegistry[_id] = this;

    // Set up global handler only once (first controller)
    if (!_globalHandlerInitialized) {
      channel.setMethodCallHandler(_globalMethodCallHandler);
      _globalHandlerInitialized = true;
    }

    // Initialize smart preload if enabled
    if (options.enableSmartPreload) {
      initializeSmartPreload();
    }

    // Initialize smart reload if enabled
    if (options.enableSmartReload) {
      initializeSmartReload();
    }
  }

  /// Unique identifier for this controller instance.
  final String _id;

  /// Configuration options for the ad.
  final NativeAdOptions options;

  static int _diagnosticRequest = 0;
  String? _diagnosticRequestId;

  /// Event callbacks for ad lifecycle events.
  NativeAdEvents events;

  /// Method channel for platform communication.
  @override
  final MethodChannel channel = _nativeChannel;

  /// Current state of the ad.
  NativeAdState _state;

  /// Stream controller for state changes.
  @override
  final StreamController<NativeAdState> stateController =
      StreamController<NativeAdState>.broadcast();

  /// Completer for preload operation (null if not preloading).
  @override
  Completer<bool>? preloadCompleter;

  /// Error message if loading failed.
  @override
  String? errorMessage;

  /// Error code if loading failed.
  @override
  int? errorCode;

  /// Smart preload services (lazy initialized when enableSmartPreload is true).
  @override
  AppLifecycleManager? lifecycleManager;

  @override
  NetworkConnectivityManager? networkManager;

  @override
  PreloadScheduler? preloadScheduler;

  /// Reload scheduler (lazy initialized when enableSmartReload is true).
  @override
  ReloadScheduler? reloadScheduler;

  /// Whether the controller has been disposed.
  @override
  bool isDisposed = false;

  /// Whether the ad has been preloaded.
  @override
  bool isPreloaded = false;

  /// Whether the ad is currently visible on screen.
  @override
  bool isAdVisible = false;

  /// Reference to preloaded ad controller for cache management.
  NativeAdController? _preloadedAdController;

  /// Counter for generating unique IDs.
  static int _idCounter = 0;

  /// Generates a unique ID for the controller.
  static String _generateId() {
    _idCounter++;
    return 'native_ad_${DateTime.now().millisecondsSinceEpoch}_$_idCounter';
  }

  @override
  Type get controllerType => NativeAdController;

  @override
  NativeAdState get errorState => NativeAdState.error;

  // A hidden view does not cancel the SDK request that already owns this slot.
  bool _requestPending = false;

  @override
  Future<void> performLoad() async {
    if (isDisposed || _requestPending) return;
    _requestPending = true;
    _beginDiagnosticRequest();
    await super.performLoad();
    if (hasError) _requestPending = false;
  }

  @override
  Future<void> performReload() async {
    if (isDisposed || _requestPending) return;
    _requestPending = true;
    _beginDiagnosticRequest();
    await super.performReload();
    if (hasError) _requestPending = false;
  }

  void _beginDiagnosticRequest() {
    _diagnosticRequestId = kDebugMode ? 'native-${++_diagnosticRequest}' : null;
  }

  @override
  Future<dynamic> handleMethodCall(MethodCall call) async {
    if (call.method == 'onAdPaidDetailed') {
      final args = call.arguments;
      if (isDisposed || args is! Map || args['controllerId'] != id) return;
      final epoch = args['reportingEpoch'];
      final key = args['impressionKey'];
      final micros = args['valueMicros'];
      final currency = args['currencyCode'];
      if (epoch is! String ||
          epoch.isEmpty ||
          epoch != _activePaidEpoch ||
          key is! String ||
          key.isEmpty ||
          micros is! int ||
          micros < 0 ||
          currency is! String ||
          currency.length != 3 ||
          !_currencyPattern.hasMatch(currency)) {
        return;
      }
      events.onAdPaidDetailed?.call(
        NativeAdPaidEvent(
          impressionKey: key,
          valueMicros: micros,
          currencyCode: currency,
          reportingEpoch: epoch,
        ),
      );
      return;
    }
    final target = call.arguments?['controllerId'] as String?;
    if (isDisposed || (target != null && target != id)) return;
    if (call.method == 'onAdLoaded' || call.method == 'onAdFailedToLoad') {
      _requestPending = false;
    }
    if (call.method == 'onAdExpired') {
      isPreloaded = false;
      state = NativeAdState.error;
      errorMessage = 'Native ad expired';
      errorCode = -1;
      stateController.add(state);
      return;
    }
    return super.handleMethodCall(call);
  }

  // AdControllerMixin implementation

  @override
  Map<String, dynamic> get optionsMap =>
      options.toMap(diagnosticRequestId: _diagnosticRequestId);

  @override
  bool get enableDebugLogs => options.enableDebugLogs;

  @override
  String get id => _id;

  @override
  NativeAdState get state => _state;

  @override
  set state(NativeAdState newState) => _state = newState;

  @override
  NativeAdState stateFromIndex(int index) => NativeAdState.values[index];

  @override
  int get stateIndex => _state.index;

  @override
  String get loadMethodName => 'loadAd';

  @override
  String get reloadMethodName => 'reloadAd';

  @override
  String get disposeMethodName => 'disposeAd';

  @override
  void Function() get onAdLoadedCallback =>
      () => events.onAdLoaded?.call();

  @override
  void Function() get onLoadAttemptStartedCallback =>
      () => events.onLoadAttemptStarted?.call();

  @override
  void Function(String error, int code) get onAdFailedCallback =>
      (error, code) => events.onAdFailed?.call(error, code);

  @override
  void Function() get onAdClickedCallback =>
      () => events.onAdClicked?.call();

  @override
  void Function() get onAdImpressionCallback =>
      () => events.onAdImpression?.call();

  @override
  void Function() get onAdOpenedCallback =>
      () => events.onAdOpened?.call();

  @override
  void Function() get onAdClosedCallback =>
      () => events.onAdClosed?.call();

  @override
  void handleAdPaid(double value, String currency) {
    events.onAdPaid?.call(value, currency);
  }

  @override
  bool checkCachedAd() {
    if (_preloadedAdController == null) return false;
    return _preloadedAdController!.isLoaded &&
        !_preloadedAdController!.isDisposed;
  }

  @override
  Future<void> showCachedAd() async {
    // Consume the cached ad (get-and-remove pattern)
    _preloadedAdController = null;
    events.onCachedAdReady?.call();
  }

  @override
  Future<void> triggerPreloadForCache() async {
    if (_preloadedAdController != null && !_preloadedAdController!.isDisposed) {
      _preloadedAdController!.preload();
    }
  }

  // Public API

  /// Gets the unique identifier for this controller.
  String get controllerId => _id;

  /// Stream of state changes.
  Stream<NativeAdState> get stateStream => stateController.stream;

  /// Whether the ad is currently loading.
  bool get isLoading => state == NativeAdState.loading;

  /// Whether the ad has been loaded successfully.
  bool get isLoaded =>
      state == NativeAdState.loaded || state == NativeAdState.shown;

  /// Whether the ad failed to load.
  bool get hasError => state == NativeAdState.error;

  /// Sets a preloaded ad controller for cache-based reload.
  ///
  /// When reload is triggered and this controller has a cached ad,
  /// it will be shown immediately instead of requesting a new ad.
  void setPreloadedAdController(NativeAdController? controller) {
    _preloadedAdController =
        controller?.options.mediaAspectRatio == options.mediaAspectRatio
        ? controller
        : null;
  }

  /// Updates the event callbacks.
  void updateEvents(NativeAdEvents newEvents) {
    events = newEvents;
  }

  @override
  Future<void> dispose() async {
    // Unregister from global registry
    // Changed from List.remove to Map.remove for O(1) performance
    _controllerRegistry.remove(_id);

    // If this was the last controller, clear the global handler
    if (_controllerRegistry.isEmpty) {
      _globalHandlerInitialized = false;
    }

    // Call the mixin's dispose
    await super.dispose();
  }
}

/// Represents the state of a native ad.
enum NativeAdState implements AdStateBase {
  /// Initial state, ad has not been loaded yet.
  initial,

  /// Ad is currently being loaded.
  loading,

  /// Ad has been loaded successfully.
  loaded,

  /// Ad has been shown and impression recorded.
  shown,

  /// Ad failed to load.
  error;

  @override
  bool get isLoading => this == NativeAdState.loading;

  @override
  bool get isLoaded =>
      this == NativeAdState.loaded || this == NativeAdState.shown;

  @override
  bool get hasError => this == NativeAdState.error;
}
