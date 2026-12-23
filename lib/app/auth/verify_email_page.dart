import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../theme/metal_theme.dart';

/// Shown by [AuthGate] for an email/password account that hasn't clicked the verification
/// link yet — blocks entry to the app itself (and the Perplexity-search spend that unlocks)
/// until the address is confirmed, the same way a Google account is already confirmed by
/// Google having verified it.
class VerifyEmailPage extends StatefulWidget {
  const VerifyEmailPage({super.key, required this.user, required this.onVerified});

  final User user;
  // Called after this page has reloaded the user and found emailVerified now true — AuthGate
  // re-reads FirebaseAuth.instance.currentUser in response (reload() alone doesn't re-fire
  // authStateChanges, since it's the same sign-in session).
  final VoidCallback onVerified;

  @override
  State<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends State<VerifyEmailPage> {
  bool _busy = false;
  String? _message;

  Future<void> _resend() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.user.sendEmailVerification();
      if (mounted) setState(() => _message = '인증 메일을 다시 보냈어요');
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(
          () => _message = e.code == 'too-many-requests'
              ? '너무 자주 요청했어요. 잠시 후 다시 시도해주세요'
              : (e.message ?? '전송에 실패했어요'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.user.reload();
      final verified = FirebaseAuth.instance.currentUser?.emailVerified ?? false;
      if (verified) {
        widget.onVerified();
        return;
      }
      if (mounted) setState(() => _message = '아직 인증되지 않았어요');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MetalTheme.base,
      body: Container(
        decoration: const BoxDecoration(gradient: MetalTheme.backgroundGradient),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: MetalCard(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(
                      Icons.mark_email_unread_outlined,
                      size: 40,
                      color: MetalTheme.steel,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '이메일 인증이 필요해요',
                      style: TextStyle(
                        color: MetalTheme.textPrimary,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${widget.user.email}로 보낸 인증 메일의 링크를 확인해주세요',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: MetalTheme.textSecondary),
                    ),
                    if (_message != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _message!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: MetalTheme.steelBright, fontSize: 13),
                      ),
                    ],
                    const SizedBox(height: 20),
                    MetalButton(
                      icon: Icons.refresh,
                      label: _busy ? '확인 중...' : '인증 완료, 새로고침',
                      onPressed: _busy ? null : _refresh,
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy ? null : _resend,
                      child: const Text(
                        '인증 메일 재전송',
                        style: TextStyle(color: MetalTheme.textSecondary),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => FirebaseAuth.instance.signOut(),
                      child: const Text(
                        '로그아웃',
                        style: TextStyle(color: MetalTheme.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
