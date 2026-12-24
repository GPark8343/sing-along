import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/platform/supported_music_apps.dart';
import '../../data/repositories/lyrics_page_repository.dart';
import '../../data/repositories/lyrics_report_service.dart';
import '../../data/repositories/report_category.dart';
import '../theme/metal_theme.dart';

/// Looks up (via Claude's web-search tool — see LyricsPageRepository) and shows a webpage that
/// already has a song's original lyrics, Korean reading, and Korean translation together, for
/// whichever song [title]/[artist] named at the moment this page was opened — a single lookup,
/// never re-run or re-targeted afterward even if a different song starts playing underneath
/// while this page stays open. Re-opening (a fresh "가사 보기" press) is the only way to look up
/// a different song.
///
/// [packageName] is the Android package of the app this song was detected playing in (null for
/// a saved-song reopen, which was already looked up once under this same check and shouldn't be
/// blocked retroactively) — when it's set and not one of [SupportedMusicApps], this skips the
/// search entirely (no LLM call, no network request of any kind) and shows an "unsupported app"
/// screen instead, naming the apps that do work.
class FullScreenLyricsPage extends StatefulWidget {
  const FullScreenLyricsPage({
    super.key,
    required this.lyricsPageRepository,
    required this.title,
    required this.artist,
    this.packageName,
  });

  final LyricsPageRepository lyricsPageRepository;
  final String title;
  final String artist;
  final String? packageName;

  @override
  State<FullScreenLyricsPage> createState() => _FullScreenLyricsPageState();
}

class _FullScreenLyricsPageState extends State<FullScreenLyricsPage> {
  bool _lookingUp = true;
  String? _webpageUrl;
  WebViewController? _webViewController;
  // The exact shared-cache key this result lives under — needed to report a problem with it
  // (see LyricsReportService) since it can differ from title/artist after cover/live-version
  // resolution.
  String? _cacheKey;

  final LyricsReportService _reportService = LyricsReportService();
  bool _reportSending = false;
  bool _reportSent = false;

  bool get _isAppSupported =>
      widget.packageName == null || SupportedMusicApps.isSupported(widget.packageName);

  @override
  void initState() {
    super.initState();
    if (_isAppSupported) {
      _lookup();
    } else {
      _lookingUp = false;
    }
  }

  // Same registrable domain as the page this screen was opened with — not just an exact host
  // match. Naver blog (and several other Korean sites) serve the desktop URL at "blog.naver.com"
  // but redirect a mobile WebView straight to "m.blog.naver.com" on load; an exact-host check
  // treats that as "a different site" and bounces the whole page out to the system browser
  // before anything ever renders. Comparing registrable domains instead keeps same-site
  // subdomain redirects inside the WebView while still sending genuinely different domains
  // (ads, trackers, unrelated links) out to the browser.
  bool _isSameSite(String? host, String? allowedHost) {
    if (host == null || allowedHost == null) return false;
    if (host == allowedHost) return true;
    return _registrableDomain(host) == _registrableDomain(allowedHost);
  }

  String _registrableDomain(String host) {
    final labels = host.split('.');
    if (labels.length <= 2) return host;
    final tld = labels.last;
    final second = labels[labels.length - 2];
    // ccTLD second-level domains (example.co.kr, example.ne.jp, ...) need 3 labels kept — 2
    // would collapse to the meaningless "co.kr" and wrongly match every ".co.kr" site.
    final keepThree = tld.length == 2 && second.length <= 3;
    final keep = keepThree ? 3 : 2;
    return labels.length <= keep ? host : labels.sublist(labels.length - keep).join('.');
  }

