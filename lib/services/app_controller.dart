import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/battery_snapshot.dart';
import '../models/battery_health_report.dart';
import '../models/battery_intelligence.dart';
import '../models/charge_protection.dart';
import '../models/device_battery_profile.dart';
import '../models/battery_stress.dart';
import '../models/charge_test.dart';
import '../models/charging_session.dart';
import '../models/charging_setup_profile.dart';
import '../models/history_entry.dart';
import '../models/monitoring_config.dart';
import '../models/reliability_status.dart';
import 'battery_intelligence_engine.dart';
import 'device_battery_profile_lookup.dart';
import 'feature_access.dart';
import 'native_battery_service.dart';
import 'premium_service.dart';

class AppController extends ChangeNotifier {
  AppController({NativeBatteryService? platform})
      : _platform = platform ?? NativeBatteryService.instance {
    premium = PremiumService(
      platform: _platform,
      onChanged: notifyListeners,
    );
  }

  final NativeBatteryService _platform;
  late final PremiumService premium;
  StreamSubscription<BatterySnapshot>? _subscription;
  Timer? _chargeProtectionExpiry;
  int _chargeProtectionRequest = 0;
  bool _chargeProtectionEventReadInFlight = false;
  bool _disposed = false;
  Timer? _chargeDoctorTimer;
  bool _chargeDoctorSamplePending = false;
  ActiveChargeTest? _chargeDoctorStopPending;
  ChargeTest? _unsavedChargeDoctorTest;
  Future<ChargeTest?>? _chargeDoctorWrite;
  bool _chargeDoctorClearing = false;
  bool get chargeDoctorSaving =>
      _chargeDoctorStopPending != null || _chargeDoctorWrite != null;
  bool get chargeDoctorSaveFailed =>
      _unsavedChargeDoctorTest != null && !chargeDoctorSaving;

  BatterySnapshot snapshot = BatterySnapshot.empty();
  BatteryHealthReport batteryHealthReport = BatteryHealthReport.empty;
  IdleDrainReport idleDrainReport = IdleDrainReport.empty;
  DeviceIdentity deviceIdentity = DeviceIdentity.empty;
  DeviceBatteryProfile deviceBatteryProfile =
      DeviceBatteryProfile.idle(DeviceIdentity.empty);
  ChargeProtectionCapability chargeProtectionCapability =
      ChargeProtectionCapability.unknown;
  ChargeProtectionState chargeProtectionState = ChargeProtectionState.disabled;
  MonitoringConfig config = MonitoringConfig.defaults();
  List<HistoryEntry> history = const [];
  List<ChargingSession> chargingSessions = const [];
  List<ChargeTest> chargeTests = const [];
  List<ChargingSetupProfile> chargingSetups = const [];
  ActiveChargeTest? activeChargeTest;
  ChargingSession? currentSession;
  ReliabilityStatus reliability = ReliabilityStatus.unknown;
  Locale? localeOverride;
  bool onboardingComplete = false;
  bool loading = true;
  bool notificationsGranted = false;
  bool deviceProfileLoading = false;
  String? lastError;

  bool get isWebPreview => kIsWeb;

  BatteryEtaEstimate get standardEta =>
      BatteryIntelligenceEngine.standardEta(
        snapshot: snapshot,
        currentSession: currentSession,
        targetLevel: config.targetLevel,
      );

  BatteryEtaEstimate get smartEta =>
      BatteryIntelligenceEngine.smartEta(
        snapshot: snapshot,
        currentSession: currentSession,
        history: chargingSessions,
        targetLevel: config.targetLevel,
      );

  BatteryEtaEstimate get effectiveEta =>
      premium.isPro && canUseFeature(BatteryGuardFeature.smartEta)
          ? smartEta
          : standardEta;

  bool canUseFeature(BatteryGuardFeature feature) =>
      FeatureCatalog.isEnabled(feature, isPro: premium.isPro);

  List<ChargingSetupProfile> get accessibleChargingSetups {
    if (premium.isPro ||
        canUseFeature(BatteryGuardFeature.multipleChargingSetups)) {
      return chargingSetups;
    }
    return chargingSetups.take(1).toList(growable: false);
  }

