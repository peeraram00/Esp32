import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/esp32_s3_chip.dart';

/// Port 82: Virtual Wire Hardware Pin Tunnel.
/// Offline Chrome Sensor Bench connects to ws://127.0.0.1:82/ws to inject raw ADC & GPIO signals.
class PinTunnelServer {
  PinTunnelServer({required this.chip});

  static const int port = 82;
  final Esp32S3Chip chip;

  HttpServer? _server;
  final Set<WebSocket> _benchClients = <WebSocket>{};

  Future<void> start() async {
    if (_server != null) return;
    try {
      final HttpServer srv = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
      _server = srv;
      chip.onWireOutputSync = broadcastOutputs;
      chip.setWireState(running: true, clients: 0);
      chip.addLog(LogCategory.wire, 'ok', 'Virtual Wire Tunnel ready: ws://127.0.0.1:$port/ws');
      unawaited(_listen(srv));
    } catch (e) {
      chip.addLog(LogCategory.wire, 'error', 'Tunnel Port $port bind failed: $e');
      chip.setWireState(running: false, clients: 0);
    }
  }

  Future<void> _listen(HttpServer srv) async {
    await for (final HttpRequest req in srv) {
      req.response.headers.set('Access-Control-Allow-Origin', '*');
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        try {
          _attachBench(await WebSocketTransformer.upgrade(req));
        } catch (e) {
          chip.addLog(LogCategory.wire, 'error', 'Tunnel WS upgrade error: $e');
        }
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, Object>{
          'tunnel': 'ESP32_S3_N16R8_VIRTUAL_WIRE',
          'ws_url': 'ws://127.0.0.1:$port/ws',
          'module': Esp32S3Chip.moduleName,
          'serial': Esp32S3Chip.serialNumber,
          'mac': Esp32S3Chip.efuseMac,
          'outputs': chip.buildWireOutputSnapshot(),
        }));
        await req.response.close();
      }
    }
  }

  void _attachBench(WebSocket ws) {
    _benchClients.add(ws);
    chip.setWireState(clients: _benchClients.length);
    chip.addLog(LogCategory.wire, 'ok', 'External Sensor Bench wired (links=${_benchClients.length})');
    try {
      ws.add(jsonEncode(chip.buildWireOutputSnapshot()));
    } catch (_) {}

    ws.listen(
      (Object? data) {
        final String raw = data is String
            ? data
            : (data is List<int> ? utf8.decode(data, allowMalformed: true) : '');
        if (raw.isEmpty) return;
        try {
          final Object? decoded = jsonDecode(raw);
          if (decoded is Map) {
            final Map<String, dynamic> map = <String, dynamic>{};
            decoded.forEach((Object? k, Object? v) {
              if (k != null) map[k.toString()] = v;
            });
            chip.ingestVirtualWireFrame(map);
          }
        } catch (_) {}
      },
      onDone: () {
        _benchClients.remove(ws);
        chip.setWireState(clients: _benchClients.length);
        chip.addLog(LogCategory.wire, 'warn', 'Sensor Bench wire unplugged');
      },
      onError: (_) {
        _benchClients.remove(ws);
        chip.setWireState(clients: _benchClients.length);
      },
      cancelOnError: true,
    );
  }

  void broadcastOutputs(Map<String, dynamic> outputState) {
    if (_benchClients.isEmpty) return;
    final String frame = jsonEncode(outputState);
    for (final WebSocket ws in _benchClients.toList()) {
      try {
        if (ws.readyState == WebSocket.open) {
          ws.add(frame);
        } else {
          _benchClients.remove(ws);
        }
      } catch (_) {
        _benchClients.remove(ws);
      }
    }
  }

  Future<void> stop() async {
    chip.onWireOutputSync = null;
    for (final WebSocket ws in _benchClients.toList()) {
      try { await ws.close(); } catch (_) {}
    }
    _benchClients.clear();
    final HttpServer? s = _server;
    _server = null;
    if (s != null) {
      try { await s.close(force: true); } catch (_) {}
    }
    chip.setWireState(running: false, clients: 0);
  }
}
