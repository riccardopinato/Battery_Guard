import 'package:flutter/foundation.dart';

import 'native_battery_service.dart';

/// Informational preference only; these values never feed monitoring config.
enum BatteryCareProfile {
  daily,
  longevity,
  night;

  static BatteryCareProfile? fromStorage(String? value) => switch (value) {
    'daily' => daily,
    'longevity' => longevity,
    'night' => night,
    _ => null,
  };
}

abstract interface class BatteryCareProfileStore {
  bool get persistsAcrossRestarts;
  Future<BatteryCareProfile?> load();
  Future<void> save(BatteryCareProfile profile);
}

class PlatformBatteryCareProfileStore implements BatteryCareProfileStore {
  PlatformBatteryCareProfileStore({
    NativeBatteryService? platform,
    TargetPlatform? targetPlatform,
  }) : _platform = platform ?? NativeBatteryService.instance,
       _targetPlatform = targetPlatform ?? defaultTargetPlatform;

  final NativeBatteryService _platform;
  final TargetPlatform _targetPlatform;

  // Non-Android previews must not claim this is a durable preference.
  static BatteryCareProfile? _previewProfile;

  @override
  bool get persistsAcrossRestarts =>
      !kIsWeb && _targetPlatform == TargetPlatform.android;

  @override
  Future<BatteryCareProfile?> load() async => persistsAcrossRestarts
      ? BatteryCareProfile.fromStorage(await _platform.getBatteryCareProfile())
      : _previewProfile;

  @override
  Future<void> save(BatteryCareProfile profile) async {
    if (persistsAcrossRestarts) {
      await _platform.setBatteryCareProfile(profile.name);
    } else {
      _previewProfile = profile;
    }
  }
}
