import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/config/google_auth_config.dart';
import '../theme/metal_theme.dart';

/// Shown by [AuthGate] whenever nobody is signed in — either a Google account, or an
/// email/password account (which then has to verify its address before [AuthGate] lets it
/// through to [VerifyEmailPage]/the app).
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isSignUp = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String _messageFor(FirebaseAuthException e) {
    switch (e.code) {
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return '이메일 또는 비밀번호가 올바르지 않습니다';
      case 'email-already-in-use':
        return '이미 가입된 이메일입니다';
      case 'weak-password':
        return '비밀번호는 6자 이상이어야 해요';
      case 'invalid-email':
        return '이메일 형식이 올바르지 않습니다';
      case 'too-many-requests':
        return '시도가 너무 많아요. 잠시 후 다시 시도해주세요';
      default:
        return e.message ?? '오류가 발생했어요';
    }
  }

  Future<void> _submitEmailPassword() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = '이메일과 비밀번호를 입력해주세요');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_isSignUp) {
        final credential = await FirebaseAuth.instance
            .createUserWithEmailAndPassword(email: email, password: password);
        await credential.user?.sendEmailVerification();
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
      }
      // No navigation needed here — AuthGate's authStateChanges listener picks this up and
      // swaps to VerifyEmailPage/HomePage on its own.
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = _messageFor(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() => _error = '먼저 이메일을 입력해주세요');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$email 으로 재설정 메일을 보냈어요')),
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = _messageFor(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signInWithGoogle() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) {
        throw Exception('Google 인증 토큰을 받지 못했어요');
      }
      final credential = GoogleAuthProvider.credential(idToken: idToken);
      await FirebaseAuth.instance.signInWithCredential(credential);
    } on GoogleSignInException catch (e) {
      // A cancel/dismiss isn't an error worth showing — the user just backed out.
      if (e.code != GoogleSignInExceptionCode.canceled && mounted) {
        setState(() => _error = e.description ?? 'Google 로그인에 실패했어요');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = _messageFor(e));
    } catch (e) {
      if (mounted) setState(() => _error = 'Google 로그인에 실패했어요');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: MetalTheme.base,
      body: Container(
        decoration: const BoxDecoration(gradient: MetalTheme.backgroundGradient),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.graphic_eq,
                        size: screenWidth * 0.08,
                        color: MetalTheme.steelBright,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'sing-along',
                        style: TextStyle(
                          color: MetalTheme.textPrimary,
                          fontSize: screenWidth * 0.08,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: screenWidth * 0.1),
                  MetalCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _isSignUp ? '회원가입' : '로그인',
                          style: const TextStyle(
                            color: MetalTheme.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          style: const TextStyle(color: MetalTheme.textPrimary),
                          decoration: const InputDecoration(
                            labelText: '이메일',
                            labelStyle: TextStyle(color: MetalTheme.textMuted),
                            enabledBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: MetalTheme.edgeHighlight),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: MetalTheme.steelBright),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passwordController,
                          obscureText: true,
                          style: const TextStyle(color: MetalTheme.textPrimary),
                          decoration: const InputDecoration(
                            labelText: '비밀번호',
                            labelStyle: TextStyle(color: MetalTheme.textMuted),
                            enabledBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: MetalTheme.edgeHighlight),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: MetalTheme.steelBright),
                            ),
                          ),
                          onSubmitted: (_) => _busy ? null : _submitEmailPassword(),
                        ),
                        if (!_isSignUp) ...[
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: _busy ? null : _resetPassword,
                              child: const Text(
                                '비밀번호를 잊으셨나요?',
                                style: TextStyle(color: MetalTheme.textSecondary),
                              ),
                            ),
                          ),
                        ] else
                          const SizedBox(height: 12),
                        if (_error != null) ...[
                          Text(
                            _error!,
                            style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                          ),
                          const SizedBox(height: 8),
                        ],
                        MetalButton(
                          label: _busy
                              ? '처리 중...'
                              : (_isSignUp ? '회원가입' : '로그인'),
                          onPressed: _busy ? null : _submitEmailPassword,
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _isSignUp = !_isSignUp;
                                  _error = null;
                                }),
                          child: Text(
                            _isSignUp
                                ? '이미 계정이 있으신가요? 로그인'
                                : '계정이 없으신가요? 회원가입',
                            style: const TextStyle(color: MetalTheme.steelBright),
                          ),
                        ),
                        if (googleWebClientId.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: const [
                              Expanded(child: Divider(color: MetalTheme.edgeHighlight)),
                              Padding(
                                padding: EdgeInsets.symmetric(horizontal: 8),
                                child: Text(
                                  '또는',
                                  style: TextStyle(color: MetalTheme.textMuted, fontSize: 12),
                                ),
                              ),
                              Expanded(child: Divider(color: MetalTheme.edgeHighlight)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          MetalButton(
                            icon: Icons.login,
                            label: 'Google로 계속하기',
                            onPressed: _busy ? null : _signInWithGoogle,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
