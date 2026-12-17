import 'package:battery_guard/models/device_battery_profile.dart';
import 'package:battery_guard/services/device_battery_profile_lookup_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final id = DeviceIdentity.fromMap({
    'manufacturer': 'Samsung',
    'brand': 'Samsung',
    'model': 'SM-S928B',
    'product': 'private_product',
    'sku': 'private_variant',
    'odmSku': 'private_odm',
  });

  Future<DeviceBatteryProfile> run(
    Map<String, Object> match, {
    Map<String, Object> specs = const {'battery_capacity': 5000},
    List<Uri>? requests,
    String? mapped,
  }) {
    return lookupDeviceBatteryProfile(
      id,
      readJson: (uri) async {
        requests?.add(uri);
        if (uri.host == 'cdn.jsdelivr.net') {
          return {
            if (mapped != null) id.model: {'name': mapped},
          };
        }
        if (uri.path.endsWith('/search')) return [match];
        return specs;
      },
    );
  }

  test('only make and model go to search; map downloaded without model', () async {
    final requests = <Uri>[];
    final result = await run({
      'id': 42, 'brand': 'Samsung', 'model_name': 'Samsung SM-S928B',
    }, requests: requests);
    expect(result.exactMatch, isTrue);
    expect(result.matchedDeviceName, 'Samsung SM-S928B');
    expect(result.preferredCapacityMah, 5000);
    expect(requests.map((u) => u.host), [
      'cdn.jsdelivr.net',
      'phone-specs-api-production.up.railway.app',
      'phone-specs-api-production.up.railway.app',
    ]);
    expect(requests.first.hasQuery, isFalse);
    expect(requests[1].queryParameters, {'q': 'Samsung SM-S928B'});
    expect(requests.last.path, '/api/v1/specs/42');
    for (final request in requests) {
      expect(request.scheme, 'https');
      expect(request.toString(), isNot(contains('private_')));
    }
  });

  test('no request for unknown models even with manufacturer and SKU', () async {
    final requests = <Uri>[];
    for (final model in ['', 'unknown']) {
      final result = await lookupDeviceBatteryProfile(
        DeviceIdentity.fromMap({'manufacturer':'Samsung','sku':'local','model':model}),
        readJson: (uri) async => requests.add(uri),
      );
      expect(result.status, DeviceSpecLookupStatus.notFound);
    }
    expect(requests, isEmpty);
  });

  test('wrong model, brand, opaque ID and prefix cannot lend capacity', () async {
    for (final match in [
      {'id': '1', 'brand': 'Samsung', 'model': 'SM-A111'},
      {'id': '2', 'brand': 'Samsung', 'model': 'SM-S928B2'},
      {'id': '3', 'brand': 'Other', 'model': 'SM-S928B'},
      {'id': 'SM-S928B', 'model': 'Galaxy S24 Ultra Plus'},
    ]) {
      final requests = <Uri>[];
      final result = await run(match, mapped: 'Galaxy S24 Ultra', requests: requests);
      expect(result.status, DeviceSpecLookupStatus.notFound, reason: '$match');
      expect(result.hasCapacity, isFalse);
      expect(requests.any((u) => u.path.contains('/specs/')), isFalse);
    }
  });

  test('marketing-name match alone remains approximate', () async {
    final result = await run(
      {'id': 1, 'model': 'Samsung Galaxy S24 Ultra'},
      mapped: 'Galaxy S24 Ultra',
    );
    expect(result.status, DeviceSpecLookupStatus.found);
    expect(result.exactMatch, isFalse);
    expect(result.sourceConfidence, 'low');
  });

  test('cycle life and voltage are not battery capacity', () async {
    final result = await run({'id': 1, 'model': id.model}, specs: {
      'battery': {'life': '1000 cycles', 'voltage_mv': 4500, 'capacity': '5000 mAh'},
    });
    expect(result.preferredCapacityMah, 5000);
  });

  test('no inferred capacity from unrelated numbers or partial digits', () async {
    for (final value in ['1200 cycles','3.500 V','-5000 mAh','150000 mAh','1000 mA']) {
      final result = await run({'id': 1, 'model': id.model}, specs: {'battery': value});
      expect(result.hasCapacity, isFalse, reason: value);
      expect(result.errorCode, 'BATTERY_CAPACITY_NOT_FOUND');
    }
  });

  test('unavailable provider is not a successful no-match search', () async {
    final failure = await lookupDeviceBatteryProfile(
      id, readJson: (uri) async => throw const FormatException(),
    );
    expect(failure.status, DeviceSpecLookupStatus.error);
    final empty = await lookupDeviceBatteryProfile(id, readJson: (uri) async => []);
    expect(empty.status, DeviceSpecLookupStatus.notFound);
  });
}
