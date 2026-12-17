import 'dart:convert';
import 'dart:io';

import '../models/device_battery_profile.dart';

const _host = 'phone-specs-api-production.up.railway.app';
const _deviceMapHost = 'cdn.jsdelivr.net';
const _deviceMapPath = '/gh/bsthen/device-models/devices.json';
const _sourceName = 'Phone Specs API (community)';
const _sourceUrl = 'https://github.com/rinehartwang1979/phone-specs-api';

Future<DeviceBatteryProfile> lookupDeviceBatteryProfile(
  DeviceIdentity identity, {
  Future<dynamic> Function(Uri)? readJson,
}) async {
  if (identity.lookupQuery.isEmpty || _normalize(identity.model) == 'unknown') {
    return DeviceBatteryProfile(
      identity: identity,
      status: DeviceSpecLookupStatus.notFound,
      errorCode: 'DEVICE_IDENTITY_EMPTY',
    );
  }

  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 8);
  final fetch = readJson ?? (Uri uri) => _getJson(client, uri);
  try {
    final marketingName = await _resolveMarketingName(fetch, identity);
    final queries = <String>{
      if (marketingName != null && marketingName.isNotEmpty)
        '${identity.manufacturer} $marketingName'.trim(),
      if (marketingName != null && marketingName.isNotEmpty)
        '${identity.brand} $marketingName'.trim(),
      identity.lookupQuery,
      identity.model,
    }.where((value) => value.trim().isNotEmpty).toList(growable: false);

    Map<String, dynamic>? best;
    var bestScore = 0;
    var receivedSearchResponse = false;
    for (final query in queries) {
      final searchUri = Uri.https(
        _host,
        '/api/v1/search',
        <String, String>{'q': query},
      );
      dynamic searchJson;
      try {
        searchJson = await fetch(searchUri);
        if (searchJson is! Map && searchJson is! List) continue;
        receivedSearchResponse = true;
      } catch (_) {
        continue;
      }
      final candidates = _collectMaps(searchJson)
          .where(_looksLikePhoneRecord)
          .toList(growable: false);
      for (final candidate in candidates) {
        final score = _scoreCandidate(
          candidate,
          identity,
          marketingName: marketingName,
        );
        if (score > bestScore) {
          best = candidate;
          bestScore = score;
        }
      }
      if (bestScore >= 100) break;
    }

    if (!receivedSearchResponse) {
      throw const HttpException('No usable search response');
    }
    if (best == null) {
      return DeviceBatteryProfile(
        identity: identity,
        status: DeviceSpecLookupStatus.notFound,
        sourceName: _sourceName,
        sourceUrl: _sourceUrl,
        fetchedAt: DateTime.now(),
        errorCode: 'NO_RELIABLE_MATCH',
      );
    }

    final exactMatch = bestScore == 100;
    dynamic details = best;

    final id = _readId(best);
    if (id != null && id.isNotEmpty) {
      try {
        final detailUri = Uri.https(_host, '/api/v1/specs/$id');
        details = await fetch(detailUri);
      } catch (_) {
        details = best;
      }
    }

    final capacity = _extractCapacity(details);
    final power = _extractChargePower(details);
    if (capacity == null) {
      return DeviceBatteryProfile(
        identity: identity,
        status: DeviceSpecLookupStatus.notFound,
        sourceName: _sourceName,
        sourceUrl: _sourceUrl,
        sourceConfidence: exactMatch ? 'medium' : 'low',
        exactMatch: exactMatch,
        matchedDeviceName: _displayName(best),
        fetchedAt: DateTime.now(),
        errorCode: 'BATTERY_CAPACITY_NOT_FOUND',
      );
    }

    return DeviceBatteryProfile(
      identity: identity,
      status: DeviceSpecLookupStatus.found,
      nominalCapacityMah: capacity.nominal,
      typicalCapacityMah: capacity.typical ?? capacity.fallback,
      maxChargePowerW: power,
      sourceName: _sourceName,
      sourceUrl: _sourceUrl,
      sourceConfidence: exactMatch ? 'medium' : 'low',
      exactMatch: exactMatch,
      matchedDeviceName: _displayName(best),
      fetchedAt: DateTime.now(),
    );
  } on SocketException {
    return DeviceBatteryProfile(
      identity: identity,
      status: DeviceSpecLookupStatus.error,
      sourceName: _sourceName,
      sourceUrl: _sourceUrl,
      fetchedAt: DateTime.now(),
      errorCode: 'NETWORK_UNAVAILABLE',
    );
  } on HttpException {
    return DeviceBatteryProfile(
      identity: identity,
      status: DeviceSpecLookupStatus.error,
      sourceName: _sourceName,
      sourceUrl: _sourceUrl,
      fetchedAt: DateTime.now(),
      errorCode: 'HTTP_ERROR',
    );
  } on FormatException {
    return DeviceBatteryProfile(
      identity: identity,
      status: DeviceSpecLookupStatus.error,
      sourceName: _sourceName,
      sourceUrl: _sourceUrl,
      fetchedAt: DateTime.now(),
      errorCode: 'INVALID_RESPONSE',
    );
  } catch (_) {
    return DeviceBatteryProfile(
      identity: identity,
      status: DeviceSpecLookupStatus.error,
      sourceName: _sourceName,
      sourceUrl: _sourceUrl,
      fetchedAt: DateTime.now(),
      errorCode: 'LOOKUP_FAILED',
    );
  } finally {
    client.close(force: true);
  }
}

