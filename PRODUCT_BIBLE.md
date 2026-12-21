# Battery Guard — Product Bible

## Missione

Ridurre l'incertezza durante la ricarica del telefono con dati osservabili e avvisi affidabili, restando leggera, locale e trasparente.

## Promessa utente

1. mostrare solo dati che Android espone realmente;
2. distinguere dati non disponibili da valori zero;
3. avvisare alla soglia selezionata quando il percorso notifiche è realmente disponibile;
4. non dichiarare il servizio operativo senza evidenza runtime;
5. non attribuire una falsa percentuale di salute batteria;
6. non fingere di poter interrompere la ricarica;
7. conservare i dati localmente per default.

## Core

- Battery Snapshot
- Monitoring & Notification Reliability
- Smart Charging Sessions
- Adaptive Protection
- History
- Insights
- Quick Controls
- Charge Doctor controlled tests

## Charge Doctor guardrails

Charge Doctor compares observed telemetry under controlled conditions. It never labels a charger or cable as defective from one measurement. Personal comparison requires reliable prior tests using the same charging source.

## Monetization doctrine

**Free protects. Pro explains, compares and optimizes.**

Free always includes safety monitoring, reliability diagnostics, telemetry availability/provenance, Device Capability Map, session validity/reason codes and OEM/adaptive charge-limit detection.

Pro is a one-time Google Play purchase. It removes ads and unlocks advanced analysis surfaces, including full charging curves/phase analysis, Battery Health Lab, Charge Doctor advanced capabilities and extended Insights. No subscription.

## Battery Health Lab guardrails

Battery Health Lab may estimate full-charge capacity and a health percentage only when the device exposes compatible charge-counter data and the user provides/has a nominal design capacity. The value must always be labelled as an estimate, carry a confidence level and never be presented as an official OEM/Apple-equivalent state-of-health value.

## Advertising guardrails

Free ads must never receive Battery Guard battery telemetry, charging history, Health Lab data or Charge Doctor results as targeting input. Pro must remove Battery Guard ad placements.

## Non-goal v1

- AI/LLM
- social/community
- SMS automatici
- cloud/account obbligatorio
- controllo hardware universale/non verificato della ricarica
- battery-health % inventata

## Data truth

Ogni segnale deve dichiarare:
- availability;
- source;
- confidence;
- observed timestamp.

Una sessione mantiene separati:
- lifecycle quality: active / completed / interrupted / uncertain;
- validity: active / valid / partial / interrupted / excluded / uncertain;
- reason codes spiegabili.

Una sessione vecchia senza nuova evidenza resta leggibile, ma Battery Guard non inventa curve, source o reason codes retroattivi.

Solo le sessioni con validità sufficiente alimentano Insights e baseline compatibili.

## Release truth

La Evidence Ladder canonica è:
IMPLEMENTED -> STATICALLY CHECKED -> TESTED -> CI GREEN -> ARTIFACT BUILT -> TRUSTED RUNTIME VERIFIED -> PHYSICAL DEVICE VERIFIED -> DISTRIBUTION VERIFIED -> STORE READY -> PRODUCTION RELEASED.

Nessun livello implica automaticamente il successivo.


## Charging Intelligence doctrine — v1.5

Charge Doctor is no longer an all-or-nothing Premium feature.

**FREE**
- one charger + cable setup profile;
- controlled tests;
- qualitative Speed / Stability / Thermal / Overall bands;
- safety-relevant anomalies;
- qualitative Battery Stress.

**PRO**
- multiple setup profiles;
- numeric score breakdown;
- personal baseline delta;
- charger/cable ranking;
- setup trends;
- detailed Battery Stress exposure.

Scoring rules:
- never compare against an external generic device database;
- Speed requires enough reliable tests from the same setup;
- Stability uses sampled power behavior, not average watts alone;
- Thermal uses observed temperature evidence only;
- Overall is composed only from available sub-scores;
- missing evidence stays unavailable;
- Battery Stress is an exposure heuristic, never a claim of measured chemical degradation.

## Battery Intelligence doctrine — v1.7

Battery Intelligence remains deterministic, local-first and evidence-bounded.

