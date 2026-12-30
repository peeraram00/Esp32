import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/esp32_s3_chip.dart';
import 'cipher_hook.dart';

/// Port 81: Offline Wi-Fi Radio Server for the main NexMotor App.
class RadioWsServer {
  RadioWsServer({required this.chip, CipherHook? cipherHook})
      : cipherHook = cipherHook ?? PlainJsonCipherHook();

  static const int port = 81;
  final Esp32S3Chip chip;
  final CipherHook cipherHook;

  HttpServer? _server;
  final Set<WebSocket> _clients = <WebSocket>{};

  Future<String> detectLocalIp() async {
    try {
      final List<NetworkInterface> list = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final NetworkInterface iface in list) {
        final String name = iface.name.toLowerCase();
        for (final InternetAddress addr in iface.addresses) {
          final String ip = addr.address;
          fallback ??= ip;
          if (name.contains('wlan') || name.contains('ap') || name.contains('swlan') || ip.startsWith('192.168.')) {
            return ip;
          }
        }
      }
      return fallback ?? '0.0.0.0';
    } catch (_) {
      return '0.0.0.0';
    }
  }

  Future<void> start() async {
    if (_server != null) return;
    try {
      final String ip = await detectLocalIp();
      final HttpServer srv = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
      _server = srv;
      chip.onRadioBroadcast = broadcast;
      chip.setRadioState(running: true, ip: ip, clients: 0);
      chip.addLog(LogCategory.radio, 'ok', 'Radio WS online: ws://$ip:$port');
      unawaited(_listen(srv));
    } catch (e) {
      chip.addLog(LogCategory.radio, 'error', 'Port $port bind failed: $e');
      chip.setRadioState(running: false, clients: 0);
    }
  }

  Future<void> _listen(HttpServer srv) async {
    await for (final HttpRequest req in srv) {
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        try {
          _attach(await WebSocketTransformer.upgrade(req));
        } catch (e) {
          chip.addLog(LogCategory.radio, 'error', 'Radio WS upgrade error: $e');
        }
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, Object>{
          'module': Esp32S3Chip.moduleName,
          'serial': Esp32S3Chip.serialNumber,
          'mac': Esp32S3Chip.efuseMac,
          'radio_port': port,
        }));
        await req.response.close();
      }
    }
  }

  void _attach(WebSocket ws) {
    _clients.add(ws);
    chip.setRadioState(clients: _clients.length);
    chip.addLog(LogCategory.radio, 'ok', 'NexMotor App linked (clients=${_clients.length})');
    try {
      ws.add(cipherHook.encryptFrame(chip.latestTelemetry));
    } catch (_) {}

    ws.listen(
      (Object? data) {
        final String raw = data is String
            ? data
            : (data is List<int> ? utf8.decode(data, allowMalformed: true) : '');
        final Map<String, dynamic>? decoded = cipherHook.decryptFrame(raw);
        if (decoded != null) chip.handleRadioCommand(decoded);
      },
      onDone: () {
        _clients.remove(ws);
        chip.setRadioState(clients: _clients.length);
        chip.addLog(LogCategory.radio, 'info', 'NexMotor App disconnected');
      },
      onError: (_) {
        _clients.remove(ws);
        chip.setRadioState(clients: _clients.length);
      },
      cancelOnError: true,
    );
  }

  void broadcast(Map<String, dynamic> payload) {
    if (_clients.isEmpty) return;
    final String frame = cipherHook.encryptFrame(payload);
    for (final WebSocket ws in _clients.toList()) {
      try {
        if (ws.readyState == WebSocket.open) {
          ws.add(frame);
        } else {
          _clients.remove(ws);
        }
      } catch (_) {
        _clients.remove(ws);
      }
    }
  }

  Future<void> refreshIp() async => chip.setRadioState(ip: await detectLocalIp());

  Future<void> stop() async {
    chip.onRadioBroadcast = null;
    for (final WebSocket ws in _clients.toList()) {
      try { await ws.close(); } catch (_) {}
    }
    _clients.clear();
    final HttpServer? s = _server;
    _server = null;
    if (s != null) {
      try { await s.close(force: true); } catch (_) {}
    }
    chip.setRadioState(running: false, clients: 0);
  }
}