Future<dynamic> _getJson(HttpClient client, Uri uri) async {
  final request = await client.getUrl(uri);
  request.followRedirects = false;
  request.headers
    ..set(HttpHeaders.acceptHeader, 'application/json')
    ..set(HttpHeaders.userAgentHeader, 'BatteryGuard/1.8');
  final response = await request.close().timeout(const Duration(seconds: 10));
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw HttpException('HTTP ${response.statusCode}', uri: uri);
  }
  final body = await utf8.decoder
      .bind(response)
      .join()
      .timeout(const Duration(seconds: 10));
  return jsonDecode(body);
}

Iterable<Map<String, dynamic>> _collectMaps(dynamic node) sync* {
  if (node is Map) {
    final map = node.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    yield map;
    for (final value in map.values) {
      yield* _collectMaps(value);
    }
  } else if (node is List) {
    for (final value in node) {
      yield* _collectMaps(value);
    }
  }
}

int _scoreCandidate(
  Map<String, dynamic> map,
  DeviceIdentity identity, {
  String? marketingName,
}) {
  // Never score manufacturer + brand twice, accept an opaque record ID,
  // or label a different variant (e.g. Pixel 8 Pro) as an exact match.
  final makes = {_normalize(identity.manufacturer), _normalize(identity.brand)}
    ..remove('');
  Set<String> variants(String raw) {
    final name = _normalize(raw);
    return {
      name,
      for (final make in makes)
        if (name.startsWith('$make ')) name.substring(make.length + 1),
    }..remove('');
  }

  final providerBrand = map['brand'] ?? map['manufacturer'];
  if (providerBrand is String &&
      providerBrand.trim().isNotEmpty &&
      makes.isNotEmpty &&
      !makes.contains(_normalize(providerBrand))) {
    return 0;
  }
  final names = <String>{
    for (final key in ['model', 'model_name', 'name', 'title', 'device'])
      if (map[key] is String) ...variants(map[key] as String),
  }..removeAll(makes);
  if (names.intersection(variants(identity.model)).isNotEmpty) return 100;
  if (marketingName != null &&
      names.intersection(variants(marketingName)).isNotEmpty) {
    return 80; // A mapped name alone is not an exact Android model code.
  }
  return 0;
}

bool _looksLikePhoneRecord(Map<String, dynamic> map) {
  return map.containsKey('id') &&
      (map.containsKey('model') ||
          map.containsKey('model_name') ||
          map.containsKey('battery_capacity'));
}

Future<String?> _resolveMarketingName(
  Future<dynamic> Function(Uri) fetch,
  DeviceIdentity identity,
) async {
  final model = identity.model.trim();
  if (model.isEmpty) return null;

  try {
    final uri = Uri.https(_deviceMapHost, _deviceMapPath);
    final json = await fetch(uri);
    if (json is! Map) return null;

    dynamic raw = json[model] ?? json[model.toUpperCase()];
    if (raw == null) {
      for (final entry in json.entries) {
        if (entry.key.toString().toLowerCase() == model.toLowerCase()) {
          raw = entry.value;
          break;
        }
      }
    }
    if (raw is Map) {
      final name = raw['name']?.toString().trim();
      if (name != null && name.isNotEmpty) return name;
    }
  } catch (_) {
    // Device-name resolution is an optional enrichment. The live specs lookup
    // still falls back to Android's own model/product identity.
  }
  return null;
}