**FREE**
- Battery Health summary when compatible charge-counter evidence exists;
- Android-reported health status shown separately from estimated capacity health;
- nominal-capacity setup;
- standard charging ETA from the current observed session.

**PRO**
- Health Lab 2 confidence score, uncertainty, smoothed trend and outlier inspector;
- Smart ETA using valid same-source personal charging history and available screen/taper context;
- Idle Drain Sentinel against the device's own comparable screen-off baseline.

Guardrails:
- Android `BATTERY_HEALTH_*` status is never presented as an OEM health percentage;
- estimated health is never presented without compatible evidence and nominal capacity;
- missing evidence remains unavailable/learning;
- Smart ETA never uses a generic external device database;
- screen ON/OFF context is used only when explicitly observed;
- Idle Drain never claims which app caused drain and excludes charging intervals;
- thresholds are heuristics for personal comparison, not chemical degradation measurements.

## Device Intelligence & Charge Protection doctrine — v1.8

**PRO — Device Battery Profile Live**
- Battery Guard may read non-unique Android make/model/product/SKU information to identify the phone;
- a live lookup is performed only after explicit user action;
- exact model-code resolution may use a current Google-Play-derived mapping;
- battery specifications come from a separately disclosed provider and keep source/match confidence;
- external stock capacity is reference evidence, not measured battery health;
- applying stock capacity to Health Lab requires explicit user action;
- low-confidence/fuzzy evidence must remain visibly uncertain.

**PRO — Charge Protection**
- the target is selectable from 70% to 100%;
- capability states are explicit: direct-control / OEM-system-setting / alert-only;
- Android public API limitations must never be hidden;
- where the OEM exposes its own battery-protection setting, Battery Guard guides the user and verifies behavior from live battery state;
- a future direct-control adapter may be enabled only when the specific device/platform capability is actually available and validated;
- COMMAND SENT != CHARGE STOPPED;
- VERIFIED STOP requires a recent observed `CHARGING -> NOT_CHARGING` transition on the same target/plug session, with the device still plugged and target reached; a static stopped snapshot is insufficient;
- no green/protected badge from intent launch, setting screen launch, command return, exception-free execution, or a target-unsupported OEM path alone.

**Smart Battery Care — isolated observation preview**

Owner-approved pre-D5 development only: implement, test automatically and open a Draft for the eight advisory phases (data quality, charging start, monitoring, progress toward the existing alert target, observed threshold or verified pause, post-session, care while unplugged, and recommendations), supported by the eight native observation statuses (unavailable, disconnected, charging, full, verified pause, connected/not charging without proof of a pause, discharging while connected, unknown status), the Daily, Longevity and Night informational profiles, and a local summary of current and recorded Battery Guard evidence. Use the existing notifications/settings and six locales; selecting a profile never changes charging, thresholds, background schedules or notification permissions. Do not imply that Android status, an estimate, or a remembered setting proves protection. Reuse the current data and access rules: estimates and reported values stay visibly distinct, unavailable data is not zero, and this preview does not unlock Pro metrics.

Approval covers isolated source and automated verification only. The D5 candidate, calibration rule, independent review, activation and merge conditions, artifact signing, physical validation, distribution and release gates are unchanged. This branch is not approved for signing, installation or distribution.

**Smart Battery Care 2.0 — isolated assistive extension**

Owner-approved isolated Draft only. A selected profile is still advisory. Only a separate, user-confirmed preview may change existing notification options or quiet hours. It must not enable the monitor, request permissions automatically or change charge-protection targets. Night advice does not schedule charging or guarantee a result. Recommendations, comparisons and reports are read-only interpretations of existing eligible evidence, not new calibrations. Net battery power is not charger output; no unsupported or incomparable sample receives a ranking or apparent measurement. A report export starts only after an explicit user action and confirmation of a local destination, with no raw telemetry identifiers or additional permissions. Safety information remains available in Free and existing Pro boundaries remain binding.

**D5 calibration rule**
Health Lab, Smart ETA, Idle Drain and charge-protection thresholds may be tuned only from physical evidence tied to an exact artifact/device. No formula is promoted merely because CI is green.

