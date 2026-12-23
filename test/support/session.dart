import 'dart:convert';

/// A signed-in session for 'me' that lasts an hour.
String testSession() {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  final jwt = '${part({'alg': 'HS256'})}.${part({'sub': 'me', 'exp': exp})}.x';
  return jsonEncode({
    'access_token': jwt,
    'refresh_token': 'r',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': {
      'id': 'me',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'aud': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
    },
  });
}
