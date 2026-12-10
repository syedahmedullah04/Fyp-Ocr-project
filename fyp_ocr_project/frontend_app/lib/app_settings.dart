// app_settings.dart
//
// User settings, remembered between app launches (shared_preferences):
// backend server URL, low-confidence review threshold and highlighting,
// script.
// Also owns the ApiService for the current server URL.

// Timer aur Future ke liye
import 'dart:async';
// network interfaces aur Socket
import 'dart:io';

// ChangeNotifier (tabdeeli par screens update)
import 'package:flutter/foundation.dart';
// phone mein settings save karna
import 'package:shared_preferences/shared_preferences.dart';

// server se baat
import 'api_service.dart';
// OcrLanguage (Urdu/Arabic/Mixed)
import 'book_session.dart';

// AppSettings: app ki saari settings aur server ka connection
class AppSettings extends ChangeNotifier {
  // private constructor: saved values parhna
  AppSettings._(this._prefs)
      // server address
      : _serverUrl = _startUrl(_prefs),
        // highlight ki hadd (default 70%)
        _threshold = _prefs.getDouble(_kThreshold) ?? 70,
        // highlight on/off (default on)
        _highlight = _prefs.getBool(_kHighlight) ?? true,
        _aiCorrect = _prefs.getBool(_kAiCorrect) ?? true,
        // script (Urdu/Arabic/Mixed)
        _language = OcrLanguage.parse(_prefs.getString(_kLanguage)) {
    // is address ka ApiService
    _api = ApiService(baseUrl: _serverUrl);
  }

  // settings load karna (app start par)
  static Future<AppSettings> load() async =>
      // SharedPreferences khol kar AppSettings banana
      AppSettings._(await SharedPreferences.getInstance());

  // server address ki key
  static const _kServerUrl = 'server_url';
  // kis build ke liye address save hua (key)
  static const _kBuiltFor = 'server_built_for';
  // aakhri internet (https tunnel) address ki key - Wi-Fi server milne par bhi yaad rehta hai
  static const _kInternetUrl = 'internet_server_url';

  /// The saved address - except right after an update to a build made for an
  /// internet server (https:// API_BASE_URL): then that server, once, so the
  /// old Wi-Fi address does not stay in use. An address the user types later
  /// is kept.
  // app start par kaunsa server address istemal ho
  static String _startUrl(SharedPreferences prefs) {
    // build ke waqt diya gaya address
    const built = ApiService.defaultBaseUrl;
    // pehle se save kiya hua address
    final saved = prefs.getString(_kServerUrl);
    // naya build https address ke saath aaya ho (pehli dafa)
    if (built.startsWith('https://') && prefs.getString(_kBuiltFor) != built) {
      // yaad rakhna ke yeh build dekh liya
      prefs.setString(_kBuiltFor, built);
      // naya address save
      prefs.setString(_kServerUrl, built);
      // wahi istemal karo
      return built;
    }
    // warna saved address, na ho to build wala
    return saved ?? built;
  }
  // highlight ki hadd ki key
  static const _kThreshold = 'low_confidence_threshold';
  // highlight on/off ki key
  static const _kHighlight = 'highlight_low_confidence';
  static const _kAiCorrect = 'gemini_ai_correct';
  // script ki key
  static const _kLanguage = 'script_language';

  // phone ki settings store
  final SharedPreferences _prefs;
  // server se baat karne wala object
  late ApiService _api;
  // server address
  String _serverUrl;
  // highlight ki hadd
  double _threshold;
  // highlight on/off
  bool _highlight;
  bool _aiCorrect;
  // chuna hua script
  OcrLanguage _language;
  // server online hai? (null = pata nahi)
  bool? _serverOnline;
  // Wi-Fi par server dhoond rahe hain?
  bool _discovering = false;

  /// True while [discoverServer] scans the Wi-Fi network.
  // search chal rahi hai?
  bool get discovering => _discovering;

  // ApiService
  ApiService get api => _api;

  /// Sends every request through [api] (tests).
  // sirf tests ke liye
  @visibleForTesting
  // test mein nakli ApiService lagana
  set apiForTest(ApiService api) => _api = api;
  // maujooda server address
  String get serverUrl => _api.baseUrl;

