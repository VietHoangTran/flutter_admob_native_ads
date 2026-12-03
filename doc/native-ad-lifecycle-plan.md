# Native ad lifecycle plan

Scope: SDK checkout on `fix/native-ad-load-lifecycle`; no app changes, version bumps, commits, dependency upgrades or frequency increases. Preserve existing example iOS edits. Root AGENTS.md read; no nested instructions/local skills found. No CodeGraph index.

## Tasks

- [x] Add failing controller tests, then correct native failure mapping without changing banner states.
- [x] Add failing request ownership tests, then serialize native controller requests across hide/resume/retry and invalidate pending work on disposal.
- [x] Add Android regression tests, then reject stale loader callbacks and destroy late Android results; protect load/reload/dispose ownership.
- [x] Add Android/Dart expiry regression tests, then propagate native expiry to Dart readiness without automatically requesting another ad.
- [ ] iOS parity: pending a behavioral test harness; iOS production remains unchanged.
- [x] Run complete Flutter tests/analyzer and Android checks; record limitations and integration requirements.

## Verification

Flutter executable: `/Users/hoangtv2/fvm/versions/3.47.2/bin/flutter`.

Baseline: `flutter test` — 37 passed before production changes. Commands below run from package root unless stated otherwise.

Planned: `flutter test test/native_ad_lifecycle_test.dart`, `flutter test`, `flutter analyze`, native JVM tests through available Gradle runner, Swift syntax/native build checks where available, `git diff --check`.

Tests must fail behaviorally before the corresponding production changes. Native lifecycle checks must distinguish executable tests from source inspection; device/real SDK validation remains separate.

## Results

- Baseline `flutter test`: 37 passed.
- RED `flutter test --no-pub test/native_ad_lifecycle_test.dart`: four expected failures (native error mapping twice, duplicate pending requests, expiry readiness); banner compatibility passed.
- Additional RED: delayed platform failure after disposal attempted to add to a closed stream.
- RED Android lifecycle tests: two failures verifying missing `NativeAd.destroy()` after disposal/expiry.
- GREEN `flutter test --no-pub`: 45 passed.
- GREEN `flutter analyze --no-pub`: no issues.
- GREEN Android full suite: 4 passed, production/test Kotlin compiled. Command from `example/android`: `/Users/hoangtv2/.gradle/wrapper/dists/gradle-8.14-all/c2qonpi39x1mddn7hk5gh9iqj/gradle-8.14/bin/gradle :flutter_admob_native_ads:testDebugUnitTest --offline`. Existing Gradle/Kotlin/deprecation warnings remain; no toolchain upgrades.

## Limitations and integration

No iOS XCTest harness exists in this checkout. Per coordinator direction, do not invent one or waive RED: iOS source remains unchanged and native late-load/expiry parity is pending. Dart accepts optional `onAdExpired` events; it does not require old iOS to emit one, and never auto-loads in response. Expired Android ads transition Dart to error with `Native ad expired`, without invoking load-failure retries or increasing frequency. Apps can observe the controller stream and decide eligible replacement timing.

No running Flutter app was connected, so hot reload/restart and device impression/media tests were not performed. Mocks establish state/resource ownership, not Google SDK delivery or revenue behavior. App must resolve these changed Dart and Android sources together; unchanged published 1.1.6 does not contain these fixes. Source parity and integration testing belong to the app coordinator. Independent review remains pending. No commits, pushes, releases, dependency upgrades or edits to pre-existing example iOS changes.
