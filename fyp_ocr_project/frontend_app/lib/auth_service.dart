// auth_service.dart
//
// Sign-in for HarfScan. Accounts live on this phone (no extra server
// needed): the password is never stored - only a random salt and a
// PBKDF2-HMAC-SHA256 hash (20 000 rounds) of it. "Stay signed in" keeps
// the user logged in between app launches; each user has their own books.

// JSON aur base64
import 'dart:convert';
// secure random numbers
import 'dart:math';

// SHA-256 aur HMAC
import 'package:crypto/crypto.dart';
// ChangeNotifier
import 'package:flutter/foundation.dart';
// phone ka key-value store
import 'package:shared_preferences/shared_preferences.dart';

// UserAccount: ek user ki maloomat
class UserAccount {
  // id, naam, email
  const UserAccount({required this.id, required this.name, required this.email});

  /// Stable id, used for the folder that holds the user's books.
  // pakki id (books ka folder isi naam se)
  final String id;
  // naam
  final String name;
  // email
  final String email;
}

// AuthService: accounts aur sign in/out (sab phone par)
class AuthService extends ChangeNotifier {
  // load karte waqt
  AuthService._(this._prefs) {
    // pehle se sign in user (stay signed in)
    final session = _prefs.getString(_kSession);
    // ho to us ka account
    if (session != null) _user = _account(session);
  }

  // store khol kar AuthService banana
  static Future<AuthService> load() async => AuthService._(await SharedPreferences.getInstance());

  // accounts ki key
  static const _kAccounts = 'auth_accounts';
  // sign in session ki key
  static const _kSession = 'auth_session';
  // PBKDF2 ke 20,000 rounds
  static const _iterations = 20000;
  // email check karne ka pattern
  static final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  // store
  final SharedPreferences _prefs;
  // sign in user
  UserAccount? _user;

  /// The signed-in user, or null.
  // maujooda user
  UserAccount? get user => _user;
  // koi sign in hai?
  bool get signedIn => _user != null;

  // saare accounts (email -> data) JSON se
  Map<String, dynamic> get _accounts =>
      jsonDecode(_prefs.getString(_kAccounts) ?? '{}') as Map<String, dynamic>;

  // email se account banana
  UserAccount? _account(String email) {
    // account ka data
    final a = _accounts[email] as Map<String, dynamic>?;
    // nahi mila
    if (a == null) return null;
    // UserAccount
    return UserAccount(id: a['id'] as String, name: a['name'] as String, email: email);
  }

  /// Creates an account and signs in. Returns an error message, or null.
  // naya account banana aur sign in
  Future<String?> signUp({
    required String name,
    required String email,
    required String password,
    bool remember = true,
  }) async {
    // naam ki spaces hatana
    name = name.trim();
    // email chhote huroof mein
    email = email.trim().toLowerCase();
    // naam, email, password check
    final problem = validateName(name) ?? validateEmail(email) ?? validatePassword(password);
    // ghalti ho to message
    if (problem != null) return problem;
    // accounts
    final accounts = _accounts;
    // yeh email pehle se hai
    if (accounts.containsKey(email)) return 'An account with this email already exists';
    // 16 bytes random salt
    final salt = _randomBytes(16);
    // naya account
    accounts[email] = {
      // random id
      'id': base64Url.encode(_randomBytes(9)),
      // naam
      'name': name,
      // salt
      'salt': base64.encode(salt),
      // password ka hash (password khud kabhi save nahi)
      'hash': base64.encode(_pbkdf2(password, salt)),
      // banane ki tareekh
      'created': DateTime.now().toIso8601String(),
    };
    // save
    await _prefs.setString(_kAccounts, jsonEncode(accounts));
    // sign in
    return _startSession(email, remember);
  }

  /// Signs in. Returns an error message, or null.
  // sign in karna
  Future<String?> signIn({required String email, required String password, bool remember = true}) async {
    // email chhote huroof
    email = email.trim().toLowerCase();
    // account
    final a = _accounts[email] as Map<String, dynamic>?;
    // Same message for "no account" and "wrong password".
    // account nahi (wahi message - koi andaza na laga sake)
    if (a == null) return 'Email or password is incorrect';
    // diye password ka hash
    final hash = _pbkdf2(password, base64.decode(a['salt'] as String));
    // saved hash se milana
    if (!_sameBytes(hash, base64.decode(a['hash'] as String))) {
      // ghalat password
      return 'Email or password is incorrect';
    }
    // sahi - sign in
    return _startSession(email, remember);
  }