  /// null = checking / unknown.
  // server online hai?
  bool? get serverOnline => _serverOnline;

  /// The server is on the internet (https://), not on the Wi-Fi.
  // internet (https) wala server hai?
  bool get internetServer => _api.isInternet;

  /// Words read with confidence (0-100) below this are highlighted for review.
  // highlight ki hadd
  double get lowConfidenceThreshold => _threshold;
  // highlight on hai?
  bool get highlightLowConfidence => _highlight;

  /// Ask the server to read pages with Gemini (falls back to local OCR).
  bool get aiCorrect => _aiCorrect;

  set aiCorrect(bool value) {
    _aiCorrect = value;
    _prefs.setBool(_kAiCorrect, value);
    notifyListeners();
  }

  /// Script of the pages being scanned (Settings > Script).
  // maujooda script
  OcrLanguage get language => _language;
  // script badalna
  set language(OcrLanguage value) {
    // nayi value
    _language = value;
    // save karna
    _prefs.setString(_kLanguage, value.apiValue);
    // screens ko batana
    notifyListeners();
  }

  /// True if [confidence] should be highlighted for review.
  // kya yeh confidence highlight hona chahiye
  bool isLowConfidence(double confidence) => _highlight && confidence < _threshold;

  // server ka /health check karna
  Future<bool> checkServer() async {
    // abhi pata nahi
    _serverOnline = null;
    // screens ko batana (grey dot)
    notifyListeners();
    // abhi wala ApiService
    final api = _api;
    // health check
    final ok = await api.healthCheck();
    // is dauraan address na badla ho to
    if (identical(api, _api)) {
      // nateeja
      _serverOnline = ok;
      // screens ko batana (hara/laal)
      notifyListeners();
    }
    // wapas
    return ok;
  }

  // Live server status: while the app is open the server is checked in the
  // background, so the status dot turns green on its own once the server
  // has started and loaded its models (/health answers only then), and red
  // when it stops - without restarting the app.
  // har 4 second baad check
  static const _watchEvery = Duration(seconds: 4);
  // timer
  Timer? _watch;
  // kitni dafa timer chala
  int _watchTicks = 0;
  // check chal raha hai?
  bool _polling = false;

  /// Starts the background check (every 4 s while the server is offline,
  /// every 16 s while it is online).
  // background check shuru karna
  void startWatching() {
    // timer na ho to banana
    _watch ??= Timer.periodic(_watchEvery, (_) => _poll());
  }

  // background check band karna
  void stopWatching() {
    // timer rokna
    _watch?.cancel();
    // khatam
    _watch = null;
  }

  // har tick par chalne wala check
  Future<void> _poll() async {
    // pehle se check ya search chal rahi ho to nahi
    if (_polling || _discovering) return;
    // ginti
    _watchTicks++;
    // online ho to sirf har 4th tick (16 s) par check
    if (_serverOnline == true && _watchTicks % 4 != 0) return;
    // check shuru
    _polling = true;
    // abhi wala ApiService
    final api = _api;
    // nateeja
    final bool ok;
    // check karna
    try {
      // health
      ok = await api.healthCheck();
    // har haal mein
    } finally {
      // check khatam
      _polling = false;
    }
    // address badal gaya ya search chal rahi ho to chhodo
    if (!identical(api, _api) || _discovering) return;
    // halat badli
    if (ok != _serverOnline) {
      // naya status
      _serverOnline = ok;
      // screens ko batana
      notifyListeners();
    }
    // Still offline after a minute: the PC may have a new IP - look for it.
    // 1 minute se offline: Wi-Fi par khamoshi se dhoondna
    if (!ok && _watchTicks % 15 == 0) discoverServer(quiet: true);
  }

  /// Checks the saved server; if it does not answer (PC switched off, server
  /// restarted, or the PC got a new IP from the router), scans the Wi-Fi
  /// network for it. Returns true if a server is reachable afterwards.
  // server check, na mile to dhoondna
  Future<bool> ensureServer() async {
    // mil gaya
    if (await checkServer()) return true;
    // warna Wi-Fi par dhoondna
    return discoverServer();
  }

