# Battery Guard — draft Google Play Foreground Service specialUse declaration

Inspected Android source: `main@86666e9678ecd2765283d263f05b0190b3b9afb1` (9 Dec 2026).
**DRAFT only**. This file is not a Play Console approval, actual screen-recording proof or a legal determination that `specialUse` is eligible.

## Service found in checked-in Android manifest

- Permission: `android.permission.FOREGROUND_SERVICE` and `android.permission.FOREGROUND_SERVICE_SPECIAL_USE`.
- Service: `.MonitoringService`, `android:exported="false"`, `android:foregroundServiceType="specialUse"`.
- Subtype property: `Continuous battery charge and temperature monitoring with user-requested alerts`.
- Additional permissions: notifications, wake lock, boot completed and vibration. Recheck the *merged production manifest*.

## Proposed English operator explanation — review before submission

> Battery Guard starts an ongoing foreground service at the user's request to monitor charge percentage and battery temperature and provide charging alerts while the screen is off. Monitoring is visible to the user through an ongoing notification. Users must be able to stop it. The service is intended for active battery monitoring and timely user-selected alerts; passive UI-only execution would not reliably deliver these alerts when the app is backgrounded or the screen is locked.

**This paragraph describes intended behavior, not a physical verification.** Ensure start, stop, notification, boot recovery and screen-off operation really match the build. Google Play may reject `specialUse` if a supported standard type or shorter-running API is more appropriate.

## Physical video shot list for Play Console FGS form

1. Show application name and version on physical device; open monitoring/settings.
2. Show the user consciously starting monitoring and selecting a battery alert threshold.
3. Show the visible ongoing notification, foreground service behavior and notification controls.
4. Lock screen and demonstrate a real charge/temperature notification at a reachable threshold, without staging a false monitoring event.
5. Demonstrate stop/pause from the app or notification and disappearance of ongoing monitoring.
6. If applicable show reboot/restoration only with genuine user preference and supported Android behavior.
7. Record model, Android version, exact signed APK/AAB SHA and upload flow; do not make video claim without test.

## Other required Play checks

- Confirm targetSdk 36 and `specialUse` still permitted per official Google Play policy at the day of submission.
- Do not claim Battery Guard physically stops the charge; source says alerts are advisory unless OEM system behavior can be verified.
- Match public privacy disclosure: charging history/telemetry stay local, but the explicit Pro device-spec lookup can send make/model requests to external endpoints.
- Pro purchase `battery_guard_pro_lifetime`: trusted backend verification is **not implemented** per `RELEASE_GATE.md`; Block production until resolved and real restore/refund/revocation QA passes.
- AdMob/UMP: published privacy, real app-ads.txt, consent eligibility, zero Premium ad requests and test-device validation still required.
- Do not copy historical internal signing fingerprint into the production upload-key field.

Sources: `android/app/src/main/AndroidManifest.xml`, `RELEASE_GATE.md`, `DATA_SAFETY.md`, `PLAY_STORE_LISTING.md`.
