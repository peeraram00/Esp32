import 'dart:async';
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
  final Set<String> _subscribedDevices = <String>{};
  final Map<String, int> _deviceMtu = <String, int>{};
  final Map<String, String> _rxBuffers = <String, String>{};
  bool _running = false;
  bool _txBusy = false;
  Map<String, dynamic>? _pendingUrgentPayload;

  int get activeClientCount =>
      _connectedDevices.length >= _subscribedDevices.length
          ? _connectedDevices.length
          : _subscribedDevices.length;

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
      try {
        await BlePeripheral.clearServices();
      } catch (_) {}

      BlePeripheral.setConnectionStateChangeCallback((String deviceId, bool connected) {
        if (connected) {
          _connectedDevices.add(deviceId);
          _deviceMtu.putIfAbsent(deviceId, () => 23);
          chip.addLog(LogCategory.radio, 'ok', 'BLE App connected: $deviceId');
        } else {
          _connectedDevices.remove(deviceId);
          _subscribedDevices.remove(deviceId);
          _deviceMtu.remove(deviceId);
          _rxBuffers.remove(deviceId);
          chip.addLog(LogCategory.radio, 'warn', 'BLE App disconnected: $deviceId');
        }
        chip.setBleClientCount(activeClientCount);
      });

      BlePeripheral.setCharacteristicSubscriptionChangeCallback(
        (String deviceId, String characteristicId, bool isSubscribed, String? name) {
          final String cLower = characteristicId.toLowerCase();
          if (cLower.contains('a002')) {
            if (isSubscribed) {
              _connectedDevices.add(deviceId);
              _subscribedDevices.add(deviceId);
              chip.addLog(LogCategory.radio, 'ok', 'BLE TX notify subscribed: $deviceId');
              Future<void>.delayed(const Duration(milliseconds: 150), () {
                if (_running && _subscribedDevices.contains(deviceId)) {
                  broadcast(chip.latestTelemetry, force: true);
                }
              });
            } else {
              _subscribedDevices.remove(deviceId);
            }
            chip.setBleClientCount(activeClientCount);
          }
        },
      );

      BlePeripheral.setMtuChangeCallback((String deviceId, int mtu) {
        if (mtu >= 23) {
          _deviceMtu[deviceId] = mtu;
          chip.addLog(LogCategory.radio, 'info', 'BLE MTU updated ($deviceId): $mtu');
        }
      });

      BlePeripheral.setReadRequestCallback(
        (String deviceId, String characteristicId, int offset, Uint8List? value) {
          final Uint8List full = Uint8List.fromList(utf8.encode(jsonEncode(chip.latestTelemetry)));
          if (offset >= full.length) {
            return ReadRequestResult(value: Uint8List(0));
          }
          return ReadRequestResult(value: full.sublist(offset));
        },
      );

      BlePeripheral.setWriteRequestCallback(
        (String deviceId, String charId, int offset, Uint8List? value) {
          if (value == null || value.isEmpty) return null;
          _connectedDevices.add(deviceId);
          _ingestBleRxChunk(deviceId, value);
          return null;
        },
      );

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

  void _ingestBleRxChunk(String deviceId, Uint8List value) {
    String buf = (_rxBuffers[deviceId] ?? '') + utf8.decode(value, allowMalformed: true);
    if (buf.length > 4096) {
      buf = buf.substring(buf.length - 1024);
    }

    while (true) {
      final int startIdx = buf.indexOf('{');
      if (startIdx == -1) {
        buf = '';
        break;
      }
      if (startIdx > 0) {
        buf = buf.substring(startIdx);
      }

      int depth = 0;
      bool inString = false;
      bool escaped = false;
      int endIdx = -1;

      for (int i = 0; i < buf.length; i++) {
        final int ch = buf.codeUnitAt(i);
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (ch == 0x5C) {
            escaped = true;
          } else if (ch == 0x22) {
            inString = false;
          }
          continue;
        }
        if (ch == 0x22) {
          inString = true;
        } else if (ch == 0x7B) {
          depth++;
        } else if (ch == 0x7D) {
          depth--;
          if (depth == 0) {
            endIdx = i;
            break;
          }
        }
      }

      if (endIdx == -1) {
        break; // Wait for next BLE fragment
      }

      final String packet = buf.substring(0, endIdx + 1);
      buf = buf.substring(endIdx + 1);
      try {
        final Object? d = jsonDecode(packet);
        if (d is Map) {
          chip.handleControlCommand(
            Map<String, dynamic>.from(d),
            origin: 'NEXMOTOR_BLE',
          );
        }
      } catch (e) {
        chip.addLog(LogCategory.radio, 'warn', 'BLE RX JSON drop: $e');
      }
    }

    _rxBuffers[deviceId] = buf;
  }

  void broadcast(Map<String, dynamic> payload, {bool force = false}) {
    if (!_running) return;
    final Set<String> targets =
        _subscribedDevices.isNotEmpty ? _subscribedDevices : _connectedDevices;
    if (targets.isEmpty) return;

    final bool isUrgent = force || payload.containsKey('cmd') || payload.containsKey('g');
    if (_txBusy) {
      if (isUrgent) {
        _pendingUrgentPayload = Map<String, dynamic>.from(payload);
      }
      return;
    }

    unawaited(_sendChunkedToTargets(Map<String, dynamic>.from(payload)));
  }

  Future<void> _sendChunkedToTargets(Map<String, dynamic> payload) async {
    _txBusy = true;
    try {
      final Uint8List bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
      final List<String> targets = (_subscribedDevices.isNotEmpty
              ? _subscribedDevices
              : _connectedDevices)
          .toList();

      for (final String devId in targets) {
        if (!_running) break;
        final int mtu = _deviceMtu[devId] ?? 23;
        final int maxChunk = (mtu - 3).clamp(20, 480);

        if (bytes.length <= maxChunk) {
          try {
            await BlePeripheral.updateCharacteristic(
              characteristicId: txNotifyUuid,
              value: bytes,
              deviceId: devId,
            );
          } catch (_) {}
        } else {
          for (int offset = 0; offset < bytes.length; offset += maxChunk) {
            if (!_running) break;
            final int end = (offset + maxChunk < bytes.length)
                ? offset + maxChunk
                : bytes.length;
            try {
              await BlePeripheral.updateCharacteristic(
                characteristicId: txNotifyUuid,
                value: Uint8List.sublistView(bytes, offset, end),
                deviceId: devId,
              );
            } catch (_) {
              break;
            }
            if (end < bytes.length) {
              await Future<void>.delayed(const Duration(milliseconds: 22));
            }
          }
        }
      }
    } finally {
      _txBusy = false;
      final Map<String, dynamic>? urgent = _pendingUrgentPayload;
      _pendingUrgentPayload = null;
      if (urgent != null && _running) {
        broadcast(urgent, force: true);
      }
    }
  }

  Future<void> stop() async {
    chip.onBleBroadcast = null;
    _connectedDevices.clear();
    _subscribedDevices.clear();
    _deviceMtu.clear();
    _rxBuffers.clear();
    _pendingUrgentPayload = null;
    chip.setBleClientCount(0);
    if (_running) {
      try { await BlePeripheral.stopAdvertising(); } catch (_) {}
      _running = false;
    }
  }
}
