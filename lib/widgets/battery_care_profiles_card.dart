import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/generated/app_localizations.dart';
import '../services/battery_care_profile_store.dart';
import '../services/app_controller.dart';
import 'battery_care_notification_editor.dart';

class BatteryCareProfilesCard extends StatefulWidget {
  const BatteryCareProfilesCard({
    super.key,
    this.store,
    this.controller,
    this.onOpenNotificationSettings,
  });

  final BatteryCareProfileStore? store;
  final AppController? controller;

  /// Explicitly opens the existing system route; choosing a profile never does.
  final Future<void> Function()? onOpenNotificationSettings;

  @override
  State<BatteryCareProfilesCard> createState() =>
      _BatteryCareProfilesCardState();
}

enum _ProfileError { load, save, openSettings }

class _BatteryCareProfilesCardState extends State<BatteryCareProfilesCard> {
  late final BatteryCareProfileStore _store;
  BatteryCareProfile? _selected;
  _ProfileError? _error;
  bool _loading = true;
  bool _saving = false;
  bool _openingSettings = false;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? PlatformBatteryCareProfileStore();
    _load();
  }

  Future<void> _load() async {
    try {
      final profile = await _store.load();
      if (!mounted) return;
      setState(() {
        _selected = profile;
        _error = null;
        _loading = false;
      });
    } on PlatformException {
      _failLoading();
    } on MissingPluginException {
      _failLoading();
    }
  }

  void _failLoading() {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = _ProfileError.load;
    });
  }

  Future<void> _choose(BatteryCareProfile? profile) async {
    if (profile == null ||
        profile == _selected ||
        _loading ||
        _saving ||
        _error == _ProfileError.load) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _store.save(profile);
      if (!mounted) return;
      setState(() => _selected = profile);
    } on PlatformException {
      if (mounted) setState(() => _error = _ProfileError.save);
    } on MissingPluginException {
      if (mounted) setState(() => _error = _ProfileError.save);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openSettings() async {
    final open = widget.onOpenNotificationSettings;
    if (open == null || _openingSettings) return;
    setState(() => _openingSettings = true);
    try {
      await open();
      if (mounted && _error == _ProfileError.openSettings) {
        setState(() => _error = null);
      }
    } on PlatformException {
      _failOpening();
    } on MissingPluginException {
      _failOpening();
    } finally {
      if (mounted) setState(() => _openingSettings = false);
    }
  }

  void _failOpening() {
    if (!mounted || _error == _ProfileError.load) return;
    setState(() => _error = _ProfileError.openSettings);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final errorMessage = switch (_error) {
      _ProfileError.load => l10n.careProfilesLoadError,
      _ProfileError.save => l10n.careProfilesSaveError,
      _ProfileError.openSettings => l10n.careProfilesOpeningError,
      null => null,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.careProfilesTitle,
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 4),
            Text(l10n.careProfilesBody),
            if (!_store.persistsAcrossRestarts)
              Text(l10n.careProfilesSessionOnly),
            if (_loading || _saving)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              ),
            RadioGroup<BatteryCareProfile>(
              groupValue: _selected,
              onChanged: _choose,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (profile, title, body) in [
                    (
                      BatteryCareProfile.daily,
                      l10n.careProfileDaily,
                      l10n.careProfileDailyBody,
                    ),
                    (
                      BatteryCareProfile.longevity,
                      l10n.careProfileLongevity,
                      l10n.careProfileLongevityBody,
                    ),
                    (
                      BatteryCareProfile.night,
                      l10n.careProfileNight,
                      l10n.careProfileNightBody,
                    ),
                  ])
                    RadioListTile<BatteryCareProfile>(
                      value: profile,
                      enabled:
                          !_loading && !_saving && _error != _ProfileError.load,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(title),
                      subtitle: Text(body),
                    ),
                ],
              ),
            ),
            if (errorMessage != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  errorMessage,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (_error == _ProfileError.load)
              TextButton(
                onPressed: () {
                  setState(() {
                    _loading = true;
                    _error = null;
                  });
                  _load();
                },
                child: Text(l10n.careProfilesRetry),
              ),
            if (widget.controller case final controller?
                when !controller.isWebPreview && _selected != null)
              FilledButton.tonal(
                onPressed: _loading || _saving
                    ? null
                    : () => editBatteryCareNotifications(
                        context,
                        controller,
                        _selected!,
                      ),
                child: Text(l10n.careAlertsPreview),
              ),
            if (widget.onOpenNotificationSettings != null &&
                _store.persistsAcrossRestarts)
              OutlinedButton(
                onPressed: _openingSettings ? null : _openSettings,
                child: Text(l10n.careProfilesNotificationSettings),
              ),
          ],
        ),
      ),
    );
  }
}
