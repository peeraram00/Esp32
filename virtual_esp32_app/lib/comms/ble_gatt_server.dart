import 'dart:convert';
import 'dart:typed_data';

import 'package:ble_peripheral/ble_peripheral.dart';
import 'package:permission_handler/permission_handler.dart';
import '../core/esp32_s3_chip.dart';

class BleGattServer {
  BleGattServer({required this.chip});

  static const String serviceUuid = '0000a001-0000-1000-8000-00805f9b34fb';
  static const String txNotifyUuid = '0000a002-0000-1000-8000-00805f9b34fb';
  static const String rxWriteUuid  = '0000a003-0000-1000-8000-00805f9b34fb';

  final Esp32S3Chip chip;
  final Set<String> _connectedDevices = <String>{};
  bool _running = false;

  Future<void> start() async {
    if (_running) return;
    try {
      final statuses = await <Permission>[
        Permission.bluetoothAdvertise,
        Permission.bluetoothConnect,
        Permission.bluetoothScan,
      ].request();
      if (statuses[Permission.bluetoothConnect]?.isGranted != true ||
          statuses[Permission.bluetoothAdvertise]?.isGranted != true) {
        chip.addLog(LogCategory.radio, 'warn', 'BLE permission denied — allow Nearby Devices in settings');
        return;
      }
      await BlePeripheral.initialize();
      await BlePeripheral.addService(
        BleService(
          uuid: serviceUuid,
          primary: true,
          characteristics: <BleCharacteristic>[
            BleCharacteristic(
              uuid: txNotifyUuid,
              properties: <int>[
                CharacteristicProperties.read.index,
                CharacteristicProperties.notify.index,
              ],
              permissions: <int>[AttributePermissions.readable.index],
            ),
            BleCharacteristic(
              uuid: rxWriteUuid,
              properties: <int>[
                CharacteristicProperties.write.index,
                CharacteristicProperties.writeWithoutResponse.index,
              ],
              permissions: <int>[AttributePermissions.writeable.index],
            ),
          ],
        ),
      );

      BlePeripheral.setConnectionStateChangeCallback((String deviceId, bool connected) {
        if (connected) {
          _connectedDevices.add(deviceId);
          chip.addLog(LogCategory.radio, 'ok', 'BLE App connected: $deviceId');
          broadcast(chip.latestTelemetry);
        } else {
          _connectedDevices.remove(deviceId);
          chip.addLog(LogCategory.radio, 'warn', 'BLE App disconnected: $deviceId');
        }
        chip.setBleClientCount(_connectedDevices.length);
      });

      BlePeripheral.setWriteRequestCallback((String deviceId, String charId, int offset, Uint8List? value) {
        if (value == null || value.isEmpty) return null;
        final String raw = utf8.decode(value, allowMalformed: true).trim();
        if (raw.isEmpty) return null;
        try {
          final Object? d = jsonDecode(raw);
          if (d is Map) {
            chip.handleControlCommand(Map<String, dynamic>.from(d), origin: 'NEXMOTOR_BLE');
          } else {
            chip.handleControlCommand(<String, dynamic>{'action': raw}, origin: 'NEXMOTOR_BLE');
          }
        } catch (_) {
          chip.handleControlCommand(<String, dynamic>{'action': raw}, origin: 'NEXMOTOR_BLE');
        }
        return null;
      });

      await BlePeripheral.startAdvertising(
        services: <String>[serviceUuid],
        localName: 'NexMotor-NX8842',
      );
      _running = true;
      chip.onBleBroadcast = broadcast;
      chip.addLog(LogCategory.radio, 'ok', 'BLE GATT Server advertising: NexMotor-NX8842 (A001)');
    } catch (e) {
      chip.addLog(LogCategory.radio, 'error', 'BLE start failed: $e');
    }
  }

  void broadcast(Map<String, dynamic> payload) {
    if (!_running || _connectedDevices.isEmpty) return;
    final Uint8List bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    for (final String devId in _connectedDevices.toList()) {
      try {
        BlePeripheral.updateCharacteristic(
          characteristicId: txNotifyUuid,
          value: bytes,
          deviceId: devId,
        );
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    chip.onBleBroadcast = null;
    _connectedDevices.clear();
    chip.setBleClientCount(0);
    if (_running) {
      try { await BlePeripheral.stopAdvertising(); } catch (_) {}
      _running = false;
    }
  }
}
