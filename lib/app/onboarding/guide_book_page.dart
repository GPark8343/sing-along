import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/metal_theme.dart';
import 'faq_page.dart';

/// A short, swipeable walkthrough of what the app actually looks like in use — shown once after
/// a brand-new user's first sign-in (see HomePage), and reachable again anytime from
/// SettingsPage. Each page pairs a plain-text explanation with a small, inert mockup of the real
/// screen it's describing (built from the app's own MetalCard/MetalButton/colors, not a static
/// screenshot) so it stays visually in sync with the actual UI without needing image assets.
class GuideBookPage extends StatefulWidget {
  const GuideBookPage({super.key});

  @override
  State<GuideBookPage> createState() => _GuideBookPageState();
}

class _GuideBookPageState extends State<GuideBookPage> {
  final _controller = PageController();
  int _page = 0;

  static const _slideCount = 5;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    if (_page == _slideCount - 1) {
      Navigator.of(context).pop();
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _page == _slideCount - 1;
    return Scaffold(
      backgroundColor: MetalTheme.base,
      body: SizedBox.expand(
        child: Container(
          decoration: const BoxDecoration(
            gradient: MetalTheme.backgroundGradient,
          ),
          child: SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 16, 0),
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text(
                        '건너뛰기',
                        style: TextStyle(color: MetalTheme.textMuted),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView(
                    controller: _controller,
                    onPageChanged: (i) => setState(() => _page = i),
                    children: const [
                      _WelcomeSlide(),
                      _SupportedAppsSlide(),
                      _PermissionSlide(),
                      _NowPlayingSlide(),
                      _SavedListSlide(),
                    ],
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(_slideCount, (i) {
                    final active = i == _page;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: active ? 20 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: active
                            ? MetalTheme.steelBright
                            : MetalTheme.edgeHighlight,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    );
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                  child: MetalButton(
                    label: isLast ? '시작하기' : '다음',
                    onPressed: _next,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared frame every slide sits in — an icon/illustration up top, then a headline and a short
/// explanation, so each concrete slide only has to supply its own mockup widget and copy.
class _SlideScaffold extends StatelessWidget {
  const _SlideScaffold({
    required this.illustration,
    required this.title,
    required this.description,
    this.footer,
  });

  final Widget illustration;
  final String title;
  final String description;
  // An optional extra line below the description — currently just the last slide's link into
  // FaqPage, kept as a slot here rather than hardcoding it into one slide's layout in case a
  // later slide needs something similar.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(flex: 3, child: Center(child: illustration)),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: MetalTheme.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            description,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: MetalTheme.textSecondary,
              fontSize: 14,
              height: 1.5,
            ),
          ),
          if (footer != null) ...[const SizedBox(height: 14), footer!],
          const Expanded(flex: 2, child: SizedBox()),
        ],
      ),
    );
  }
}

class _WelcomeSlide extends StatelessWidget {
  const _WelcomeSlide();

  @override
  Widget build(BuildContext context) {
    return _SlideScaffold(
      illustration: const Icon(
        Icons.graphic_eq,
        size: 96,
        color: MetalTheme.steelBright,
      ),
      title: 'sing-along은\n노래 가사 검색 앱이에요',
      description:
          '지금 재생 중인 노래의 원어 가사, 한글 독음, 번역이\n'
          '있는 페이지를 자동으로 찾아서 보여드려요.',
    );
  }
}

class _SupportedAppsSlide extends StatelessWidget {
  const _SupportedAppsSlide();

  @override
  Widget build(BuildContext context) {
    return _SlideScaffold(
      illustration: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _AppChip(label: '유튜브\n뮤직'),
          SizedBox(width: 10),
          _AppChip(label: 'Spotify'),
          SizedBox(width: 10),
          _AppChip(label: '멜론'),
        ],
      ),
      title: '지원하는 음악 앱',
      description:
          '유튜브 뮤직, Spotify, 멜론에서 재생 중인 곡만\n'
          '인식할 수 있어요. 다른 앱은 아직 지원하지 않아요.\n\n'
          '그리고 일본 노래(J-POP)만 가사를 찾아드려요 —\n'
          '원곡, 커버곡, 라이브 음원 모두 인식 가능해요.',
    );
  }
}