  /// Finds the HarfScan server on the phone's Wi-Fi network (fast TCP
  /// connect on the server's port, then GET /health); the first server found
  /// is saved. Tried in this order:
  ///   1. the saved address,
  ///   2. the phone's own /24 (e.g. 192.168.53.1-254),
  ///   3. the rest of the /20 block around it (e.g. 192.168.48.0-63.255):
  ///      university / office Wi-Fi often hands out addresses from a /20, so
  ///      the PC may be in another /24 than the phone.
  /// [quiet]: a background search - the status stays as it is meanwhile.
  ///
  /// Two addresses are kept: the Wi-Fi one and the last internet (https://)
  /// one. Whichever answers is used: an internet server that does not answer
  /// (tunnel stopped, or a new tunnel address) no longer keeps the app away
  /// from a server on the Wi-Fi, and when no Wi-Fi server is found the saved
  /// internet address is tried. The internet address is never forgotten.
  // Wi-Fi network par HarfScan server dhoondna
  Future<bool> discoverServer({bool quiet = false}) async {
    // pehle se dhoond rahe hain
    if (_discovering) return false;
    // https server jawab de raha ho to wahi rehne do
    if (_api.isInternet && await checkServer()) return true;
    // Wi-Fi par dhoondna
    if (await _scanWifi(quiet)) return true;
    // Wi-Fi par nahi mila: save kiya hua internet address try karna
    return _tryInternet();
  }

  /// The saved internet (https://) address, if any.
  // save kiya hua internet address
  String? get savedInternetUrl => _prefs.getString(_kInternetUrl);

  // save kiya hua https address try karna (abhi wala na ho to)
  Future<bool> _tryInternet() async {
    // save kiya hua address
    final url = savedInternetUrl;
    // na ho, ya abhi wahi istemal ho raha ho
    if (url == null || url == _api.baseUrl) return _serverOnline == true;
    // pehle alag se check (abhi wala address na badle)
    final probe = ApiService(baseUrl: url);
    // jawab
    final bool ok;
    try {
      // health
      ok = await probe.healthCheck();
    } finally {
      // band
      probe.dispose();
    }
    // jawab mila to wahi address lagana
    if (ok) await setServerUrl(url);
    // nateeja
    return ok;
  }

  /// Replaces the Wi-Fi scan in tests: returns the address found, or null.
  @visibleForTesting
  Future<String?> Function()? wifiScanForTest;

  // Wi-Fi network ke addresses par server dhoondna
  Future<bool> _scanWifi(bool quiet) async {
    // tests mein nakli scan
    final fake = wifiScanForTest;
    if (fake != null) {
      final found = await fake();
      if (found != null) {
        await setServerUrl(found);
        return _serverOnline == true;
      }
      _serverOnline = false;
      notifyListeners();
      return false;
    }
    // dhoondna shuru
    _discovering = true;
    // grey dot
    if (!quiet) _serverOnline = null;
    // screens ko batana
    notifyListeners();
    // kaam
    try {
      // saved Wi-Fi address (https tunnel ka host Wi-Fi par nahi milta)
      final saved = _api.isInternet ? null : Uri.tryParse(serverUrl);
      // port (default 8000)
      final port = (saved != null && saved.hasPort) ? saved.port : 8000;
      // phone ke network interfaces
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      // phone ke apne IPv4 addresses
      final phone = <String>[
        for (final iface in interfaces)
          for (final addr in iface.addresses)
            if (!addr.isLoopback && addr.address.split('.').length == 4) addr.address,
      ];
      // kaunse addresses try karne hain (qareeb aur door)
      final (near, wide) = discoveryHosts(phone, saved?.host);
      // pehle qareeb (/24) phir door (/20) wale
      for (final (hosts, wave, timeout) in [
        // qareeb: 64 ek saath, 700 ms
        (near, 64, const Duration(milliseconds: 700)),
        // The wide search (~4000 addresses, ~15 s) only when asked for or on
        // start-up, not in the background check every minute.
        // door wale sirf jab khud kaha ho
        if (!quiet) (wide, 128, const Duration(milliseconds: 450)),
      ]) {
        // addresses ki waves
        for (var start = 0; start < hosts.length; start += wave) {
          // is wave ke addresses
          final batch = hosts.sublist(start, start + wave > hosts.length ? hosts.length : start + wave);
          // jo pehla server jawab de
          final found = await _firstServer(batch, port, timeout);
          // mil gaya
          if (found != null) {
            // address save
            await setServerUrl('http://$found:$port');
            // online hai to true
            return _serverOnline == true;
          }
        }
      }
      // kuch nahi mila
      _serverOnline = false;
      // false
      return false;
    // har haal mein
    } finally {
      // search khatam
      _discovering = false;
      // screens ko batana
      notifyListeners();
    }
  }

