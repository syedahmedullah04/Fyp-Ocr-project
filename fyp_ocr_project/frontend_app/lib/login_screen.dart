// login_screen.dart
//
// First page: sign in, or create an account. Accounts are kept on this
// phone (see auth_service.dart); "Stay signed in" skips this page next time.

// Flutter widgets
import 'package:flutter/material.dart';
// Clipboard
import 'package:flutter/services.dart';

// accounts
import 'auth_service.dart';
// rang aur logo
import 'theme.dart';

// LoginScreen: sign in / account banana
class LoginScreen extends StatefulWidget {
  // constructor
  const LoginScreen({super.key, required this.auth});

  // login service
  final AuthService auth;

  // state
  @override
  // state banana
  State<LoginScreen> createState() => _LoginScreenState();
}

// screen ki state (animation ke saath)
class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
  // form ki key (check ke liye)
  final _form = GlobalKey<FormState>();
  // naam box
  final _name = TextEditingController();
  // email box
  final _email = TextEditingController();
  // password box
  final _password = TextEditingController();
  // confirm password box
  final _confirm = TextEditingController();
  // shuru ki fade animation (1.1 second)
  late final AnimationController _intro =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..forward();

  // account banane ka mode?
  bool _signUp = false;
  // signed in rehna?
  bool _remember = true;
  // password dikhana?
  bool _showPassword = false;
  // kaam chal raha?
  bool _busy = false;
  // error message
  String? _error;

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // animation khatam
    _intro.dispose();
    // naam
    _name.dispose();
    // email
    _email.dispose();
    // password
    _password.dispose();
    // confirm
    _confirm.dispose();
    // parent
    super.dispose();
  }

  // Sign in / Create account dabaya
  Future<void> _submit() async {
    // purana error hatana
    setState(() => _error = null);
    // form ghalat ho to ruk jao
    if (!(_form.currentState?.validate() ?? false)) return;
    // loading
    setState(() => _busy = true);
    // sign up ya sign in
    final error = _signUp
        ? await widget.auth.signUp(
            name: _name.text, email: _email.text, password: _password.text, remember: _remember)
        : await widget.auth.signIn(email: _email.text, password: _password.text, remember: _remember);
    // screen band
    if (!mounted) return;
    // update
    setState(() {
      // loading band
      _busy = false;
      // error (agar ho)
      _error = error;
    });
  }

  // sign in aur sign up mein badalna
  void _toggleMode() => setState(() {
        // mode ulta
        _signUp = !_signUp;
        // error hatana
        _error = null;
        // form reset
        _form.currentState?.reset();
      });

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // animation curve
    final fade = CurvedAnimation(parent: _intro, curve: Curves.easeOutCubic);
    // screen
    return Scaffold(
      // background
      body: HarfBackground(
        // safe area
        child: SafeArea(
          // beech mein
          child: Center(
            // scroll
            child: SingleChildScrollView(
              // faasla
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
              // fade in
              child: FadeTransition(
                // opacity
                opacity: fade,
                // thoda upar khisakna
                child: SlideTransition(
                  // neeche se upar
                  position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(fade),
                  // zyada se zyada chaudai
                  child: ConstrainedBox(
                    // 440
                    constraints: const BoxConstraints(maxWidth: 440),
                    // column
                    child: Column(
                      // hisse
                      children: [
                        // logo
                        const HarfLogo(size: 84, showTagline: false),
                        // faasla
                        const SizedBox(height: 6),
                        // heading
                        Text(_signUp ? 'Create your account' : 'Sign in to continue',
                            style: Theme.of(context).textTheme.bodyMedium),
                        // faasla
                        const SizedBox(height: 24),
                        // form card
                        _buildCard(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // form card
  Widget _buildCard() {
    // card
    return Card(
      // margin nahi
      margin: EdgeInsets.zero,
      // padding
      child: Padding(
        // faasla
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
        // form
        child: Form(
          // key
          key: _form,
          // autofill (password manager)
          child: AutofillGroup(
            // column
            child: Column(
              // poori chaudai
              crossAxisAlignment: CrossAxisAlignment.stretch,
              // hisse
              children: [
                // naam (sirf sign up mein, animation ke saath)
                AnimatedSize(
                  // 250 ms
                  duration: const Duration(milliseconds: 250),
                  // sign up ho to
                  child: _signUp
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: TextFormField(
                            controller: _name,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.name],
                            decoration: _field('Full name', Icons.person_outline)
                                .copyWith(suffixIcon: _ClipboardButtons(controller: _name)),
                            validator: (v) => AuthService.validateName(v ?? ''),
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                // email box
                TextFormField(
                  // controller
                  controller: _email,
                  // email keyboard
                  keyboardType: TextInputType.emailAddress,
                  // agla box
                  textInputAction: TextInputAction.next,
                  // autocorrect band
                  autocorrect: false,
                  // autofill
                  autofillHints: const [AutofillHints.email],
                  // label, icon, copy/paste
                  decoration: _field('Email', Icons.alternate_email)
                      .copyWith(suffixIcon: _ClipboardButtons(controller: _email)),
                  // email check
                  validator: (v) => AuthService.validateEmail(v ?? ''),
                ),
                // faasla
                const SizedBox(height: 14),
                // password box
                TextFormField(
                  // controller
                  controller: _password,
                  // chhupa hua (jab tak dikhana na ho)
                  obscureText: !_showPassword,
                  // sign up mein agla, warna done
                  textInputAction: _signUp ? TextInputAction.next : TextInputAction.done,
                  // autofill
                  autofillHints: [_signUp ? AutofillHints.newPassword : AutofillHints.password],
                  // label aur icon
                  decoration: _field('Password', Icons.lock_outline).copyWith(
                    // copy/paste buttons
                    suffixIcon: _ClipboardButtons(
                      // controller
                      controller: _password,
                      // dikhe to hi copy
                      allowCopy: _showPassword,
                      // aankh wala button
                      trailing: IconButton(
                        // tooltip
                        tooltip: _showPassword ? 'Hide password' : 'Show password',
                        // icon
                        icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
                        // dikhana on/off
                        onPressed: () => setState(() => _showPassword = !_showPassword),
                      ),
                    ),
                    // sign up mein hidayat
                    helperText: _signUp ? 'At least 6 characters, with a number' : null,
                  ),
                  // password check
                  validator: (v) => _signUp
                      ? AuthService.validatePassword(v ?? '')
                      : ((v ?? '').isEmpty ? 'Please enter your password' : null),
                  // Enter par sign in
                  onFieldSubmitted: (_) => _signUp ? null : _submit(),
                ),
                // confirm password (sirf sign up)
                AnimatedSize(
                  // 250 ms
                  duration: const Duration(milliseconds: 250),
                  // sign up ho to
                  child: _signUp
                      ? Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: TextFormField(
                            controller: _confirm,
                            obscureText: !_showPassword,
                            textInputAction: TextInputAction.done,
                            decoration: _field('Confirm password', Icons.lock_reset).copyWith(
                                suffixIcon: _ClipboardButtons(controller: _confirm, allowCopy: _showPassword)),
                            validator: (v) => v != _password.text ? 'Passwords do not match' : null,
                            onFieldSubmitted: (_) => _submit(),
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                // faasla
                const SizedBox(height: 6),
                // Stay signed in checkbox
                CheckboxListTile(
                  // value
                  value: _remember,
                  // badalne par
                  onChanged: (v) => setState(() => _remember = v ?? true),
                  // faasla nahi
                  contentPadding: EdgeInsets.zero,
                  // checkbox bayein
                  controlAffinity: ListTileControlAffinity.leading,
                  // rang
                  activeColor: HarfColors.gold,
                  // tick rang
                  checkColor: HarfColors.navy,
                  // label
                  title: const Text('Stay signed in'),
                ),
                // error ho to
                if (_error != null)
                  // padding
                  Padding(
                    // faasla
                    padding: const EdgeInsets.only(bottom: 10),
                    // error text
                    child: Text(_error!,
                        // beech mein
                        textAlign: TextAlign.center,
                        // laal
                        style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600)),
                  ),
                // Sign in / Create button
                FilledButton(
                  // kaam ke waqt band
                  onPressed: _busy ? null : _submit,
                  // oonchai
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  // loading ho to ghoomta nishaan
                  child: _busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: HarfColors.navy))
                      : Text(_signUp ? 'Create account' : 'Sign in'),
                ),
                // faasla
                const SizedBox(height: 8),
                // mode badalne ka button
                TextButton(
                  // kaam ke waqt band
                  onPressed: _busy ? null : _toggleMode,
                  // text
                  child: Text(_signUp
                      ? 'Already have an account? Sign in'
                      : 'New to HarfScan? Create an account'),
                ),
                // sign in mode mein
                if (!_signUp)
                  // Forgot password
                  TextButton(
                    // dabane par
                    onPressed: _busy ? null : _forgotPassword,
                    // text
                    child: Text('Forgot password?',
                        style: TextStyle(color: HarfColors.ink.withValues(alpha: 0.7))),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // password bhool gaye: samjhana
  void _forgotPassword() => showDialog<void>(
        // context
        context: context,
        // dialog
        builder: (ctx) => AlertDialog(
          // background
          backgroundColor: HarfColors.slate,
          // title
          title: const Text('Forgot password'),
          // tafseel
          content: const Text(
              'Accounts are stored only on this phone, so the password cannot be sent by email. '
              'Create a new account, or sign in with the password you chose.'),
          // OK
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );

  // text box ki shakal
  InputDecoration _field(String label, IconData icon) => InputDecoration(
        // label
        labelText: label,
        // icon
        prefixIcon: Icon(icon),
        // border
        border: const OutlineInputBorder(),
        // focus border
        focusedBorder:
            const OutlineInputBorder(borderSide: BorderSide(color: HarfColors.gold, width: 1.5)),
      );
}

/// Copy and paste buttons inside a text field (long-press also opens the
/// system Copy / Paste / Select all menu). Passwords can only be copied
/// while they are shown.
// _ClipboardButtons: copy/paste buttons
class _ClipboardButtons extends StatelessWidget {
  // constructor
  const _ClipboardButtons({required this.controller, this.allowCopy = true, this.trailing});

  // kis box ke
  final TextEditingController controller;
  // copy ho sakta?
  final bool allowCopy;
  // aakhir mein aur button
  final Widget? trailing;

  // paste karna
  Future<void> _paste(BuildContext context) async {
    // clipboard parhna
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    // text
    final text = data?.text?.trim() ?? '';
    // khaali
    if (text.isEmpty) {
      // screen ho to
      if (context.mounted) {
        // message
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Nothing to paste - copy some text first')));
      }
      // khatam
      return;
    }
    // box mein text aur cursor aakhir mein
    controller.value = TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  // copy karna
  void _copy(BuildContext context) {
    // khaali
    if (controller.text.isEmpty) return;
    // clipboard mein
    Clipboard.setData(ClipboardData(text: controller.text));
    // message
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // row
    return Row(
      // jitni zaroorat
      mainAxisSize: MainAxisSize.min,
      // hisse
      children: [
        // copy ho sakta ho to
        if (allowCopy)
          // Copy button
          IconButton(
            // tooltip
            tooltip: 'Copy',
            // chhota
            visualDensity: VisualDensity.compact,
            // icon
            icon: const Icon(Icons.copy, size: 20),
            // copy
            onPressed: () => _copy(context),
          ),
        // Paste button
        IconButton(
          // tooltip
          tooltip: 'Paste',
          // chhota
          visualDensity: VisualDensity.compact,
          // icon
          icon: const Icon(Icons.content_paste, size: 20),
          // paste
          onPressed: () => _paste(context),
        ),
        // aur button (agar ho)
        ?trailing,
      ],
    );
  }
}