  Future<void> _lookup() async {
    final lookup = await widget.lyricsPageRepository.findLyricsPageUrl(
      title: widget.title,
      artist: widget.artist,
    );
    if (!mounted) return;
    unawaited(_checkAlreadyReported(lookup.cacheKey));
    final url = lookup.url;
    if (url == null) {
      setState(() {
        _lookingUp = false;
        _cacheKey = lookup.cacheKey;
      });
      return;
    }
    final allowedHost = Uri.tryParse(url)?.host;
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          final host = Uri.tryParse(request.url)?.host;
          if (host == null || _isSameSite(host, allowedHost)) {
            return NavigationDecision.navigate;
          }
          // A tap on a link/ad leading somewhere other than the lyrics site itself — opened in
          // the system browser instead of inside this webview, so this page can never silently
          // turn into an arbitrary third-party site (phishing, ads, ...) under the same
          // trusted-looking chrome.
          unawaited(launchUrl(Uri.parse(request.url), mode: LaunchMode.externalApplication));
          return NavigationDecision.prevent;
        },
        onPageFinished: (pageUrl) {
          if (Uri.tryParse(pageUrl)?.host.endsWith('namu.wiki') ?? false) {
            _scrollNamuWikiToLyrics(controller);
          }
        },
      ),
    );
    controller.loadRequest(Uri.parse(url));
    setState(() {
      _webpageUrl = url;
      _webViewController = controller;
      _cacheKey = lookup.cacheKey;
      _lookingUp = false;
    });
  }

  // Runs alongside the main lookup rather than blocking on it (a signed-in user's "did I
  // already report this" read shouldn't delay the page itself appearing) — flips _reportSent
  // on if it turns out this account already flagged this exact song, so reopening a
  // previously-reported page shows "신고 접수됨" right away instead of resetting to unreported.
  Future<void> _checkAlreadyReported(String cacheKey) async {
    final reported = await _reportService.hasReported(cacheKey);
    if (mounted && reported) setState(() => _reportSent = true);
  }

  // A namu.wiki page's own section-anchor elements ("[id^=\"s-\"]") are exactly the ones a
  // "#s-N" URL fragment jumps to — but which number is "가사" varies per page (some songs have
  // it as section 3, others section 4+ depending on how many sections precede it), so rather
  // than having the LLM guess a number from search snippets (unreliable — it guessed "영상"
  // once), this scans the *actual loaded page*'s heading anchors for the real one.
  static const _scrollToLyricsJs = '''
    (function() {
      var heads = document.querySelectorAll('[id^="s-"]');
      var found = null;
      for (var i = 0; i < heads.length; i++) {
        // The "s-N" anchor itself is just a bare number stub ("3.") — the actual heading
        // text ("가사") sits in its parent element alongside it.
        var t = (heads[i].parentElement
            ? (heads[i].parentElement.innerText || heads[i].parentElement.textContent || '')
            : '').trim();
        if (t.length < 20 && t.indexOf('가사') !== -1) { found = heads[i]; break; }
      }
      if (found) found.scrollIntoView({behavior: 'instant', block: 'start'});
    })();
  ''';

  void _scrollNamuWikiToLyrics(WebViewController controller) {
    controller.runJavaScript(_scrollToLyricsJs);
  }

  // Shown in place of the old free-text description field on both report dialogs below — a
  // reporter who wants to say more can just email it instead.
  static const _contactNotice = Text(
    '문의사항은 inging8343@gmail.com으로 보내주세요',
    style: TextStyle(color: MetalTheme.textMuted, fontSize: 13),
  );

  Future<void> _reportMissing() async {
    final cacheKey = _cacheKey;
    if (cacheKey == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MetalTheme.surfaceDark,
        title: const Text('가사를 못 찾았다고 신고할까요?', style: TextStyle(color: MetalTheme.textPrimary)),
        content: _contactNotice,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('신고'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _reportSending = true);
    final sent = await _reportService.report(
      title: widget.title,
      artist: widget.artist,
      cacheKey: cacheKey,
      category: ReportCategory.noLyrics,
    );
    if (!mounted) return;
    setState(() {
      _reportSending = false;
      _reportSent = sent;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(sent ? '신고가 접수되었습니다' : '신고 접수에 실패했어요. 다시 시도해 주세요'),
      ),
    );
  }

  static const _foundPageCategories = [
    ReportCategory.notFoundOnPage,
    ReportCategory.noLyrics,
    ReportCategory.wrongLyrics,
    ReportCategory.tooManyAds,
    ReportCategory.dislikeWebsite,
  ];

  // Reachable from every successfully-found page, so a confirmation (plus picking what's
  // actually wrong) guards against an accidental tap turning a genuinely good page into a
  // "needs admin attention" report.
  Future<void> _reportBadPage() async {
    final cacheKey = _cacheKey;
    final url = _webpageUrl;
    if (cacheKey == null || url == null) return;
    var selectedCategory = _foundPageCategories.first;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: MetalTheme.surfaceDark,
          title: const Text('이 페이지를 신고할까요?', style: TextStyle(color: MetalTheme.textPrimary)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '무엇이 문제인가요?',
                  style: TextStyle(color: MetalTheme.textSecondary, fontSize: 13),
                ),
                RadioGroup<ReportCategory>(
                  groupValue: selectedCategory,
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => selectedCategory = value);
                    }
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final category in _foundPageCategories)
                        RadioListTile<ReportCategory>(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            category.label,
                            style: const TextStyle(color: MetalTheme.textPrimary, fontSize: 14),
                          ),
                          value: category,
                          activeColor: MetalTheme.noLyricsAccent,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _contactNotice,
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('취소'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('신고'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _reportSending = true);
    final sent = await _reportService.report(
      title: widget.title,
      artist: widget.artist,
      cacheKey: cacheKey,
      url: url,
      category: selectedCategory,
    );
    if (!mounted) return;
    setState(() {
      _reportSending = false;
      _reportSent = sent;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(sent ? '신고가 접수되었습니다' : '신고 접수에 실패했어요. 다시 시도해 주세요'),
      ),
    );
  }

  String get _titleAndArtist =>
      widget.artist.isEmpty ? widget.title : '${widget.title} - ${widget.artist}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MetalTheme.base,
      appBar: AppBar(
        backgroundColor: MetalTheme.base,
        foregroundColor: MetalTheme.textPrimary,
        elevation: 0,
        // Taller than the default toolbar height, and the title allowed to wrap to 2 lines —
        // the default single-line + ellipsis was clipping most real title/artist combos instead
        // of just the rare extreme-length ones.
        toolbarHeight: 72,
        title: Text(
          _titleAndArtist,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, height: 1.25),
        ),
        actions: _webpageUrl != null
            ? [
                IconButton(
                  tooltip: _reportSent ? '신고 접수됨' : '이 페이지 신고하기',
                  onPressed: (_reportSending || _reportSent) ? null : _reportBadPage,
                  icon: Icon(
                    _reportSent ? Icons.check_circle_outline : Icons.flag_outlined,
                    color: _reportSent ? MetalTheme.textMuted : MetalTheme.textSecondary,
                  ),
                ),
              ]
            : null,
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: MetalTheme.backgroundGradient,
        ),
        child: SafeArea(
          top: false,
          child: !_isAppSupported
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.block_outlined,
                          size: 40,
                          color: MetalTheme.textMuted,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '지원하지 않는 앱이에요',
                          style: TextStyle(
                            color: MetalTheme.textSecondary,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '지금은 ${SupportedMusicApps.displayNames.join(', ')}에서만 '
                          '가사를 찾아드려요',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: MetalTheme.textMuted,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : _lookingUp
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: MetalTheme.textSecondary),
                      SizedBox(height: 16),
                      Text(
                        '가사 페이지 검색 중...',
                        style: TextStyle(color: MetalTheme.textSecondary),
                      ),
                    ],
                  ),
                )
              : _webpageUrl != null
              ? WebViewWidget(controller: _webViewController!)
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.music_off_outlined,
                          size: 40,
                          color: MetalTheme.textMuted,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '가사를 찾을 수 없음',
                          style: TextStyle(
                            color: MetalTheme.textSecondary,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          '원문/독음/번역이 함께 있는 페이지를 찾지 못했어요',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: MetalTheme.textMuted,
                            fontSize: 12.5,
                          ),
                        ),
                        const SizedBox(height: 24),
                        OutlinedButton.icon(
                          onPressed: (_reportSending || _reportSent)
                              ? null
                              : _reportMissing,
                          icon: _reportSending
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: MetalTheme.noLyricsAccent,
                                  ),
                                )
                              : Icon(
                                  _reportSent
                                      ? Icons.check_circle_outline
                                      : Icons.flag_outlined,
                                  size: 18,
                                  color: _reportSent
                                      ? MetalTheme.textMuted
                                      : MetalTheme.noLyricsAccent,
                                ),
                          label: Text(_reportSent ? '신고 접수됨' : '운영자에게 신고하기'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _reportSent
                                ? MetalTheme.textMuted
                                : MetalTheme.noLyricsAccent,
                            side: BorderSide(
                              color: _reportSent
                                  ? MetalTheme.textMuted
                                  : MetalTheme.noLyricsAccent.withValues(
                                      alpha: 0.6,
                                    ),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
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
