import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    final probe = data?['probe'] == true;
    if (data == null ||
        data.length != (probe ? 5 : 4) ||
        (!probe && data.containsKey('probe')) ||
        data['nonce'] is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(data['nonce'] as String) ||
        data['pid'] is! int ||
        (data['pid'] as int) <= 0 ||
        !((data['platform'] == 'android' &&
                (data['phase'] == 'create' || data['phase'] == 'verify')) ||
            (data['platform'] == 'ios' && data['phase'] == 'cancel'))) {
      throw StateError('invalid_shared_d1_driver_evidence');
    }
    final marker = probe
        ? 'BT_SHARED_D1_PROBE_RESULT'
        : 'BT_SHARED_D1_DRIVER_RESULT';
    stdout.writeln(
      '$marker: ${data['nonce']} '
      '${data['platform']} ${data['phase']} pid=${data['pid']}',
    );
  },
);