  /// The addresses [discoverServer] tries, in order: [near] = the saved host
  /// and the phone's own /24, [wide] = the other /24s of the /20 block around
  /// the phone (16 x 254 addresses). The phone's own addresses are left out.
  @visibleForTesting
  // try karne wale addresses ki list banana
  static (List<String>, List<String>) discoveryHosts(List<String> phone, String? savedHost) {
    // phone ke apne address chhodne hain
    final seen = <String>{...phone};
    // pehle saved address
    final near = <String>[if (savedHost != null && savedHost.isNotEmpty && seen.add(savedHost)) savedHost];
    // door wale
    final wide = <String>[];
    // phone ka har address
    for (final address in phone) {
      // 4 hisson mein todna
      final p = address.split('.').map(int.parse).toList();
      // apne /24 ke 1-254
      for (var i = 1; i < 255; i++) {
        // address
        final host = '${p[0]}.${p[1]}.${p[2]}.$i';
        // naya ho to qareeb wali list
        if (seen.add(host)) near.add(host);
      }
      // /20 block ka shuru
      final block = p[2] - p[2] % 16;
      // block ke 16 /24 networks
      for (var third = block; third < block + 16; third++) {
        // apna wala pehle ho chuka
        if (third == p[2]) continue;
        // 1-254
        for (var i = 1; i < 255; i++) {
          // address
          final host = '${p[0]}.${p[1]}.$third.$i';
          // door wali list
          if (seen.add(host)) wide.add(host);
        }
      }
    }
    // dono lists
    return (near, wide);
  }

  // addresses mein se pehla server dhoondna
  static Future<String?> _firstServer(List<String> hosts, int port, Duration timeout) async {
    // sab addresses ek saath try
    final results = await Future.wait(hosts.map((host) async {
      try {
        // port par TCP connect (jaldi pata chale)
        final socket = await Socket.connect(host, port, timeout: timeout);
        // connection band
        socket.destroy();
      // connect na hua
      } catch (_) {
        // server nahi
        return null;
      }
      // is address ka ApiService
      final api = ApiService(baseUrl: 'http://$host:$port');
      try {
        // health theek ho to address
        return await api.healthCheck() ? host : null;
      } finally {
        // band karna
        api.dispose();
      }
    }));
    // pehla jo mila
    return results.firstWhere((h) => h != null, orElse: () => null);
  }

  // naya server address set karna
  Future<void> setServerUrl(String url) async {
    // spaces hatana
    url = url.trim();
    // khaali ho to kuch nahi
    if (url.isEmpty) return;
    // http/https na ho to http jorna
    if (!url.startsWith('http://') && !url.startsWith('https://')) url = 'http://$url';
    // purana ApiService band
    _api.dispose();
    // naya ApiService
    _api = ApiService(baseUrl: url);
    // address yaad
    _serverUrl = _api.baseUrl;
    // save
    await _prefs.setString(_kServerUrl, _serverUrl);
    // https address alag se bhi yaad (Wi-Fi server milne par bhi na bhoole)
    if (_api.isInternet) await _prefs.setString(_kInternetUrl, _serverUrl);
    // check karna
    await checkServer();
  }

  // highlight ki hadd badalna
  set lowConfidenceThreshold(double value) {
    // nayi value
    _threshold = value;
    // save
    _prefs.setDouble(_kThreshold, value);
    // screens ko batana
    notifyListeners();
  }

  // highlight on/off badalna
  set highlightLowConfidence(bool value) {
    // nayi value
    _highlight = value;
    // save
    _prefs.setBool(_kHighlight, value);
    // screens ko batana
    notifyListeners();
  }

  @override
  // band karte waqt
  void dispose() {
    // timer rokna
    stopWatching();
    // ApiService band
    _api.dispose();
    // baaki safai
    super.dispose();
  }
}
