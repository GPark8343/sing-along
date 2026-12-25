import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/google_auth_config.dart';
import '../onboarding/faq_page.dart';
import '../onboarding/guide_book_page.dart';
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
      // AuthGate only swaps what the *root* route itself renders (HomePage -> LoginPage) once
      // the authStateChanges event above fires — it has no way to pop whatever's pushed on top
      // of that root route, so without this, this page (and its "로그아웃 중..." spinner) would
      // just sit there forever, stuck in front of a LoginPage nobody can see yet.
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (_) {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  // No in-app self-service deletion flow yet — this just opens an email to the address that
  // already handles every other inquiry in this app (report dialogs, FAQ), with the account's
  // own email pre-filled so there's no back-and-forth to identify which account to delete.
  Future<void> _requestAccountDeletion() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MetalTheme.surfaceDark,
        title: const Text(
          '계정 삭제를 요청할까요?',
          style: TextStyle(color: MetalTheme.textPrimary),
        ),
        content: const Text(
          '메일 앱이 열리면 그대로 보내주세요. 확인 후 계정과 관련된 데이터를 삭제해드려요.',
          style: TextStyle(color: MetalTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('메일 보내기'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final email = FirebaseAuth.instance.currentUser?.email ?? '(알 수 없음)';
    final subject = Uri.encodeComponent('sing-along 계정 삭제 요청');
    // Uri(queryParameters: ...) encodes spaces as "+" (the application/x-www-form-urlencoded
    // convention for HTTP query strings), but mailto's subject/body fields follow RFC 6068,
    // where "+" is a literal character — mail apps render it as-is instead of a space. Building
    // the query string by hand with Uri.encodeComponent (which uses %20) avoids that.
    final body = Uri.encodeComponent(
      '계정 이메일: $email\n\n이 계정과 관련된 데이터 삭제를 요청합니다.',
    );
    final uri = Uri.parse(
      'mailto:inging8343@gmail.com?subject=$subject&body=$body',
    );
    await launchUrl(uri);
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
          title: Text('설정', style: MetalTheme.appBarTitleStyle(context)),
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
                        const SizedBox(height: 16),
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => Navigator.of(context).push(
                            CupertinoPageRoute(
                              builder: (context) => const GuideBookPage(),
                            ),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.menu_book_outlined,
                                  color: MetalTheme.textMuted,
                                  size: 18,
                                ),
                                SizedBox(width: 8),
                                Text(
                                  '앱 사용법 보기',
                                  style: TextStyle(
                                    color: MetalTheme.textSecondary,
                                  ),
                                ),
                                Spacer(),
                                Icon(
                                  Icons.chevron_right,
                                  color: MetalTheme.textMuted,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => Navigator.of(context).push(
                            CupertinoPageRoute(
                              builder: (context) => const FaqPage(),
                            ),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.help_outline,
                                  color: MetalTheme.textMuted,
                                  size: 18,
                                ),
                                SizedBox(width: 8),
                                Text(
                                  '자주 묻는 질문',
                                  style: TextStyle(
                                    color: MetalTheme.textSecondary,
                                  ),
                                ),
                                Spacer(),
                                Icon(
                                  Icons.chevron_right,
                                  color: MetalTheme.textMuted,
                                  size: 18,
                                ),
                              ],
                            ),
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
                        const SizedBox(height: 10),
                        TextButton(
                          onPressed: _requestAccountDeletion,
                          child: const Text(
                            '계정 삭제 요청',
                            style: TextStyle(color: MetalTheme.textMuted),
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