class _AppChip extends StatelessWidget {
  const _AppChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 74,
      height: 74,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: MetalTheme.cardGradient,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MetalTheme.edgeHighlight, width: 0.6),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: MetalTheme.textPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _PermissionSlide extends StatelessWidget {
  const _PermissionSlide();

  @override
  Widget build(BuildContext context) {
    return _SlideScaffold(
      illustration: IgnorePointer(
        child: MetalCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            dense: true,
            leading: const Icon(
              Icons.error_outline,
              color: Colors.orangeAccent,
              size: 20,
            ),
            title: const Text(
              '알림 접근 권한',
              style: TextStyle(color: MetalTheme.textPrimary, fontSize: 14),
            ),
            subtitle: const Text(
              '재생 중인 곡 감지에 필요해요',
              style: TextStyle(color: MetalTheme.textSecondary, fontSize: 12),
            ),
            trailing: TextButton(
              onPressed: null,
              style: TextButton.styleFrom(
                foregroundColor: MetalTheme.steelBright,
                disabledForegroundColor: MetalTheme.steelBright,
              ),
              child: const Text('허용'),
            ),
          ),
        ),
      ),
      title: '알림 접근 권한이 필요해요',
      description: '재생 중인 곡 제목/아티스트를 알아내는 데 쓰여요.\n마이크는 전혀 사용하지 않아요.',
    );
  }
}

class _NowPlayingSlide extends StatelessWidget {
  const _NowPlayingSlide();

  @override
  Widget build(BuildContext context) {
    return _SlideScaffold(
      illustration: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MetalCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Row(
                    children: [
                      Icon(Icons.graphic_eq, size: 16, color: MetalTheme.steel),
                      SizedBox(width: 6),
                      Text(
                        '현재 재생 중',
                        style: TextStyle(
                          color: MetalTheme.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 8),
                  Text(
                    'アイドル',
                    style: TextStyle(
                      color: MetalTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    'YOASOBI',
                    style: TextStyle(
                      color: MetalTheme.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            MetalButton(
              icon: Icons.lyrics_outlined,
              label: '가사 보기',
              onPressed: () {},
            ),
          ],
        ),
      ),
      title: '자동으로 인식해요',
      description:
          '곡을 재생하면 홈 화면에 바로 뜨고, \'가사 보기\'를 누르면\n원문·독음·번역이 있는 페이지를 찾아서 보여드려요.',
    );
  }
}

class _SavedListSlide extends StatelessWidget {
  const _SavedListSlide();

  @override
  Widget build(BuildContext context) {
    return _SlideScaffold(
      illustration: IgnorePointer(
        child: MetalCard(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              ListTile(
                dense: true,
                title: Text(
                  'アイドル',
                  style: TextStyle(color: MetalTheme.textPrimary, fontSize: 14),
                ),
                subtitle: Text(
                  'YOASOBI',
                  style: TextStyle(
                    color: MetalTheme.textSecondary,
                    fontSize: 12,
                  ),
                ),
                trailing: Icon(Icons.chevron_right, color: MetalTheme.steel),
              ),
              Divider(height: 1, color: MetalTheme.edgeHighlight),
              ListTile(
                dense: true,
                title: Text(
                  '開幕宣言',
                  style: TextStyle(color: MetalTheme.textPrimary, fontSize: 14),
                ),
                subtitle: Text(
                  'ZUTOMAYO',
                  style: TextStyle(
                    color: MetalTheme.textSecondary,
                    fontSize: 12,
                  ),
                ),
                trailing: Icon(Icons.chevron_right, color: MetalTheme.steel),
              ),
            ],
          ),
        ),
      ),
      title: '본 적 있는 노래는\n다시 볼 수 있어요',
      description:
          '한 번 가사를 본 곡은 \'나의 가사 리스트\'에 남아요.\n'
          '목록에서 곡을 누르면 그 곡의 가사를 다시 볼 수 있어요.',
      footer: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(
            context,
          ).push(CupertinoPageRoute(builder: (context) => const FaqPage())),
          child: const Text(
            '신고·삭제 같은 다른 기능은 FAQ에서 확인하세요 →',
            style: TextStyle(color: MetalTheme.steelBright, fontSize: 13),
          ),
        ),
      ),
    );
  }
}
