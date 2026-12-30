import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/esp32_s3_chip.dart';

/// Port 8082: Virtual Wire Tunnel for hil_bench.html Raw Sensors (Android non-root safe).
class PinTunnelServer {
  PinTunnelServer({required this.chip});

  static const int port = 8082;
  final Esp32S3Chip chip;
  HttpServer? _server;
  final Set<WebSocket> _clients = <WebSocket>{};

  Future<void> start() async {
    if (_server != null) return;
    try {
      final HttpServer srv = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
      _server = srv;
      chip.onWireOutputSync = broadcastOutputs;
      chip.setWireState(running: true, clients: 0);
      chip.addLog(LogCategory.wire, 'ok', 'Sensor Wire Tunnel ready: ws://127.0.0.1:$port/ws');
      unawaited(_listen(srv));
    } catch (e) {
      chip.addLog(LogCategory.wire, 'error', 'Port $port bind failed: $e');
      chip.setWireState(running: false, clients: 0);
    }
  }

  Future<void> _listen(HttpServer srv) async {
    await for (final HttpRequest req in srv) {
      req.response.headers.set('Access-Control-Allow-Origin', '*');
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        try { _attach(await WebSocketTransformer.upgrade(req)); }
        catch (e) { chip.addLog(LogCategory.wire, 'error', 'Wire WS upgrade error: $e'); }
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, Object>{
          'tunnel': 'ESP32_S3_VIRTUAL_WIRE', 'ws_url': 'ws://127.0.0.1:$port/ws',
          'outputs': chip.buildWireOutputSnapshot(),
        }));
        await req.response.close();
      }
    }
  }

  void _attach(WebSocket ws) {
    _clients.add(ws);
    chip.setWireState(clients: _clients.length);
    chip.addLog(LogCategory.wire, 'ok', 'Sensor Bench wired (links=${_clients.length})');
    try { ws.add(jsonEncode(chip.buildWireOutputSnapshot())); } catch (_) {}

    ws.listen(
      (Object? data) {
        final String raw = data is String ? data : (data is List<int> ? utf8.decode(data, allowMalformed: true) : '');
        if (raw.isEmpty) return;
        try {
          final Object? d = jsonDecode(raw);
          if (d is Map) {
            final Map<String, dynamic> map = <String, dynamic>{};
            d.forEach((Object? k, Object? v) { if (k != null) map[k.toString()] = v; });
            chip.ingestVirtualWireFrame(map);
          }
        } catch (_) {}
      },
      onDone: () { _clients.remove(ws); chip.setWireState(clients: _clients.length); },
      onError: (_) { _clients.remove(ws); chip.setWireState(clients: _clients.length); },
      cancelOnError: true,
    );
  }

  void broadcastOutputs(Map<String, dynamic> outputState) {
    if (_clients.isEmpty) return;
    final String frame = jsonEncode(outputState);
    for (final WebSocket ws in _clients.toList()) {
      try {
        if (ws.readyState == WebSocket.open) { ws.add(frame); } else { _clients.remove(ws); }
      } catch (_) { _clients.remove(ws); }
    }
  }

  Future<void> stop() async {
    chip.onWireOutputSync = null;
    for (final WebSocket ws in _clients.toList()) { try { await ws.close(); } catch (_) {} }
    _clients.clear();
    final HttpServer? s = _server; _server = null;
    if (s != null) { try { await s.close(force: true); } catch (_) {} }
    chip.setWireState(running: false, clients: 0);
  }
}