  // session shuru karna
  Future<String?> _startSession(String email, bool remember) async {
    // user set
    _user = _account(email);
    // stay signed in
    if (remember) {
      // session save
      await _prefs.setString(_kSession, email);
    // warna
    } else {
      // session na rakho
      await _prefs.remove(_kSession);
    }
    // screens ko batana
    notifyListeners();
    // koi ghalti nahi
    return null;
  }

  // sign out
  Future<void> signOut() async {
    // user hatana
    _user = null;
    // session mitana
    await _prefs.remove(_kSession);
    // screens ko batana (login screen)
    notifyListeners();
  }

  /// Changes the signed-in user's password. Returns an error message, or null.
  // password badalna
  Future<String?> changePassword(String current, String next) async {
    // user
    final user = _user;
    // sign in nahi
    if (user == null) return 'Not signed in';
    // accounts
    final accounts = _accounts;
    // is user ka data
    final a = accounts[user.email] as Map<String, dynamic>;
    // purana password check
    if (!_sameBytes(_pbkdf2(current, base64.decode(a['salt'] as String)),
        base64.decode(a['hash'] as String))) {
      // ghalat
      return 'Current password is incorrect';
    }
    // naya password check
    final problem = validatePassword(next);
    // ghalti
    if (problem != null) return problem;
    // naya salt
    final salt = _randomBytes(16);
    // salt save
    a['salt'] = base64.encode(salt);
    // naya hash
    a['hash'] = base64.encode(_pbkdf2(next, salt));
    // save
    await _prefs.setString(_kAccounts, jsonEncode(accounts));
    // kamyab
    return null;
  }

  // ------------------------------------------------------------ validation

  // naam kam se kam 2 huroof
  static String? validateName(String name) =>
      name.trim().length < 2 ? 'Please enter your name' : null;

  // email ka format sahi?
  static String? validateEmail(String email) =>
      _emailRe.hasMatch(email.trim()) ? null : 'Please enter a valid email address';

  // password ke qawaid
  static String? validatePassword(String password) {
    // kam se kam 6 huroof
    if (password.length < 6) return 'Password must be at least 6 characters';
    // huroof aur kam se kam ek number
    if (!password.contains(RegExp(r'[0-9]')) || !password.contains(RegExp(r'[A-Za-z]'))) {
      // message
      return 'Use letters and at least one number';
    }
    // theek
    return null;
  }

  // ------------------------------------------------------------ crypto

  // n random bytes
  static List<int> _randomBytes(int n) {
    // secure random
    final r = Random.secure();
    // bytes ki list
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  /// PBKDF2-HMAC-SHA256 with a 32-byte output (one block).
  // sirf tests ke liye bahar
  @visibleForTesting
  // PBKDF2-HMAC-SHA256: password se mazboot hash banana
  static List<int> pbkdf2(String password, List<int> salt, {int iterations = _iterations}) {
    // password ko key bana kar HMAC
    final hmac = Hmac(sha256, utf8.encode(password));
    // pehla round: salt + block number
    var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
    // nateeja
    final out = List<int>.from(u);
    // baaki rounds
    for (var i = 1; i < iterations; i++) {
      // agla round
      u = hmac.convert(u).bytes;
      // har byte
      for (var j = 0; j < out.length; j++) {
        // XOR se jorna
        out[j] ^= u[j];
      }
    }
    // 32 byte hash
    return out;
  }

  // chhota naam
  static List<int> _pbkdf2(String password, List<int> salt) => pbkdf2(password, salt);

  /// Constant-time comparison.
  // do byte lists barabar hain? (hamesha ek jitna waqt)
  static bool _sameBytes(List<int> a, List<int> b) {
    // lambai alag
    if (a.length != b.length) return false;
    // farq
    var diff = 0;
    // har byte
    for (var i = 0; i < a.length; i++) {
      // farq jama
      diff |= a[i] ^ b[i];
    }
    // koi farq nahi to barabar
    return diff == 0;
  }
}
