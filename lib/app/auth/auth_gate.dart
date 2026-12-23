import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../data/hive/hive_bootstrap.dart';
import '../../main.dart';
import 'login_page.dart';
import 'verify_email_page.dart';

/// Gates the actual app behind Firebase sign-in — [HomePage] (and the Perplexity-search spend
/// it can trigger) is only ever reachable once [FirebaseAuth] has a signed-in user, so a shared
/// or leaked copy of the APK can't run up this app's own API usage.
///
/// An email/password account also has to verify its address before getting in ([VerifyEmailPage])
/// — a Google account is considered verified already, Google having done that itself.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.boxes});

  final HiveBoxes boxes;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  User? _user;
  late final StreamSubscription<User?> _authSubscription;

  @override
  void initState() {
    super.initState();
    _user = FirebaseAuth.instance.currentUser;
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (mounted) setState(() => _user = user);
    });
  }

  @override
  void dispose() {
    _authSubscription.cancel();
    super.dispose();
  }

  // Firebase's own authStateChanges stream only fires on an actual sign-in/sign-out — verifying
  // an email address doesn't re-fire it (same session, same uid), so [VerifyEmailPage] calls
  // this after a reload() to re-read the now-updated emailVerified flag without needing a
  // round-trip sign-out/sign-in.
  void _refreshUser() {
    setState(() => _user = FirebaseAuth.instance.currentUser);
  }

  bool get _needsEmailVerification {
    final user = _user;
    if (user == null) return false;
    final isPasswordAccount = user.providerData.any(
      (info) => info.providerId == 'password',
    );
    return isPasswordAccount && !user.emailVerified;
  }

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (user == null) return const LoginPage();
    if (_needsEmailVerification) {
      return VerifyEmailPage(user: user, onVerified: _refreshUser);
    }
    return HomePage(boxes: widget.boxes);
  }
}
