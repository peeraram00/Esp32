import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/esp32_s3_chip.dart';

/// Port 8083: Virtual UART1 Tunnel for hil_bench.html 4G + GPS Modem Simulator.
class ModemTunnelServer {
  ModemTunnelServer({required this.chip});

  static const int port = 8083;
  final Esp32S3Chip chip;
  HttpServer? _server;
  final Set<WebSocket> _clients = <WebSocket>{};

  Future<void> start() async {
    if (_server != null) return;
    try {
      final HttpServer srv = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
      _server = srv;
      chip.onModemMqttPublish = publishToModem;
      chip.setModemServerState(running: true, clients: 0);
      chip.addLog(LogCategory.modem4g, 'ok', '4G UART1 Tunnel ready: ws://127.0.0.1:$port/ws');
      unawaited(_listen(srv));
    } catch (e) {
      chip.addLog(LogCategory.modem4g, 'error', 'Port $port bind failed: $e');
      chip.setModemServerState(running: false, clients: 0);
    }
  }

  Future<void> _listen(HttpServer srv) async {
    await for (final HttpRequest req in srv) {
      req.response.headers.set('Access-Control-Allow-Origin', '*');
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        try { _attach(await WebSocketTransformer.upgrade(req)); }
        catch (e) { chip.addLog(LogCategory.modem4g, 'error', '4G WS upgrade error: $e'); }
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, Object>{
          'tunnel': 'ESP32_S3_UART1_4G_MODEM', 'ws_url': 'ws://127.0.0.1:$port/ws',
        }));
        await req.response.close();
      }
    }
  }

  void _attach(WebSocket ws) {
    _clients.add(ws);
    chip.setModemServerState(clients: _clients.length);
    chip.addLog(LogCategory.modem4g, 'ok', '4G Modem linked on UART1 (links=${_clients.length})');

    ws.listen(
      (Object? data) {
        final String raw = data is String ? data : (data is List<int> ? utf8.decode(data, allowMalformed: true) : '');
        if (raw.isEmpty) return;
        try {
          final Object? d = jsonDecode(raw);
          if (d is Map) {
            final Map<String, dynamic> map = <String, dynamic>{};
            d.forEach((Object? k, Object? v) { if (k != null) map[k.toString()] = v; });
            chip.ingestModemFrame(map);
          }
        } catch (_) {
          chip.handleControlCommand(<String, dynamic>{'action': raw.trim()}, origin: 'CLOUD_4G');
        }
      },
      onDone: () { _clients.remove(ws); chip.setModemServerState(clients: _clients.length); },
      onError: (_) { _clients.remove(ws); chip.setModemServerState(clients: _clients.length); },
      cancelOnError: true,
    );
  }

  void publishToModem(Map<String, dynamic> mqttPacket) {
    if (_clients.isEmpty) return;
    final String frame = jsonEncode(mqttPacket);
    for (final WebSocket ws in _clients.toList()) {
      try {
        if (ws.readyState == WebSocket.open) { ws.add(frame); } else { _clients.remove(ws); }
      } catch (_) { _clients.remove(ws); }
    }
  }

  Future<void> stop() async {
    chip.onModemMqttPublish = null;
    for (final WebSocket ws in _clients.toList()) { try { await ws.close(); } catch (_) {} }
    _clients.clear();
    final HttpServer? s = _server; _server = null;
    if (s != null) { try { await s.close(force: true); } catch (_) {} }
    chip.setModemServerState(running: false, clients: 0);
  }
}
