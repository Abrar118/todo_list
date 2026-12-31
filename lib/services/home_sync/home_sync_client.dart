import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Where the receiver on the computer listens unless the address says
/// otherwise.
const homeSyncPort = 8765;

class HomeSyncError implements Exception {
  const HomeSyncError(this.message);

  final String message;
}

/// The address to post [app]'s data to, or null when [input] is not one the
/// app will send to. Plain http is allowed only inside a home or Tailscale
/// network, so the data never crosses the internet unencrypted.
Uri? homeSyncUrl(String input, String app) {
  var text = input.trim();
  if (!text.contains('://')) text = 'http://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || !RegExp(r'^[A-Za-z0-9.-]+$').hasMatch(uri.host)) {
    return null;
  }
  if (uri.scheme == 'https') {
    return Uri(scheme: 'https', host: uri.host, port: uri.port, path: '/$app');
  }
  if (uri.scheme != 'http' || !_isHomeHost(uri.host)) return null;
  return Uri(
    scheme: 'http',
    host: uri.host,
    port: uri.hasPort ? uri.port : homeSyncPort,
    path: '/$app',
  );
}

bool _isHomeHost(String host) {
  final address = InternetAddress.tryParse(host);
  if (address == null) {
    return !host.contains('.') ||
        host.endsWith('.local') ||
        host.endsWith('.ts.net');
  }
  final [a, b, ...] = address.rawAddress;
  return a == 10 ||
      a == 127 ||
      (a == 172 && b >= 16 && b < 32) ||
      (a == 192 && b == 168) ||
      // Tailscale's range.
      (a == 100 && b >= 64 && b < 128);
}

/// Posts [body] to the receiver. Throws [HomeSyncError] unless it was saved.
Future<void> postToHome(Uri url, String code, String body) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = (_) => 'DIRECT';

  Future<void> send() async {
    final request = await client.postUrl(url);
    final bytes = utf8.encode(body);
    request.headers.contentType = ContentType.json;
    request.headers.set('x-sync-code', code);
    request.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close();
    await response.drain<void>();
    if (response.statusCode == 403) {
      throw const HomeSyncError('the code is wrong.');
    }
    if (response.statusCode != 200) {
      throw HomeSyncError('the computer answered ${response.statusCode}.');
    }
  }

  try {
    await send().timeout(const Duration(seconds: 15));
  } on HomeSyncError {
    rethrow;
  } on Exception {
    throw const HomeSyncError('your computer could not be reached.');
  } finally {
    client.close(force: true);
  }
}
