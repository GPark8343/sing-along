import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/config/google_auth_config.dart';
import '../onboarding/permission_screen.dart';
import '../theme/metal_theme.dart';

/// Account info (signed-in email) and the sign-out action — split out of the home screen's app
/// bar so that screen reads as just "now playing"/saved songs, not also an account-settings
/// surface. Also where the notification-access permission's *status* is shown once granted (the
/// home screen keeps the actionable "허용" card/button while it's still needed, but drops the
/// permanent "허용됨" row once it isn't — that status still has to live somewhere, so it lives
/// here instead).
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _signingOut = false;
  PermissionStatus? _permissionStatus;

  @override
  void initState() {
    super.initState();
    PermissionStatus.current().then((status) {
      if (mounted) setState(() => _permissionStatus = status);
    });
  }

  Future<void> _signOut() async {
    setState(() => _signingOut = true);
    try {
      // A harmless no-op if this account never went through Google in the first place —
      // clearing it too means the account picker shows up again next time, instead of silently
      // re-authenticating as whoever's still remembered.
      if (googleWebClientId.isNotEmpty) {
        await GoogleSignIn.instance.signOut();
      }
      await FirebaseAuth.instance.signOut();
      // No need to reset _signingOut on success — AuthGate swaps the whole app out for
      // LoginPage as soon as the sign-out above fires its authStateChanges event, tearing down
      // this pushed route along with everything beneath it.
    } catch (_) {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = FirebaseAuth.instance.currentUser?.email;
    // Blocks the system back gesture/button too while signing out — there's nothing sensible
    // for it to do here except let the sign-out finish and land on LoginPage, same as every
    // other control on this screen during this window (see the AbsorbPointer below).
    return PopScope(
      canPop: !_signingOut,
      child: Scaffold(
        backgroundColor: MetalTheme.base,
        extendBody: true,
        appBar: AppBar(
          backgroundColor: MetalTheme.base,
          foregroundColor: MetalTheme.textPrimary,
          elevation: 0,
          title: const Text('설정'),
        ),
        body: SizedBox.expand(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(
                decoration: const BoxDecoration(
                  gradient: MetalTheme.backgroundGradient,
                ),
                child: SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MetalCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '로그인 계정',
                                style: TextStyle(
                                  color: MetalTheme.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                email ?? '알 수 없음',
                                style: const TextStyle(
                                  color: MetalTheme.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        MetalCard(
                          child: Row(
                            children: [
                              Icon(
                                _permissionStatus?.allGranted ?? false
                                    ? Icons.check_circle
                                    : Icons.error_outline,
                                color: _permissionStatus?.allGranted ?? false
                                    ? MetalTheme.steelBright
                                    : Colors.orangeAccent,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _permissionStatus == null
                                      ? '알림 접근 권한 확인 중...'
                                      : _permissionStatus!.allGranted
                                      ? '알림 접근 권한 허용됨'
                                      : '알림 접근 권한이 허용되지 않았어요',
                                  style: const TextStyle(
                                    color: MetalTheme.textPrimary,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 32),
                        OutlinedButton.icon(
                          onPressed: _signingOut ? null : _signOut,
                          icon: _signingOut
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: MetalTheme.textMuted,
                                  ),
                                )
                              : const Icon(Icons.logout),
                          label: Text(_signingOut ? '로그아웃 중...' : '로그아웃'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: MetalTheme.textPrimary,
                            side: const BorderSide(
                              color: MetalTheme.edgeHighlight,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Blocks every control on the screen below it (not just the logout button itself)
              // while signing out — whatever the user does here, it should just resolve to
              // AuthGate swapping the whole app for LoginPage once the sign-out finishes, not
              // let a stray tap on something else race against that.
              if (_signingOut)
                Positioned.fill(
                  child: AbsorbPointer(
                    child: Container(
                      color: Colors.black54,
                      child: const Center(
                        child: CircularProgressIndicator(
                          color: MetalTheme.steelBright,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
