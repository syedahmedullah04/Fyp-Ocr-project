// A server on the internet (https:// tunnel): its address is remembered, a
// server on the Wi-Fi is used when the tunnel does not answer, and a
// sleeping server is reported as waking up.

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend_app/api_service.dart';
import 'package:frontend_app/app_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('An https address is accepted and kept while no Wi-Fi server is found', () async {
    SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1:9'});
    final settings = await AppSettings.load();
    settings.wifiScanForTest = () async => null; // nothing on the Wi-Fi
    expect(settings.internetServer, isFalse);

    await settings.setServerUrl('https://someone-harfscan.trycloudflare.com/');
    expect(settings.serverUrl, 'https://someone-harfscan.trycloudflare.com');
    expect(settings.internetServer, isTrue);

    await settings.discoverServer(); // "Find server automatically"
    await settings.discoverServer(quiet: true); // the background check
    expect(settings.serverUrl, 'https://someone-harfscan.trycloudflare.com');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('server_url'), 'https://someone-harfscan.trycloudflare.com');
    expect(settings.savedInternetUrl, 'https://someone-harfscan.trycloudflare.com');
    settings.dispose();
  });

  test('A dead tunnel address no longer hides the server on the Wi-Fi', () async {
    // Yesterday's tunnel address is saved; today the tunnel is not running.
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://old-tunnel.trycloudflare.com',
      'internet_server_url': 'https://old-tunnel.trycloudflare.com',
    });
    final settings = await AppSettings.load();
    var scanned = false;
    settings.wifiScanForTest = () async {
      scanned = true;
      return 'http://127.0.0.1:9'; // the laptop found on the Wi-Fi
    };

    await settings.discoverServer();
    expect(scanned, isTrue, reason: 'the Wi-Fi must be searched when the https server does not answer');
    expect(settings.serverUrl, 'http://127.0.0.1:9');
    expect(settings.internetServer, isFalse);
    // The tunnel address is remembered for later (mobile data).
    expect(settings.savedInternetUrl, 'https://old-tunnel.trycloudflare.com');
    settings.dispose();
  });

  ApiService api(int status, String body) => ApiService(
      baseUrl: 'https://someone-harfscan.trycloudflare.com',
      client: MockClient((_) async => http.Response(body, status)));

  test('A host page while the server starts means "waking up"', () async {
    expect(
        () => api(503, '<html><body>Starting...</body></html>').summarize('متن'),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', ApiService.wakingUp)));
  });

  test('The server\'s own error message is still shown', () async {
    expect(
        () => api(503, '{"detail": "Summary is not available"}').summarize('متن'),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', 'Summary is not available')));
  });
}
