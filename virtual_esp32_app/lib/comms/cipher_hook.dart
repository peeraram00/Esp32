import 'dart:convert';

abstract class CipherHook {
  String get modeLabel;
  String encryptFrame(Map<String, dynamic> payload);
  Map<String, dynamic>? decryptFrame(String rawMessage);
}

class PlainJsonCipherHook implements CipherHook {
  @override
  String get modeLabel => 'PLAIN_JSON (AES-256-GCM ready)';

  @override
  String encryptFrame(Map<String, dynamic> payload) => jsonEncode(payload);

  @override
  Map<String, dynamic>? decryptFrame(String rawMessage) {
    try {
      final Object? decoded = jsonDecode(rawMessage);
      if (decoded is Map) {
        final Map<String, dynamic> out = <String, dynamic>{};
        decoded.forEach((Object? k, Object? v) {
          if (k != null) {
            out[k.toString()] = v;
          }
        });
        return out;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
