import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({super.key, this.onLoginSuccess});

  final VoidCallback? onLoginSuccess;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _formKey = GlobalKey<FormState>();
  final _displayName = TextEditingController();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController(); // 👈 Confirm Password Controller အသစ်

  bool _isSignUp = true;
  bool _hidePassword = true;
  bool _busy = false;
  String? _error;
  String? _success;

  static const _background = Color(0xFF0B0D17);
  static const _panel = Color(0xFF151827);
  static const _violet = Color(0xFF8B5CF6);
  static const _mint = Color(0xFF34D399);

  @override
  void dispose() {
    _displayName.dispose();
    _username.dispose();
    _email.dispose();
    _password.dispose();
    _confirmPassword.dispose(); // 👈 ဒါကို ထည့်ပါ
    super.dispose();
  }

  String _makeSukaId() {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    final suffix = List.generate(
      8,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join();
    return 'SK-$suffix';
  }

  Future<void> _createProfile(User user) async {
    final firestore = FirebaseFirestore.instance;
    final uid = user.uid;
    final handle = _username.text.trim().toLowerCase();
    final name = _displayName.text.trim();
    final email = _email.text.trim();
    final userRef = firestore.collection('users').doc(uid);
    final publicProfileRef = firestore.collection('publicProfiles').doc(uid);
    final usernameRef = firestore.collection('usernames').doc(handle);

    for (var attempt = 0; attempt < 5; attempt++) {
      final sukaId = _makeSukaId();
      final sukaIdRef = firestore.collection('sukaIds').doc(sukaId);

      try {
        await firestore.runTransaction((transaction) async {
          final usernameSnapshot = await transaction.get(usernameRef);
          final idSnapshot = await transaction.get(sukaIdRef);

          if (usernameSnapshot.exists) throw const _UsernameTaken();
          if (idSnapshot.exists) throw const _SukaIdCollision();

          final now = Timestamp.now();
          transaction.set(usernameRef, {
            'uid': uid,
            'createdAt': now,
          });
          transaction.set(sukaIdRef, {
            'uid': uid,
            'createdAt': now,
          });
          transaction.set(userRef, {
            'uid': uid,
            'displayName': name,
            'username': handle,
            'email': email,
            'sukaId': sukaId,
            'createdAt': now,
          });
          transaction.set(publicProfileRef, {
            'uid': uid,
            'displayName': name,
            'username': handle,
            'sukaId': sukaId,
            'createdAt': now,
          });
        });
        return;
      } on _UsernameTaken {
        rethrow;
      } on _SukaIdCollision {
        if (attempt == 4) rethrow;
      }
    }
  }

  Future<void> _ensurePublicProfile(User user) async {
    final firestore = FirebaseFirestore.instance;
    final privateDoc = await firestore.collection('users').doc(user.uid).get();
    if (!privateDoc.exists) return;

    final data = privateDoc.data()!;
    await firestore.collection('publicProfiles').doc(user.uid).set({
      'uid': user.uid,
      'displayName': data['displayName'] ?? user.displayName ?? 'SukaChat user',
      'username': data['username'],
      'sukaId': data['sukaId'],
      'createdAt': data['createdAt'] ?? Timestamp.now(),
    }, SetOptions(merge: true));
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });

    try {
      final email = _email.text.trim();
      final password = _password.text;

      if (_isSignUp) {
        // 👇 စကားဝှက် နှစ်ခု တူမတူ အရင်စစ်ပါ
        if (_password.text != _confirmPassword.text) {
          throw const FormatException('စကားဝှက် နှစ်ခု မတူညီပါ။ ပြန်စစ်ပါ။');
        }

        final credential = await FirebaseAuth.instance
            .createUserWithEmailAndPassword(email: email, password: password);
        final user = credential.user!;

        try {
          await user.updateDisplayName(_displayName.text.trim());
          await _createProfile(user);
        } catch (_) {
          await user.delete();
          rethrow;
        }

        await FirebaseAuth.instance.signOut();
        if (!mounted) return;
        setState(() {
          _isSignUp = false;
          _displayName.clear();
          _username.clear();
          _password.clear();
          _confirmPassword.clear(); // 👈 ဒါကို ထည့်ပါ
          _success = 'အကောင့်ဖွင့်ပြီးပါပြီ။ ယခု အကောင့်ဝင်နိုင်ပါပြီ။';
        });
      } else {
        final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
        await _ensurePublicProfile(credential.user!);
        widget.onLoginSuccess?.call();
      }
    } on _UsernameTaken {
      if (mounted) setState(() => _error = 'ဒီ username ကို အသုံးပြုပြီးသားပါ။ တခြားတစ်ခုရွေးပါ။');
    } on _SukaIdCollision {
      if (mounted) setState(() => _error = 'ID ဖန်တီးမရသေးပါ။ ထပ်မံကြိုးစားပါ။');
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = switch (e.code) {
            'email-already-in-use' => 'ဒီအီးမေးလ်နဲ့ အကောင့်ရှိပြီးသားပါ။',
            'invalid-email' => 'အီးမေးလ်လိပ်စာကို စစ်ဆေးပါ။',
            'weak-password' => 'အနည်းဆုံး ၆ လုံးရှိတဲ့ password သုံးပါ။',
            'user-not-found' || 'wrong-password' || 'invalid-credential' =>
              'အီးမေးလ် သို့မဟုတ် password မှားနေပါတယ်။',
            'network-request-failed' => 'အင်တာနက်ချိတ်ဆက်မှုကို စစ်ဆေးပါ။',
            _ => e.message ?? 'ဝင်ရောက်မှု မအောင်မြင်ပါ။ ထပ်ကြိုးစားပါ။',
          });
    } on FirebaseException catch (e) {
      if (mounted) {
        setState(() => _error = 'Firebase အမှား (${e.code}): ${e.message ?? 'အသေးစိတ်မရှိပါ။'}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'နည်းပညာဆိုင်ရာ အမှား: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _decoration(String label, IconData icon, {Widget? suffix}) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, color: Colors.white60),
      suffixIcon: suffix,
      filled: true,
      fillColor: _panel,
      labelStyle: const TextStyle(color: Colors.white60),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: Colors.white.withOpacity(0.06)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: _violet, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Colors.redAccent),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    bool obscureText = false,
    Widget? suffix,
    String? helperText,
    Iterable<String>? autofillHints,
  }) {
    return TextFormField(
      controller: controller,
      validator: validator,
      keyboardType: keyboardType,
      obscureText: obscureText,
      autofillHints: autofillHints,
      autocorrect: false,
      textCapitalization: TextCapitalization.none,
      style: const TextStyle(color: Colors.white),
      decoration: _decoration(label, icon, suffix: suffix).copyWith(
        helperText: helperText,
        helperStyle: const TextStyle(color: Colors.white38),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _background,
      body: Stack(
        children: [
          Positioned(
            top: -110,
            right: -80,
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _violet.withOpacity(0.13),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 28, 22, 30),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            gradient: const LinearGradient(
                              colors: [_violet, Color(0xFF5B8CFF)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: _violet.withOpacity(0.28),
                                blurRadius: 25,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.forum_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'SukaChat',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        _isSignUp
                            ? 'သင့်အတွက် ကိုယ်ပိုင်နေရာလေး စတင်ဖန်တီးပါ'
                            : 'သင့်စကားဝိုင်းဆီ ပြန်လာပါ',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white60),
                      ),
                      const SizedBox(height: 26),
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: const Color(0xFF101321).withOpacity(0.94),
                          borderRadius: BorderRadius.circular(26),
                          border: Border.all(color: Colors.white.withOpacity(0.07)),
                        ),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: _tabButton('အကောင့်ဖွင့်ရန်', _isSignUp, () {
                                      setState(() {
                                        _isSignUp = true;
                                        _error = null;
                                        _success = null;
                                      });
                                    }),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _tabButton('ဝင်ရန်', !_isSignUp, () {
                                      setState(() {
                                        _isSignUp = false;
                                        _error = null;
                                        _success = null;
                                      });
                                    }),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 22),
                              if (_isSignUp) ...[
                                _field(
                                  controller: _displayName,
                                  label: 'ပြသမည့်အမည်',
                                  icon: Icons.badge_outlined,
                                  autofillHints: const [AutofillHints.name],
                                  validator: (value) {
                                    if (value == null || value.trim().isEmpty) {
                                      return 'ပြသမည့်အမည် ထည့်ပါ။';
                                    }
                                    if (value.trim().length > 40) {
                                      return 'အမည်ကို စာလုံး ၄၀ ထက်မကျော်စေပါနှင့်။';
                                    }
                                    return null;
                                  },
                                ),
                                const SizedBox(height: 14),
                                _field(
                                  controller: _username,
                                  label: 'Username',
                                  icon: Icons.alternate_email,
                                  helperText: 'အက္ခရာ၊ နံပါတ်၊ _ ကိုသုံးပါ (၃–၂၀ လုံး)',
                                  validator: (value) {
                                    final handle = value?.trim() ?? '';
                                    if (!RegExp(r'^[a-zA-Z0-9_]{3,20}$').hasMatch(handle)) {
                                      return '၃–၂၀ လုံး၊ အင်္ဂလိပ်အက္ခရာ/နံပါတ်/_ သာသုံးပါ။';
                                    }
                                    return null;
                                  },
                                ),
                                const SizedBox(height: 14),
                              ],
                              _field(
                                controller: _email,
                                label: 'အီးမေးလ်',
                                icon: Icons.email_outlined,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: const [AutofillHints.email],
                                validator: (value) {
                                  final email = value?.trim() ?? '';
                                  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
                                    return 'မှန်ကန်တဲ့ အီးမေးလ်လိပ်စာ ထည့်ပါ။';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 14),
                              _field(
                                controller: _password,
                                label: 'စကားဝှက်',
                                icon: Icons.lock_outline,
                                obscureText: _hidePassword,
                                autofillHints: _isSignUp
                                    ? const [AutofillHints.newPassword]
                                    : const [AutofillHints.password],
                                suffix: IconButton(
                                  onPressed: () => setState(() => _hidePassword = !_hidePassword),
                                  icon: Icon(
                                    _hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                    color: Colors.white54,
                                  ),
                                ),
                                validator: (value) {
                                  final password = value ?? '';
                                  if (password.length < 6) {
                                    return 'စကားဝှက် အနည်းဆုံး ၆ လုံး ထည့်ပါ။';
                                  }
                                  return null;
                                },
                              ),
                              // 👇 Suka ID အစား Confirm Password အကွက်
                              if (_isSignUp) ...[
                                const SizedBox(height: 14),
                                _field(
                                  controller: _confirmPassword,
                                  label: 'စကားဝှက် အတည်ပြုပါ',
                                  icon: Icons.lock_reset,
                                  obscureText: _hidePassword,
                                  validator: (value) {
                                    if (value != _password.text) {
                                      return 'စကားဝှက် မတူညီပါ။ ပြန်စစ်ပါ။';
                                    }
                                    return null;
                                  },
                                ),
                              ],
                              if (_error != null) ...[
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.redAccent.withOpacity(0.10),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(color: Color(0xFFFF8A8A)),
                                  ),
                                ),
                              ],
                              if (_success != null) ...[
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: _mint.withOpacity(0.10),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    _success!,
                                    style: const TextStyle(color: _mint),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 20),
                              SizedBox(
                                height: 54,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    gradient: const LinearGradient(
                                      colors: [_violet, Color(0xFF5B8CFF)],
                                    ),
                                  ),
                                  child: ElevatedButton(
                                    onPressed: _busy ? null : _submit,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.transparent,
                                      disabledBackgroundColor: Colors.transparent,
                                      shadowColor: Colors.transparent,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                    ),
                                    child: _busy
                                        ? const SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : Text(
                                            _isSignUp ? 'အကောင့်ဖွင့်မယ်' : 'ဝင်မယ်',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 16,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'ဆက်လုပ်ခြင်းဖြင့် ဝန်ဆောင်မှုစည်းမျဉ်းများကို လက်ခံသည်ဟု မှတ်ယူပါသည်။',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white38, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(String text, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: _busy ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: selected ? _violet.withOpacity(0.19) : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: selected ? _violet.withOpacity(0.55) : Colors.white.withOpacity(0.07),
          ),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white60,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _UsernameTaken implements Exception {
  const _UsernameTaken();
}

class _SukaIdCollision implements Exception {
  const _SukaIdCollision();
}