import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/virtual_esp32_core.dart';
import 'cipher_hook.dart';

class LocalWsServer {
  LocalWsServer({required this.core, CipherHook? cipherHook})
      : cipherHook = cipherHook ?? PlainJsonCipherHook();

  static const int port = 81;
  final VirtualEsp32Core core;
  final CipherHook cipherHook;

  HttpServer? _server;
  final Set<WebSocket> _clients = <WebSocket>{};

  bool get isRunning => _server != null;
  int get clientCount => _clients.length;

  Future<String> detectLocalIp() async {
    try {
      final List<NetworkInterface> interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final NetworkInterface iface in interfaces) {
        final String name = iface.name.toLowerCase();
        for (final InternetAddress addr in iface.addresses) {
          final String ip = addr.address;
          fallback ??= ip;
          if (name.contains('wlan') ||
              name.contains('ap') ||
              name.contains('swlan') ||
              ip.startsWith('192.168.')) {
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
      final HttpServer server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
      _server = server;
      core.onImmediateBroadcast = broadcast;
      core.setWsState(running: true, ip: ip, clients: _clients.length);
      core.addLog(LogCategory.radio, 'ok', 'WS server listening on ws://$ip:$port');
      unawaited(_listenLoop(server));
    } catch (e) {
      core.addLog(LogCategory.radio, 'error', 'WS server bind failed: $e');
      core.setWsState(running: false, clients: 0);
    }
  }

  Future<void> _listenLoop(HttpServer server) async {
    await for (final HttpRequest req in server) {
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        try {
          final WebSocket ws = await WebSocketTransformer.upgrade(req);
          _attachClient(ws);
        } catch (e) {
          core.addLog(LogCategory.radio, 'error', 'WS upgrade error: $e');
        }
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, Object>{
          'device': VirtualEsp32Core.hardwareId,
          'firmware': VirtualEsp32Core.firmwareVersion,
          'ws_port': port,
          'clients': _clients.length,
        }));
        await req.response.close();
      }
    }
  }

  void _attachClient(WebSocket ws) {
    _clients.add(ws);
    core.setWsState(clients: _clients.length);
    core.addLog(LogCategory.radio, 'ok', 'NexMotor client connected (total=${_clients.length})');

    try {
      ws.add(cipherHook.encryptFrame(core.latestTelemetry));
    } catch (_) {}

    ws.listen(
      (Object? data) {
        final String raw = data is String
            ? data
            : (data is List<int> ? utf8.decode(data, allowMalformed: true) : '');
        if (raw.isEmpty) return;
        final Map<String, dynamic>? decoded = cipherHook.decryptFrame(raw);
        if (decoded == null) {
          core.addLog(LogCategory.crypto, 'warn', 'Malformed packet dropped');
          return;
        }
        core.handleIncomingCommand(decoded);
      },
      onDone: () {
        _clients.remove(ws);
        core.setWsState(clients: _clients.length);
        core.addLog(LogCategory.radio, 'info', 'Client disconnected (total=${_clients.length})');
      },
      onError: (_) {
        _clients.remove(ws);
        core.setWsState(clients: _clients.length);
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
    if (core.connectedClientCount != _clients.length) {
      core.setWsState(clients: _clients.length);
    }
  }

  Future<void> refreshIp() async {
    final String ip = await detectLocalIp();
    core.setWsState(ip: ip);
  }

  Future<void> stop() async {
    core.onImmediateBroadcast = null;
    for (final WebSocket ws in _clients.toList()) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _clients.clear();
    final HttpServer? s = _server;
    _server = null;
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (_) {}
    }
    core.setWsState(running: false, clients: 0);
    core.addLog(LogCategory.radio, 'info', 'WS server stopped');
  }
}
