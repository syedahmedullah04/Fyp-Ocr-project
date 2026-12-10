// Live server status: the dot turns green on its own once the server is up
// (and red when it stops), without restarting the app.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Server status turns green on its own when the server starts', () async {
    // A free port with nothing listening yet = the server is off.
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1:$port'});
    final settings = await AppSettings.load();
    addTearDown(settings.dispose);
    expect(await settings.checkServer(), isFalse);
    expect(settings.serverOnline, isFalse);

    settings.startWatching();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      req.response
        ..headers.contentType = ContentType.json
        ..write('{"status": "ok"}')
        ..close();
    });
    for (var i = 0; i < 40 && settings.serverOnline != true; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    expect(settings.serverOnline, isTrue); // no app restart needed

    await server.close(force: true);
    for (var i = 0; i < 100 && settings.serverOnline != false; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    expect(settings.serverOnline, isFalse); // and red again when it stops
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('server search: saved address, own /24, then the /20 block (university Wi-Fi)', () {
    // Phone 192.168.53.20, PC 192.168.53.245 or anywhere in 192.168.48-63.x
    final (near, wide) = AppSettings.discoveryHosts(['192.168.53.20'], '192.168.100.211');
    expect(near.first, '192.168.100.211');
    expect(near, contains('192.168.53.245'));
    expect(near, isNot(contains('192.168.53.20'))); // not the phone itself
    expect(near.length, 1 + 253);
    expect(wide, containsAll(['192.168.48.1', '192.168.50.27', '192.168.63.254']));
    expect(wide.any((h) => h.startsWith('192.168.53.')), isFalse);
    expect(wide.any((h) => h.startsWith('192.168.47.') || h.startsWith('192.168.64.')), isFalse);
    expect(wide.length, 15 * 254);
  });
}
