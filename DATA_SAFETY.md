# Google Play Data Safety — working draft for Battery Guard 1.8.x

This is a preparation aid. The final declaration must be reconciled with the exact production AAB and the current Play Console questionnaire.

## Battery / app data
- Battery telemetry: processed locally; not sent to Battery Guard backend.
- Charging history: local.
- Charge Doctor results: local.
- Battery Health Lab capacity samples: local.
- Battery Guard account: none.

## Advertising SDK
The Free version includes Google Mobile Ads / AdMob. The final Data Safety declaration must include the data practices of the exact Google Mobile Ads SDK version bundled in the production AAB, including any device identifiers, diagnostics or advertising data required by Google's disclosure documentation.

Consent is requested where required before ad requests. When required by Google's UMP status, Settings exposes a visible privacy-options entry point so choices can be revisited. Battery telemetry is not supplied by Battery Guard as ad-targeting input.

## Pro
Pro is a non-consumable Google Play purchase. Pro removes Battery Guard ad placements. Google Play processes purchase information required to establish/restore ownership.

## Sharing
Battery Guard does not intentionally share battery history, Battery Health Lab estimates or Charge Doctor measurements with advertisers.

## Backup
Android Auto Backup is disabled. The current Android manifest also references explicit legacy backup and Android 12+ data-extraction rules that exclude app files, databases, SharedPreferences, external app data and device-protected equivalents from cloud backup and device transfer.

Status: **DRAFT — NOT FINAL PLAY DECLARATION**.


## Purchase entitlement reconciliation
The Android client can query current Google Play ownership to reconcile the locally cached Pro entitlement. This is not a Battery Guard backend and does not replace trusted server-side purchase verification. Production rollout remains blocked until the final purchase-verification architecture and exact Play disclosure are reconciled.

## Battery Intelligence local data

Battery Intelligence adds only local diagnostic evidence:
- Health Lab capacity samples, confidence/outlier/trend evidence: local;
- screen interactive state attached to battery/charging observations: local;
- Idle Drain screen-off segments and personal baseline: local;
- Smart ETA inputs/results: computed locally from charging sessions.

Battery Guard does not send this evidence to an app backend and does not provide it to AdMob as targeting input.

## Device Intelligence live lookup — v1.8

When a Pro user explicitly taps the online device-spec lookup:
- Battery Guard reads non-unique Android make/model/product information locally;
- the static device list is requested from `cdn.jsdelivr.net/gh/bsthen/device-models/devices.json` without model parameters. Model resolution happens locally;
- manufacturer, brand and Android model code or mapped marketing name may be sent to Phone Specs API (`phone-specs-api-production.up.railway.app`, search and record detail). Product, SKU and ODM SKU are excluded from the search query in this candidate;
- both services receive network metadata such as IP address and the app user agent. Provider retention and any exemption from disclosure are not verified;
- no serial number, Android ID, advertising ID, battery history, Health Lab samples or charging-session history is intentionally included in those lookup requests;
- the lookup is user-triggered, not periodic background telemetry;
- returned specs are cached only in current app state in this implementation; Health Lab persists only a capacity after explicit user adoption.

The exact production provider, its privacy/terms and the final Play Data Safety questionnaire must be re-checked before STORE READY.

## Charge Protection — v1.8

Charge-protection capability detection, target, live battery readback and verification state are processed locally. OEM/system settings are opened through Android intents where available. Battery Guard does not send charge-limit state to its own backend.


## Source reconciliation — 09/12/2026

Il `pubspec.yaml` verificato sul `main@86666e9678ecd2765283d263f05b0190b3b9afb1` dichiara `1.8.1+27` (non 1.1.7); gli aggiornamenti di Device Intelligence e lookup online sono descritti sopra. Nessun questionario Google Play compilato o validato automaticamente. Il servizio FGS `specialUse` e la prova filmata sono dettagliati in [PLAY_FGS_SPECIAL_USE_DRAFT.md](PLAY_FGS_SPECIAL_USE_DRAFT.md).


## C09 | evidence before the new QA candidate, not a Play declaration

Reused [INTERNAL artifact 16518981454](https://github.com/riccardopinato/Battery_Guard/actions/runs/48774491062/artifacts/16518981454)
from [run 48774491062](https://github.com/riccardopinato/Battery_Guard/actions/runs/48774491062),
source `13b3478071020558803410584dca0503dced63b2`, Flutter 3.47.5,
package `com.riccardopinato.batteryguard`, 1.8.1+27, target 36.
Repository main `72c5af6730b4d1b27c0bd72e88ac2bb6baab58d5` and this QA branch
are **different**. The historical search could include product, SKU and ODM SKU;
do not apply the revised disclosure to that binary.

ZIP SHA-256 `de263fa1b8fbc04b821d277b7d7d4b91ac8c49f2697a66f52077ef0be0d246d1`;
all 14 internal SHA256SUMS entries matched. Artifacts:
- Free ARM64 APK `83216ef9f1044e842ecfc3f7230303ba44c40eb851a94d936dbbae1ba9ef6ca0` (test ads, local Pro test bypass available);
- Free AAB `f1610d7cd94787cb975950cc6cbf9d97fef81199db503976f4cb43e5536f3cd0` (no local Pro bypass);
- Premium Test ARM64 APK `5318088267dc5ffa7859be6a44f47a8b527bc52a1a99698b0475df2c22a855f9` (forced entitlement, not a purchase).

Each had 5,514,292 uncompressed DEX bytes. The two APKs' stored ARM64
libraries start at 16 KiB boundaries. All six native libraries in the AAB
have ELF LOAD alignment ≥16 KiB. These are local structural observations,
not runtime checks on a 16 KiB device or Play-generated splits. AAB signer
certificate extracted from the JAR matches the INTERNAL fingerprint in
[RELEASE_GATE](RELEASE_GATE.md), not a Play upload certificate attestation.

### Permissions and SDKs to reconcile against the final release

The two archived APK permission lists contain the same 14 uses-permissions:
- Eight in app source: INTERNET, ACCESS_NETWORK_STATE (online lookup and SDKs),
  POST_NOTIFICATIONS (runtime permission), FOREGROUND_SERVICE and
  FOREGROUND_SERVICE_SPECIAL_USE (user monitoring), RECEIVE_BOOT_COMPLETED
  (restore enabled monitoring), VIBRATE and WAKE_LOCK (alerts, execution).
- Six additions in packaged APKs: Google AD_ID, Android ACCESS_ADSERVICES_AD_ID,
  ACCESS_ADSERVICES_ATTRIBUTION, ACCESS_ADSERVICES_TOPICS, Play BILLING, and
  app-scoped DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION. Treat presence as a
  review trigger, not proof of data transfer. The Quick Settings service's
  BIND_QUICK_SETTINGS_TILE protects the service; it is not a requested grant.

The archived Gradle report resolved Google Mobile Ads 25.4.0, UMP 4.0.0 and
Play Billing 8.0.0. Check the final dependency graph, merged manifest, actual
consent path, advertising configuration and any mediation. Per the
[Google SDK disclosure](https://developers.google.com/admob/android/privacy/play-data-disclosure),
evaluate IP-derived approximate location, product interactions, diagnostics
and device/account identifiers for collection/sharing (ads, analytics and
fraud prevention). Test IDs and a user declining personalization do not prove
zero data flow. Check purchase history and identifiers on the actual Billing
and future verified-entitlement path; never submit a blanket no-data claim.
See [Play Data safety](https://support.google.com/googleplay/android-developer/answer/10787469)
and [16 KiB checks](https://developer.android.com/guide/practices/page-sizes).
