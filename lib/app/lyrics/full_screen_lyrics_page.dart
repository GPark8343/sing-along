import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../data/repositories/lyrics_page_repository.dart';
import '../../data/repositories/lyrics_report_service.dart';
import '../../song_detection/now_playing_model.dart';
import '../../song_detection/now_playing_watcher.dart';
import '../theme/metal_theme.dart';

/// Looks up (via Claude's web-search tool — see LyricsPageRepository) and shows a webpage that
/// already has a song's original lyrics, Korean reading, and Korean translation together.
/// Two ways to open it: for whatever's currently playing ([watcher] supplied — follows track
/// changes live, same as the song keeps changing underneath), or for one specific saved song
/// ([watcher] omitted — a one-shot lookup for [title]/[artist] that never changes afterward).
class FullScreenLyricsPage extends StatefulWidget {
  const FullScreenLyricsPage({
    super.key,
    required this.lyricsPageRepository,
    required this.title,
    required this.artist,
    this.watcher,
  });

  final LyricsPageRepository lyricsPageRepository;
  final String title;
  final String artist;
  final NowPlayingWatcher? watcher;

  @override
  State<FullScreenLyricsPage> createState() => _FullScreenLyricsPageState();
}

class _FullScreenLyricsPageState extends State<FullScreenLyricsPage> {
  late String _title = widget.title;
  late String _artist = widget.artist;
  String? _currentTrackKey;
  StreamSubscription<NowPlaying?>? _trackChangeSub;

  bool _lookingUp = true;
  String? _webpageUrl;
  WebViewController? _webViewController;
  // The exact shared-cache key this result lives under — needed to report a problem with it
  // (see LyricsReportService) since it can differ from title/artist after cover/live-version
  // resolution.
  String? _cacheKey;
  // Guards against a slower lookup for a *previous* song landing after a newer track change
  // already started a different one — compared when a lookup resolves, same spirit as the
  // trackKey staleness checks elsewhere in this app.
  Object? _lookupToken;

  final LyricsReportService _reportService = LyricsReportService();
  bool _reportSending = false;
  bool _reportSent = false;

  @override
  void initState() {
    super.initState();
    _lookup();
    final watcher = widget.watcher;
    if (watcher != null) {
      _trackChangeSub = watcher.trackChanges.listen(_onTrackChanged);
    }
  }

  @override
  void dispose() {
    _trackChangeSub?.cancel();
    super.dispose();
  }

  void _onTrackChanged(NowPlaying? nowPlaying) {
    if (nowPlaying == null || nowPlaying.trackKey == _currentTrackKey) return;
    _currentTrackKey = nowPlaying.trackKey;
    setState(() {
      _title = nowPlaying.title;
      _artist = nowPlaying.artist ?? '';
    });
    _lookup();
  }

  Future<void> _lookup() async {
    final token = Object();
    _lookupToken = token;
    setState(() {
      _lookingUp = true;
      _webpageUrl = null;
      _webViewController = null;
      _cacheKey = null;
      _reportSending = false;
      _reportSent = false;
    });
    final lookup = await widget.lyricsPageRepository.findLyricsPageUrl(
      title: _title,
      artist: _artist,
    );
    if (!mounted || _lookupToken != token) return;
    final url = lookup.url;
    if (url == null) {
      setState(() {
        _lookingUp = false;
        _cacheKey = lookup.cacheKey;
      });
      return;
    }
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    controller.setNavigationDelegate(
      NavigationDelegate(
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

  Future<void> _reportMissing() async {
    final cacheKey = _cacheKey;
    if (cacheKey == null) return;
    setState(() => _reportSending = true);
    final sent = await _reportService.report(
      title: _title,
      artist: _artist,
      cacheKey: cacheKey,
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

  // Reachable from every successfully-found page, so a confirmation guards against an
  // accidental tap turning a genuinely good page into a "needs admin attention" report.
  Future<void> _reportBadPage() async {
    final cacheKey = _cacheKey;
    final url = _webpageUrl;
    if (cacheKey == null || url == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MetalTheme.surfaceDark,
        title: const Text('이 페이지를 신고할까요?', style: TextStyle(color: Colors.white)),
        content: const Text(
          '가사가 없거나 내용이 별로인 페이지라고 운영자에게 알립니다.',
          style: TextStyle(color: MetalTheme.textSecondary),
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
    );
    if (confirmed != true || !mounted) return;
    setState(() => _reportSending = true);
    final sent = await _reportService.report(
      title: _title,
      artist: _artist,
      cacheKey: cacheKey,
      url: url,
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

  String get _titleAndArtist => _artist.isEmpty ? _title : '$_title - $_artist';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MetalTheme.base,
      appBar: AppBar(
        backgroundColor: MetalTheme.base,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(_titleAndArtist, overflow: TextOverflow.ellipsis),
        actions: _webpageUrl != null
            ? [
                IconButton(
                  tooltip: _reportSent ? '신고 접수됨' : '이 페이지 신고하기',
                  onPressed: (_reportSending || _reportSent) ? null : _reportBadPage,
                  icon: Icon(
                    _reportSent ? Icons.check_circle_outline : Icons.flag_outlined,
                    color: _reportSent ? Colors.white24 : Colors.white70,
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
          child: _lookingUp
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Colors.white54),
                      SizedBox(height: 16),
                      Text(
                        '가사 페이지 검색 중...',
                        style: TextStyle(color: Colors.white54),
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
                                  ? Colors.white24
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