String _displayName(Map<String, dynamic> map) {
  for (final key in const ['name', 'title', 'model_name', 'model']) {
    final value = map[key]?.toString().trim();
    if (value != null && value.isNotEmpty) return value;
  }
  return '';
}

String? _readId(Map<String, dynamic> map) {
  for (final key in const ['id', '_id', 'slug', 'phone_id', 'device_id']) {
    final value = map[key]?.toString().trim();
    if (value != null && value.isNotEmpty) return value;
  }
  return null;
}

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim();

class _CapacityResult {
  const _CapacityResult({
    this.nominal,
    this.typical,
    this.fallback,
  });

  final int? nominal;
  final int? typical;
  final int? fallback;
}

_CapacityResult? _extractCapacity(dynamic node) {
  int? nominal;
  int? typical;
  int? fallback;

  void visit(dynamic value, String path) {
    if (value is Map) {
      value.forEach((key, child) {
        visit(child, '$path/${key.toString().toLowerCase()}');
      });
      return;
    }
    if (value is List) {
      for (final child in value) {
        visit(child, path);
      }
      return;
    }

    final pathLower = path.toLowerCase();
    final relevant = pathLower.contains('battery') ||
        pathLower.contains('capacity');
    if (!relevant) return;

    // Cycle life, voltage and charging current are not battery capacity.
    // Unlabelled numbers are valid only in specific capacity fields.
    final key = pathLower.split('/').last.replaceAll(RegExp('[^a-z]'), '');
    final capacityField = const {
      'battery', 'batterycapacity', 'capacity', 'capacitymah', 'mah',
      'batterycapacitymah', 'nominal', 'typical', 'rated',
      'nominalcapacity', 'typicalcapacity', 'ratedcapacity',
      'nominalcapacitymah', 'typicalcapacitymah', 'ratedcapacitymah',
    }.contains(key) && (pathLower.contains('battery') || key.endsWith('mah'));
    final values = <int>[];
    if (capacityField && value is num && value.isFinite) {
      values.add(value.round());
    } else if (value is String) {
      if (capacityField && RegExp(r'^\d{3,5}$').hasMatch(value.trim())) {
        values.add(int.parse(value.trim()));
      }
      for (final match in RegExp(
        r'(?:^|[^\d.,-])(\d{3,5})\s*mah\b',
        caseSensitive: false,
      ).allMatches(value)) {
        values.add(int.parse(match.group(1)!));
      }
    }

    for (final candidate in values) {
      if (candidate < 500 || candidate > 30000) continue;
      if (pathLower.contains('typical')) {
        typical ??= candidate;
      } else if (pathLower.contains('nominal') ||
          pathLower.contains('rated')) {
        nominal ??= candidate;
      } else {
        fallback ??= candidate;
      }
    }
  }

  visit(node, '');
  if (nominal == null && typical == null && fallback == null) return null;
  return _CapacityResult(
    nominal: nominal,
    typical: typical,
    fallback: fallback,
  );
}

double? _extractChargePower(dynamic node) {
  double? best;

  void visit(dynamic value, String path) {
    if (value is Map) {
      value.forEach((key, child) {
        visit(child, '$path/${key.toString().toLowerCase()}');
      });
      return;
    }
    if (value is List) {
      for (final child in value) {
        visit(child, path);
      }
      return;
    }
    final p = path.toLowerCase();
    if (!(p.contains('charg') &&
        (p.contains('power') ||
            p.contains('watt') ||
            p.contains('wired') ||
            p.contains('wireless')))) {
      return;
    }
    final values = <double>[];
    if (value is num) {
      values.add(value.toDouble());
    } else if (value is String) {
      for (final match in RegExp(
        r'(\d{1,3}(?:\.\d+)?)\s*w',
        caseSensitive: false,
      ).allMatches(value)) {
        final parsed = double.tryParse(match.group(1)!);
        if (parsed != null) values.add(parsed);
      }
    }
    for (final candidate in values) {
      if (candidate > 0 && candidate <= 300) {
        if (best == null || candidate > best!) best = candidate;
      }
    }
  }

  visit(node, '');
  return best;
}