  Future<void> initialize() async {
    loading = true;
    notifyListeners();

    if (kIsWeb) {
      _initializeWebPreview();
      unawaited(premium.initialize(webPreview: true));
      return;
    }

    try {
      final values = await Future.wait<Object?>([
        _platform.getSnapshot(),
        _platform.getConfig(),
        _platform.getHistory(),
        _platform.getChargingSessions(),
        _platform.getCurrentChargingSession(),
        _platform.hasNotificationPermission(),
        _platform.getReliabilityStatus(),
        _platform.isOnboardingComplete(),
        _platform.getLocaleOverride(),
        _platform.getChargeTests(),
        _platform.getChargingSetups(),
        _platform.getBatteryHealthReport(),
        _platform.getIdleDrainReport(),
        _platform.getDeviceIdentity(),
        _platform.getChargeProtectionCapability(),
        _readChargeProtectionState(_platform.getChargeProtectionState),
      ]);
      snapshot = values[0] as BatterySnapshot;
      config = values[1] as MonitoringConfig;
      history = values[2] as List<HistoryEntry>;
      chargingSessions = values[3] as List<ChargingSession>;
      currentSession = values[4] as ChargingSession?;
      notificationsGranted = values[5] as bool;
      reliability = values[6] as ReliabilityStatus;
      onboardingComplete = values[7] as bool;
      final language = values[8] as String?;
      localeOverride =
          language == null || language.isEmpty ? null : Locale(language);
      chargeTests = values[9] as List<ChargeTest>;
      chargingSetups = values[10] as List<ChargingSetupProfile>;
      batteryHealthReport = values[11] as BatteryHealthReport;
      idleDrainReport = values[12] as IdleDrainReport;
      deviceIdentity = values[13] as DeviceIdentity;
      deviceBatteryProfile = DeviceBatteryProfile.idle(deviceIdentity);
      chargeProtectionCapability =
          values[14] as ChargeProtectionCapability;
      lastError = null;

      await _subscription?.cancel();
      _subscription = _platform.snapshots.listen(
        (value) {
          final previous = snapshot;
          snapshot = value;
          if (chargeProtectionState.isVerifiedStopped &&
              !_snapshotSupportsVerifiedStop(chargeProtectionState)) {
            _invalidateChargeProtectionProof();
          }
          if (config.enabled && config.chargeProtectionEnabled &&
              (previous.chargingObservationStatus != value.chargingObservationStatus ||
                  previous.isPlugged != value.isPlugged ||
                  previous.level != value.level ||
                  (value.chargingObservationStatus == 'NOT_CHARGING' &&
                      !chargeProtectionState.isVerifiedStopped))) {
            unawaited(_refreshChargeProtectionFromEvent());
          }
          notifyListeners();
          unawaited(_refreshCurrentSessionSilently());
        },
        onError: (Object error) {
          lastError = error.toString();
          notifyListeners();
        },
      );
      unawaited(premium.initialize(webPreview: false));
    } catch (error) {
      lastError = error.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void _initializeWebPreview() {
    final now = DateTime.now();
    deviceIdentity = const DeviceIdentity(
      manufacturer: 'Samsung',
      brand: 'Samsung',
      model: 'Galaxy S24',
      device: 'e3q',
      product: 'e3qxxx',
      sdkInt: 36,
      androidRelease: '16',
      socManufacturer: 'Qualcomm',
      socModel: 'SM8650',
    );
    deviceBatteryProfile = DeviceBatteryProfile(
      identity: deviceIdentity,
      status: DeviceSpecLookupStatus.found,
      nominalCapacityMah: 4855,
      typicalCapacityMah: 5000,
      maxChargePowerW: 45,
      sourceName: 'Web Preview source',
      sourceUrl: 'https://example.invalid',
      sourceConfidence: 'medium',
      exactMatch: true,
      matchedDeviceName: 'Samsung Galaxy S24',
      fetchedAt: now,
    );
    chargeProtectionCapability = const ChargeProtectionCapability(
      adapterId: 'samsung_battery_protection',
      mode: ChargeProtectionMode.systemSetting,
      supportsDirectControl: false,
      systemLimitAvailable: true,
      supportedTargets: <int>[80, 85, 90, 95],
      confidence: 'medium',
      guideCode: 'samsung_battery_protection',
      manufacturer: 'Samsung',
      model: 'Galaxy S24',
    );
    chargeProtectionState = ChargeProtectionState(
      enabled: true,
      targetLevel: 80,
      verification: ChargeProtectionVerification.verifiedStopped,
      observedLevel: 80,
      observedIsCharging: false,
      observedIsPlugged: true,
      verifiedAt: now,
      requiresUserAction: true,
    );
    snapshot = BatterySnapshot.fromMap({
      'level': 76,
      'temperatureC': 34.2,
      'voltageMv': 4230,
      'currentMa': 2870.0,
      'powerW': 12.1,
      'temperatureAvailable': true,
      'voltageAvailable': true,
      'currentAvailable': true,
      'powerAvailable': true,
      'chargeCounterAvailable': true,
      'chargeCounterMah': 3820.0,
      'cycleCount': 187,
      'status': 'Charging',
      'health': 'Good',
      'technology': 'Li-ion',
      'isCharging': true,
      'isPlugged': true,
      'plugType': 'AC charger',
      'isPowerSaveMode': false,
      'screenInteractive': false,
      'screenStateAvailable': true,
      'timestamp': now.millisecondsSinceEpoch,
      'signals': {
        'level': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'high',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'temperature': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'high',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'voltage': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'high',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'current': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'medium',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'power': {
          'available': true,
          'source': 'calculated',
          'confidence': 'medium',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'chargeCounter': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'medium',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'cycleCount': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'high',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'status': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'high',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'health': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'medium',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'technology': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'medium',
          'observedAt': now.millisecondsSinceEpoch,
        },
        'plugType': {
          'available': true,
          'source': 'system_reported',
          'confidence': 'high',
          'observedAt': now.millisecondsSinceEpoch,
        },
      },
    });
    config = MonitoringConfig.defaults().copyWith(
      enabled: true,
      lowLevel: 20,
      targetLevel: 80,
      chargeProtectionEnabled: true,
    );
    batteryHealthReport = const BatteryHealthReport(
      nominalCapacityMah: 5000,
      estimatedFullCapacityMah: 4560,
      estimatedHealthPercent: 91.2,
      confidence: 'high',
      sampleCount: 12,
      cycleCount: 187,
      trendPercent: -2.8,
      averageTemperatureC: 32.4,
      maxTemperatureC: 41.1,
      estimatorVersion: 'health_lab_2',
      reportedHealthStatus: 'Good',
      reportedHealthAvailable: true,
      confidenceScore: 88,
      totalSampleCount: 15,
      outlierCount: 3,
      socSpread: 52,
      dispersionPercent: 5.2,
      uncertaintyPercent: 1.8,
      trendDirection: 'down',
    );
    idleDrainReport = const IdleDrainReport(
      status: 'normal',
      confidence: 'high',
      segmentCount: 11,
      baselineRatePercentPerHour: 0.42,
      recentRatePercentPerHour: 0.48,
      deltaPercent: 14.3,
      powerSaveMode: false,
      recentSegments: [],
    );
    reliability = ReliabilityStatus.fromMap({
      'notificationsGranted': true,
      'notificationsGloballyEnabled': true,
      'monitorChannelEnabled': true,
      'alertChannelEnabled': true,
      'highChargeChannelEnabled': true,
      'lowBatteryChannelEnabled': true,
      'quietChannelEnabled': true,
      'batteryOptimizationIgnored': true,
      'monitoringRequested': true,
      'serviceHealthy': true,
      'manufacturer': 'Web Preview',
    });
    notificationsGranted = true;
    onboardingComplete = true;
    chargingSessions = List.generate(5, (index) {
      final start = now.subtract(Duration(days: index + 1, hours: 2));
      final end = start.add(Duration(minutes: 58 + index * 4));
      final points = List.generate(9, (pointIndex) {
        final fraction = pointIndex / 8;
        final timestamp = start.add(
          Duration(
            milliseconds:
                (end.difference(start).inMilliseconds * fraction).round(),
          ),
        );
        final level = (28 + index * 3 + (54 * fraction)).round().clamp(0, 100);
        final power = pointIndex < 5
            ? 18.0 + index + pointIndex * 0.8
            : 21.0 + index - (pointIndex - 4) * 3.0;
        return {
          'timestamp': timestamp.millisecondsSinceEpoch,
          'level': level,
          'isCharging': true,
          'isPlugged': true,
          'temperatureAvailable': true,
          'temperatureC': 29.5 + pointIndex * 0.6,
          'voltageAvailable': true,
          'voltageV': 4.0 + fraction * 0.25,
          'currentAvailable': true,
          'currentMa': 3500.0 - pointIndex * 120,
          'powerAvailable': true,
          'powerW': power.clamp(3.0, 30.0),
        };
      });

      return ChargingSession.fromMap({
        'id': 'web-$index',
        'startedAt': start.millisecondsSinceEpoch,
        'endedAt': end.millisecondsSinceEpoch,
        'lastObservedAt': end.millisecondsSinceEpoch,
        'startLevel': 28 + index * 3,
        'currentLevel': 82 + index,
        'endLevel': 82 + index,
        'startTemperatureC': 29.5,
        'currentTemperatureC': 34.0 + index * 0.4,
        'maxTemperatureC': 35.0 + index * 0.5,
        'temperatureAvailable': true,
        'averagePowerW': 15.0 + index,
        'averageCurrentMa': 3500,
        'percentPerHour': 45.0 - index * 2,
        'estimatedMinutesToTarget': -1,
        'plugType': index.isEven ? 'AC charger' : 'USB',
        'targetLevel': 80,
        'completed': true,
        'quality': 'completed',
        'validity': index == 4 ? 'partial' : 'valid',
        'reasonCodes': index == 4
            ? ['POWER_DATA_MISSING', 'USER_UNPLUGGED']
            : ['USER_UNPLUGGED'],
        'oemChargeLimitDetected': index == 0,
        'oemChargeLimitLevel': index == 0 ? 80 : -1,
        'curvePoints': points,
      });
    });
    history = const [];
    currentSession = ChargingSession.fromMap({
      'id': 'web-current',
      'startedAt': now.subtract(const Duration(minutes: 30)).millisecondsSinceEpoch,
      'lastObservedAt': now.millisecondsSinceEpoch,
      'startLevel': 60,
      'currentLevel': 76,
      'endLevel': 76,
      'startTemperatureC': 30.0,
      'currentTemperatureC': 34.2,
      'maxTemperatureC': 34.7,
      'temperatureAvailable': true,
      'averagePowerW': 16.8,
      'averageCurrentMa': 3700,
      'percentPerHour': 32.0,
      'estimatedMinutesToTarget': 8,
      'plugType': 'AC charger',
      'targetLevel': 80,
      'completed': false,
      'quality': 'active',
      'validity': 'active',
      'reasonCodes': const [],
      'curvePoints': [
        {
          'timestamp': now.subtract(const Duration(minutes: 30)).millisecondsSinceEpoch,
          'level': 60,
          'isCharging': true,
          'isPlugged': true,
          'screenStateAvailable': true,
          'screenInteractive': false,
        },
        {
          'timestamp': now.millisecondsSinceEpoch,
          'level': 76,
          'isCharging': true,
          'isPlugged': true,
          'screenStateAvailable': true,
          'screenInteractive': false,
        },
      ],
    });
    chargingSetups = [
      ChargingSetupProfile(
        id: 'web-samsung-25w',
        name: 'Samsung 25 W + cavo originale',
        chargerName: 'Samsung 25 W',
        cableName: 'Cavo originale',
        source: 'AC charger',
        notes: '',
        createdAt: now.subtract(const Duration(days: 30)),
        updatedAt: now,
      ),
      ChargingSetupProfile(
        id: 'web-travel-20w',
        name: 'Travel 20 W + USB-C',
        chargerName: 'Travel 20 W',
        cableName: 'USB-C',
        source: 'AC charger',
        notes: '',
        createdAt: now.subtract(const Duration(days: 20)),
        updatedAt: now.subtract(const Duration(days: 1)),
      ),
    ];
    chargeTests = List.generate(6, (index) {
      final end = now.subtract(Duration(days: index + 1));
      final start = end.subtract(const Duration(minutes: 5));
      final primary = index < 4;
      final profile = primary ? chargingSetups[0] : chargingSetups[1];
      final power = primary ? 20.8 - index * 0.35 : 15.1 - (index - 4) * 0.4;
      return ChargeTest(
        id: 'web-test-$index',
        profileId: profile.id,
        label: profile.displayName,
        chargerName: profile.chargerName,
        cableName: profile.cableName,
        startedAt: start,
        endedAt: end,
        startLevel: 35 + index * 3,
        endLevel: 40 + index * 3,
        averagePowerW: power,
        peakPowerW: power + 2.8,
        averageCurrentMa: primary ? 4200 : 3200,
        averageVoltageV: 4.25,
        startTemperatureC: 30.0,
        averageTemperatureC: primary ? 33.0 : 32.0,
        maxTemperatureC: primary ? 35.0 + index * 0.3 : 34.0,
        temperatureAvailable: true,
        samples: 15,
        source: profile.source,
        confidence: ChargeTestConfidence.high,
        powerCoefficientOfVariation: primary ? 0.07 + index * 0.01 : 0.14,
        powerDropCount: primary ? (index == 3 ? 1 : 0) : 2,
        stressAvailable: true,
        stressScore: primary ? 18.0 + index * 2 : 28.0,
        highSocMinutes: 0,
        hotMinutes: primary ? 0 : 1.5,
        veryHotMinutes: 0,
        highVoltageMinutes: 0,
        highPowerHeatMinutes: 0,
      );
    });
    loading = false;
    notifyListeners();
  }

  Future<void> _refreshCurrentSessionSilently() async {
    if (kIsWeb) return;
    try {
      currentSession = await _platform.getCurrentChargingSession();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshSnapshot() async {
    if (kIsWeb) {
      notifyListeners();
      return;
    }
    try {
      final values = await Future.wait<Object?>([
        _platform.getSnapshot(),
        _platform.getCurrentChargingSession(),
        _platform.getBatteryHealthReport(),
        _platform.getIdleDrainReport(),
        _readChargeProtectionState(_platform.getChargeProtectionState),
      ]);
      snapshot = values[0] as BatterySnapshot;
      currentSession = values[1] as ChargingSession?;
      batteryHealthReport = values[2] as BatteryHealthReport;
      idleDrainReport = values[3] as IdleDrainReport;
      notifyListeners();
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
    }
  }

  Future<void> refreshReliability() async {
    if (kIsWeb) {
      notifyListeners();
      return;
    }
    try {
      reliability = await _platform.getReliabilityStatus();
      notificationsGranted = reliability.notificationsGranted;
      notifyListeners();
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
    }
  }

  Future<void> repairMonitoring() async {
    if (kIsWeb) return;
    await _platform.repairMonitoring();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await refreshReliability();
  }

  Future<void> completeOnboarding() async {
    onboardingComplete = true;
    notifyListeners();
    if (!kIsWeb) {
      await _platform.setOnboardingComplete(true);
      await refreshReliability();
    }
  }

  Future<void> setLocaleOverride(String? languageCode) async {
    localeOverride =
        languageCode == null || languageCode.isEmpty
            ? null
            : Locale(languageCode);
    notifyListeners();
    if (!kIsWeb) {
      await _platform.setLocaleOverride(languageCode);
    }
  }

  Future<void> updateConfig(MonitoringConfig next) async {
    final previous = config;
    config = next;
    if (!kIsWeb &&
        (next.enabled != previous.enabled ||
            next.chargeProtectionEnabled != previous.chargeProtectionEnabled ||
            next.targetLevel != previous.targetLevel)) {
      _invalidateChargeProtectionProof();
    }
    notifyListeners();
    if (kIsWeb) return;

    try {
      await _platform.setConfig(next);
      lastError = null;
      await refreshReliability();
    } catch (error) {
      config = previous;
      lastError = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setEnabled(bool value) =>
      updateConfig(config.copyWith(enabled: value));

  Future<void> setLowLevel(int value) =>
      updateConfig(config.copyWith(lowLevel: value));

  Future<void> setTargetLevel(int value) =>
      updateConfig(config.copyWith(targetLevel: value));

  Future<void> setTemperatureThreshold(double value) =>
      updateConfig(config.copyWith(temperatureThresholdC: value));

  Future<void> refreshHistory() async {
    if (kIsWeb) {
      notifyListeners();
      return;
    }
    try {
      final values = await Future.wait<Object>([
        _platform.getHistory(),
        _platform.getChargingSessions(),
      ]);
      history = values[0] as List<HistoryEntry>;
      chargingSessions = values[1] as List<ChargingSession>;
      notifyListeners();
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
    }
  }

  Future<void> clearHistory() async {
    if (!kIsWeb) await _platform.clearHistory();
    history = const [];
    chargingSessions = const [];
    notifyListeners();
  }

  Future<bool> requestNotificationPermission() async {
    if (kIsWeb) return true;
    notificationsGranted = await _platform.requestNotificationPermission();
    await refreshReliability();
    return notificationsGranted;
  }

  Future<void> openBatterySettings() async {
    if (!kIsWeb) await _platform.openBatterySettings();
  }

  Future<void> openNotificationSettings() async {
    if (!kIsWeb) await _platform.openNotificationSettings();
  }

  Future<void> refreshDeviceBatteryProfile() async {
    if (!canUseFeature(BatteryGuardFeature.deviceBatteryProfileLive)) return;
    deviceProfileLoading = true;
    notifyListeners();
    try {
      if (kIsWeb) {
        deviceProfileLoading = false;
        notifyListeners();
        return;
      }
      deviceBatteryProfile =
          await lookupDeviceBatteryProfile(deviceIdentity);
      lastError = null;
    } catch (error) {
      lastError = error.toString();
    } finally {
      deviceProfileLoading = false;
      notifyListeners();
    }
  }

  Future<void> applyDeviceCapacityToHealthLab() async {
    final capacity = deviceBatteryProfile.preferredCapacityMah;
    if (capacity == null || capacity <= 0) return;
    await setNominalCapacityMah(capacity);
  }

  Future<void> setChargeProtectionEnabled(bool value) async {
    if (!canUseFeature(BatteryGuardFeature.chargeProtection)) return;
    await updateConfig(
      config.copyWith(
        chargeProtectionEnabled: value,
        enabled: value ? true : config.enabled,
      ),
    );
    await verifyChargeProtection();
  }

  Future<void> verifyChargeProtection() async {
    if (kIsWeb) {
      notifyListeners();
      return;
    }
    try {
      await _readChargeProtectionState(_platform.verifyChargeProtection);
      if (_disposed) return;
      chargeProtectionCapability =
          await _platform.getChargeProtectionCapability();
      if (!_disposed) notifyListeners();
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
    }
  }

  bool _snapshotSupportsVerifiedStop(ChargeProtectionState state) =>
      snapshot.isPlugged &&
      snapshot.chargingObservationStatus == 'NOT_CHARGING' &&
      snapshot.level == state.observedLevel;

  void _invalidateChargeProtectionProof() {
    _chargeProtectionRequest++;
    _chargeProtectionExpiry?.cancel();
    _chargeProtectionExpiry = null;
    chargeProtectionState = chargeProtectionState.withoutVerifiedStop();
  }

  Future<ChargeProtectionState?> _readChargeProtectionState(
    Future<ChargeProtectionState> Function() read, {
    bool checkSnapshot = false,
  }) async {
    final request = ++_chargeProtectionRequest;
    final elapsed = Stopwatch()..start();
    final state = await read();
    if (_disposed || request != _chargeProtectionRequest) return null;
    _chargeProtectionExpiry?.cancel();
    _chargeProtectionExpiry = null;
    final remaining = state.verificationValidForMs - elapsed.elapsedMilliseconds;
    if (!state.isVerifiedStopped) {
      chargeProtectionState = state;
    } else if (remaining <= 0 ||
        ((checkSnapshot ||
                _subscription != null ||
                snapshot.chargingObservationStatus != null) &&
            !_snapshotSupportsVerifiedStop(state))) {
      chargeProtectionState = state.withoutVerifiedStop();
    } else {
      chargeProtectionState = state;
      _chargeProtectionExpiry = Timer(Duration(milliseconds: remaining), () {
        if (_disposed || !identical(chargeProtectionState, state)) return;
        chargeProtectionState = state.withoutVerifiedStop();
        _chargeProtectionExpiry = null;
        notifyListeners();
      });
    }
    return chargeProtectionState;
  }

  Future<void> _refreshChargeProtectionFromEvent() async {
    if (_chargeProtectionEventReadInFlight || _disposed) return;
    _chargeProtectionEventReadInFlight = true;
    try {
      await _readChargeProtectionState(
        _platform.getChargeProtectionState,
        checkSnapshot: true,
      );
      if (!_disposed) notifyListeners();
    } catch (_) {
      // The event cannot establish protection if the native observer is unavailable.
    } finally {
      _chargeProtectionEventReadInFlight = false;
    }
  }

  Future<bool> openChargeProtectionSettings() async {
    if (kIsWeb) return false;
    return _platform.openChargeProtectionSettings();
  }

  Future<bool> testAlert() async {
    if (kIsWeb) return true;
    return _platform.testAlert();
  }

  Future<bool> testHighAlert() async {
    if (kIsWeb) return true;
    return _platform.testHighAlert();
  }

  Future<bool> testLowAlert() async {
    if (kIsWeb) return true;
    return _platform.testLowAlert();
  }

  Future<void> refreshBatteryHealth() async {
    await refreshBatteryIntelligence();
  }

  Future<void> refreshBatteryIntelligence() async {
    if (kIsWeb) {
      notifyListeners();
      return;
    }
    try {
      final values = await Future.wait<Object>([
        _platform.getBatteryHealthReport(),
        _platform.getIdleDrainReport(),
      ]);
      batteryHealthReport = values[0] as BatteryHealthReport;
      idleDrainReport = values[1] as IdleDrainReport;
      notifyListeners();
    } catch (error) {
      lastError = error.toString();
      notifyListeners();
    }
  }

  Future<void> setNominalCapacityMah(int value) async {
    if (kIsWeb) {
      batteryHealthReport =
          batteryHealthReport.withNominalCapacity(value);
      notifyListeners();
      return;
    }
    batteryHealthReport = await _platform.setNominalCapacityMah(value);
    notifyListeners();
  }

  Future<String?> startChargeDoctorTest(
    ChargingSetupProfile setup,
  ) async {
    if (_chargeDoctorClearing || activeChargeTest != null) return null;
    if (!premium.isPro &&
        chargingSetups.isNotEmpty &&
        accessibleChargingSetups.every((item) => item.id != setup.id)) {
      return 'premium_required';
    }

    final first = await _readChargeDoctorSnapshot();
    if (_chargeDoctorClearing || activeChargeTest != null) return null;
    if (first == null) return 'power_unavailable';
    if (!first.isPlugged) return 'not_plugged';
    if (!first.isActivelyCharging) return 'not_charging';
    if (!_hasChargeDoctorMeasurement(first)) {
      return 'power_unavailable';
    }

    final active = ActiveChargeTest(
      profileId: setup.id,
      label: setup.displayName,
      chargerName: setup.chargerName,
      cableName: setup.cableName,
      startedAt: DateTime.now(),
      startLevel: first.level,
      startTemperatureC:
          first.temperatureAvailable ? first.temperatureC : 0,
      source: first.plugType,
    );
    activeChargeTest = active;
    _addChargeDoctorSample(active, first);
    notifyListeners();

    _chargeDoctorTimer?.cancel();
    _chargeDoctorTimer = Timer.periodic(
      _chargeDoctorSampleInterval,
      (_) => unawaited(_sampleChargeDoctor()),
    );
    return null;
  }

  Duration get _chargeDoctorSampleInterval =>
      Duration(seconds: kIsWeb ? 5 : 20);

  Future<BatterySnapshot?> _readChargeDoctorSnapshot() async {
    if (kIsWeb) return snapshot;
    try {
      return await _platform.getSnapshot();
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _sampleChargeDoctor() async {
    final active = activeChargeTest;
    if (active == null ||
        _chargeDoctorSamplePending ||
        _unsavedChargeDoctorTest != null ||
        identical(active, _chargeDoctorStopPending)) {
      return;
    }

    _chargeDoctorSamplePending = true;
    try {
      final value = await _readChargeDoctorSnapshot();
      if (!identical(activeChargeTest, active) ||
          identical(active, _chargeDoctorStopPending)) {
        return;
      }
      if (value == null) {
        // A failed read is neither a terminal event nor evidence of coverage.
        active.hasRejectedMeasurement = true;
        return;
      }
      if (!_isChargeDoctorSampleFromActiveSource(active, value)) {
        // A terminal observation is not a measurement; do not read again
        // after disconnecting or changing sources.
        await _finishChargeDoctorTest(active);
        return;
      }
      if (_addChargeDoctorSample(active, value)) notifyListeners();
    } finally {
      _chargeDoctorSamplePending = false;
    }
  }

  bool _isChargeDoctorSampleFromActiveSource(
    ActiveChargeTest active,
    BatterySnapshot value,
  ) =>
      value.isActivelyCharging && value.plugType == active.source;

  bool _hasChargeDoctorMeasurement(BatterySnapshot value) =>
      value.powerAvailable &&
      value.currentAvailable &&
      value.powerW.isFinite &&
      value.powerW >= 0 &&
      value.currentMa.isFinite &&
      value.currentMa >= 0;

  bool _addChargeDoctorSample(
    ActiveChargeTest active,
    BatterySnapshot value,
  ) {
    if (!_isChargeDoctorSampleFromActiveSource(active, value)) return false;
    final previous =
        active.observations.isEmpty ? null : active.observations.last;
    final latest = active.latestMeasurementTimestamp ?? previous?.timestamp;
    if (latest != null && !value.timestamp.isAfter(latest)) return false;
    active.latestMeasurementTimestamp = value.timestamp;

    // A negative net current or unavailable telemetry is not a measurement.
    // Keep the break so the next valid point does not imply continuous charge.
    if (!_hasChargeDoctorMeasurement(value)) {
      active.hasRejectedMeasurement = true;
      return false;
    }

    final continuesPrevious = previous != null &&
        !active.hasRejectedMeasurement &&
        value.timestamp.difference(previous.timestamp) <=
            _chargeDoctorSampleInterval * 2;
    active.hasRejectedMeasurement = false;

    final power = value.powerW;
    final current = value.currentMa;
    final voltage = value.voltageAvailable ? value.voltageV : null;
    final temperature =
        value.temperatureAvailable ? value.temperatureC : null;

    active.powers.add(power);
    active.currents.add(current);
    if (voltage != null) active.voltages.add(voltage);
    if (temperature != null) active.temperatures.add(temperature);

    active.observations.add(
      ChargeTestObservation(
        timestamp: value.timestamp,
        level: value.level,
        powerW: power,
        currentMa: current,
        voltageV: voltage,
        temperatureC: temperature,
        continuesPrevious: continuesPrevious,
      ),
    );
    return true;
  }

  Future<ChargeTest?> stopChargeDoctorTest() async {
    final active = activeChargeTest;
    if (active == null || identical(active, _chargeDoctorStopPending)) {
      return null;
    }
    _chargeDoctorStopPending = active;
    notifyListeners();
    try {
      if (_unsavedChargeDoctorTest case final pending?) {
        return await _saveFinishedChargeDoctorTest(active, pending);
      }
      final finalSnapshot = await _readChargeDoctorSnapshot();
      if (!identical(activeChargeTest, active)) return null;
      if (finalSnapshot != null) _addChargeDoctorSample(active, finalSnapshot);
      return await _finishChargeDoctorTest(active);
    } finally {
      if (identical(active, _chargeDoctorStopPending)) {
        _chargeDoctorStopPending = null;
        if (!_disposed) notifyListeners();
      }
    }
  }

  Future<ChargeTest?> _finishChargeDoctorTest(ActiveChargeTest active) async {
    if (!identical(activeChargeTest, active)) return null;
    _chargeDoctorTimer?.cancel();
    _chargeDoctorTimer = null;

    final endedAt = DateTime.now();
    // A long wait after the last valid measurement, or an interruption
    // between measurements, is not observed charge time.
    var covered = Duration.zero;
    for (var index = 1; index < active.observations.length; index++) {
      final gap = active.observations[index].timestamp
          .difference(active.observations[index - 1].timestamp);
      if (active.observations[index].continuesPrevious &&
          gap > Duration.zero &&
          gap <= _chargeDoctorSampleInterval * 2) {
        covered += gap;
      }
    }

    final confidence = covered.inMinutes >= 5 && active.samples >= 10
        ? ChargeTestConfidence.high
        : covered.inMinutes >= 2 && active.samples >= 4
            ? ChargeTestConfidence.medium
            : ChargeTestConfidence.low;

    final temperatures = active.temperatures;
    final stress = BatteryStressAnalysis.fromSamples(
      [
        for (final sample in active.observations)
          BatteryStressSample(
            timestamp: sample.timestamp,
            level: sample.level,
            temperatureC: sample.temperatureC,
            voltageV: sample.voltageV,
            powerW: sample.powerW,
            continuesPrevious: sample.continuesPrevious,
          ),
      ],
    );
    final test = ChargeTest(
      id: endedAt.microsecondsSinceEpoch.toString(),
      profileId: active.profileId,
      label: active.label,
      chargerName: active.chargerName,
      cableName: active.cableName,
      startedAt: active.startedAt,
      endedAt: endedAt,
      startLevel: active.startLevel,
      endLevel: active.observations.last.level,
      averagePowerW: active.average(active.powers),
      peakPowerW: active.peak(active.powers),
      averageCurrentMa: active.average(active.currents),
      averageVoltageV: active.average(active.voltages),
      startTemperatureC: active.startTemperatureC,
      averageTemperatureC: active.average(temperatures),
      maxTemperatureC: temperatures.isEmpty
          ? 0
          : temperatures.reduce((a, b) => a > b ? a : b),
      temperatureAvailable: temperatures.isNotEmpty,
      samples: active.samples,
      source: active.source,
      confidence: confidence,
      powerCoefficientOfVariation:
          active.coefficientOfVariation(active.powers),
      powerDropCount: active.powerDropCount(),
      stressAvailable: stress.dataSufficient,
      stressScore: stress.dataSufficient ? stress.score : 0,
      highSocMinutes: stress.highSocMinutes,
      hotMinutes: stress.hotMinutes,
      veryHotMinutes: stress.veryHotMinutes,
      highVoltageMinutes: stress.highVoltageMinutes,
      highPowerHeatMinutes: stress.highPowerHeatMinutes,
    );

    _unsavedChargeDoctorTest = test;
    return _saveFinishedChargeDoctorTest(active, test);
  }

  Future<ChargeTest?> _saveFinishedChargeDoctorTest(
    ActiveChargeTest active,
    ChargeTest test,
  ) async {
    final inFlight = _chargeDoctorWrite;
    if (inFlight != null) return inFlight;
    final result = _commitChargeDoctorTest(active, test);
    _chargeDoctorWrite = result;
    if (!_disposed) notifyListeners();
    try {
      return await result;
    } finally {
      _chargeDoctorWrite = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<ChargeTest?> _commitChargeDoctorTest(
    ActiveChargeTest active,
    ChargeTest test,
  ) async {
    try {
      if (!kIsWeb) await _platform.saveChargeTest(test);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }

    if (_disposed || !identical(activeChargeTest, active)) return null;
    _unsavedChargeDoctorTest = null;
    activeChargeTest = null;
    chargeTests = [test, ...chargeTests.where((item) => item.id != test.id)]
        .take(50)
        .toList(growable: false);
    return test;
  }

  Future<String?> saveChargingSetup({
    String? id,
    required String name,
    required String chargerName,
    required String cableName,
    String notes = '',
  }) async {
    final normalizedName = name.trim();
    final normalizedCharger = chargerName.trim();
    final normalizedCable = cableName.trim();
    if (normalizedName.isEmpty &&
        normalizedCharger.isEmpty &&
        normalizedCable.isEmpty) {
      return 'invalid_setup';
    }

    final existingId = id?.trim() ?? '';
    final creating = existingId.isEmpty;
    if (creating &&
        !premium.isPro &&
        chargingSetups.isNotEmpty &&
        !canUseFeature(BatteryGuardFeature.multipleChargingSetups)) {
      return 'premium_required';
    }

    final now = DateTime.now();
    ChargingSetupProfile? existing;
    if (existingId.isNotEmpty) {
      for (final item in chargingSetups) {
        if (item.id == existingId) {
          existing = item;
          break;
        }
      }
    }
    final profile = ChargingSetupProfile(
      id: existing?.id ?? now.microsecondsSinceEpoch.toString(),
      name: normalizedName.isNotEmpty
          ? normalizedName
          : [normalizedCharger, normalizedCable]
              .where((value) => value.isNotEmpty)
              .join(' + '),
      chargerName: normalizedCharger,
      cableName: normalizedCable,
      source: snapshot.plugType,
      notes: notes.trim(),
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );

    chargingSetups = [
      profile,
      ...chargingSetups.where((item) => item.id != profile.id),
    ];
    notifyListeners();
    if (!kIsWeb) await _platform.saveChargingSetup(profile);
    return profile.id;
  }

  Future<void> deleteChargingSetup(String id) async {
    if (activeChargeTest?.profileId == id) return;
    chargingSetups =
        chargingSetups.where((item) => item.id != id).toList(growable: false);
    notifyListeners();
    if (!kIsWeb) await _platform.deleteChargingSetup(id);
  }

  Future<void> clearChargeTests() async {
    if (_chargeDoctorClearing) return;
    _chargeDoctorClearing = true;
    _chargeDoctorTimer?.cancel();
    _chargeDoctorTimer = null;
    activeChargeTest = null;
    _unsavedChargeDoctorTest = null;
    if (!_disposed) notifyListeners();
    try {
      await _chargeDoctorWrite;
      if (_disposed) return;
      if (!kIsWeb) await _platform.clearChargeTests();
      if (!_disposed) chargeTests = const [];
    } finally {
      _chargeDoctorClearing = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _chargeProtectionExpiry?.cancel();
    activeChargeTest = null;
    _chargeDoctorTimer?.cancel();
    _subscription?.cancel();
    premium.dispose();
    super.dispose();
  }
}
