import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'app/auth/auth_gate.dart';
import 'app/lyrics/full_screen_lyrics_page.dart';
import 'app/lyrics/my_reports_page.dart';
import 'app/lyrics/saved_songs_list_page.dart';
import 'app/lyrics/song_tile.dart';
import 'app/onboarding/permission_screen.dart';
import 'app/theme/metal_theme.dart';
import 'core/config/google_auth_config.dart';
import 'core/platform/notification_bridge.dart';
import 'core/platform/supported_music_apps.dart';
import 'core/text/title_normalizer.dart';
import 'data/api/perplexity_lyrics_search_client.dart';
import 'data/hive/hive_bootstrap.dart';
import 'data/hive/models/recent_song_entry.dart';
import 'data/repositories/lyrics_page_repository.dart';
import 'data/repositories/shared_lyrics_cache.dart';
import 'song_detection/now_playing_model.dart';
import 'song_detection/now_playing_watcher.dart';

// Read from env.local.json via --dart-define-from-file — never a build-time constant checked
// into source. Empty when not supplied, which LyricsPageRepository/PerplexityLyricsSearchClient
// both treat as "feature unavailable" rather than erroring, so a build without this define
// still works, just without the webpage-lookup tier.
const String _perplexityApiKey = String.fromEnvironment('PERPLEXITY_API_KEY');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Reads android/app/google-services.json (committed — Firebase's own config file isn't a
  // secret the way an API key is; access is enforced through Firestore security rules, not by
  // hiding this), so no define/env plumbing needed the way the LLM provider keys get.
  await Firebase.initializeApp();
  // Must run exactly once, before any other GoogleSignIn call — see AuthGate/LoginPage. Skipped
  // entirely (leaving only email/password sign-in available) when the define isn't supplied, the
  // same "feature unavailable, not an error" convention as the Perplexity key above.
  if (googleWebClientId.isNotEmpty) {
    await GoogleSignIn.instance.initialize(serverClientId: googleWebClientId);
  }
  // Every screen shares the same background gradient, so this is set once globally rather than
  // per-page — otherwise the system nav bar defaults to its own light/gray chrome, which stands
  // out against this app's theme. Matched to the gradient's own bottom stop (not MetalTheme.base,
  // which is a touch lighter) so the nav bar doesn't read as a separate, whiter strip below it.
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      systemNavigationBarColor: MetalTheme.backgroundGradientBottom,
      // Dark icons — this is a light theme now, light icons on a light nav bar would be nearly
      // invisible.
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: MetalTheme.backgroundGradientBottom,
      // On Android 15+ (edge-to-edge enforced for apps targeting API 35+, which this one
      // does), the OS paints a translucent contrast scrim over the nav bar color by default —
      // without turning that off, our exact color gets washed out lighter than intended.
      systemNavigationBarContrastEnforced: false,
    ),
  );
  final boxes = await initHive();
  runApp(SingAlongApp(boxes: boxes));
}

class SingAlongApp extends StatelessWidget {
  const SingAlongApp({super.key, required this.boxes});

  final HiveBoxes boxes;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'sing-along',
      theme: MetalTheme.themeData(),
      home: AuthGate(boxes: boxes),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.boxes});

  final HiveBoxes boxes;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  PermissionStatus _permissionStatus = const PermissionStatus(
    notificationAccessGranted: false,
  );
  bool _signingOut = false;
  NowPlaying? _nowPlaying;
  late final NowPlayingWatcher _watcher;
  late final LyricsPageRepository _lyricsPageRepository = LyricsPageRepository(
    cacheBox: widget.boxes.lyricsPageUrls,
    searchClient: _perplexityApiKey.isEmpty
        ? null
        : PerplexityLyricsSearchClient(
            apiKey: _perplexityApiKey,
          ).findLyricsPageUrl,
    sharedCache: SharedLyricsCache(),
  );
  StreamSubscription<NowPlaying?>? _positionSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _watcher = NowPlayingWatcher();
    _positionSubscription = _watcher.positionStream.listen((event) {
      if (!mounted) return;
      setState(() => _nowPlaying = event);
    });
    _refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _positionSubscription?.cancel();
    super.dispose();
  }

  // The "최근 들은 곡" section on the home screen only ever shows this many — but the box
  // itself keeps far more (see _recentSongsStorageCap below) so the saved-songs search field
  // further down can still find something looked up a while ago, not just the last handful.
  static const int _recentSongsDisplayCount = 3;
  // A generous safety cap so the box doesn't grow forever over a long listening history — not
  // meant to be reached in normal use.
  static const int _recentSongsStorageCap = 500;

  // Only called from an explicit "가사 보기" open (current-song or a saved entry) — never just
  // because a song played in the background, so "최근 들은 곡" really means "곡을 열어본 적 있는
  // 곡", not every track the notification listener happened to see go by. Keyed by the same
  // cache key the lyrics box uses, so reopening a song updates its position in the list instead
  // of adding a duplicate. Only title/artist are duplicated here — the actual lyrics are looked
  // up fresh (via the LLM search) whenever the user opens one.
  Future<void> _recordRecentSong({
    required String title,
    required String artist,
  }) async {
    final key = TitleNormalizer.cacheKey(title, artist);
    await widget.boxes.recentSongs.put(
      key,
      RecentSongEntry(
        title: title,
        artist: artist,
        cacheKey: key,
        playedAt: DateTime.now(),
      ),
    );
    final box = widget.boxes.recentSongs;
    if (box.length > _recentSongsStorageCap) {
      final sortedKeys = box.keys.toList()
        ..sort((a, b) => box.get(b)!.playedAt.compareTo(box.get(a)!.playedAt));
      final staleKeys = sortedKeys.skip(_recentSongsStorageCap);
      await box.deleteAll(staleKeys);
    }
    if (mounted) {
      setState(
        () {},
      ); // recent-songs/search sections read straight from the box
    }
  }

  List<RecentSongEntry> _recentSongsSorted() {
    final entries = widget.boxes.recentSongs.values.toList()
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
    return entries;
  }

  // Removes both the recent-songs index entry and the lyrics-page URL cached under the same
  // key — a wrong/duplicate match (e.g. a cover mis-attributed to the wrong artist, saved as a
  // separate entry from the correct one) would otherwise sit in "저장된 곡" forever, since
  // nothing else ever prunes this box on its own.
  Future<void> _deleteSavedSong(RecentSongEntry entry) async {
    await widget.boxes.recentSongs.delete(entry.cacheKey);
    await widget.boxes.lyricsPageUrls.delete(entry.cacheKey);
    if (mounted) setState(() {});
  }

  // Opens the Claude-found lyrics webpage for a saved song — a one-shot lookup for this exact
  // title/artist (no watcher: this song may not even be what's currently playing, if anything
  // is), independent of whatever's live on the home screen's own "현재 재생 중" card.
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
      // No need to reset _signingOut on success — AuthGate swaps this whole page out for
      // LoginPage as soon as the sign-out above fires its authStateChanges event.
    } catch (_) {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Future<void> _openSavedLyrics(RecentSongEntry entry) async {
    await _recordRecentSong(title: entry.title, artist: entry.artist);
    if (!mounted) return;
    await Navigator.of(context).push(
      _fadeThroughRoute(
        FullScreenLyricsPage(
          lyricsPageRepository: _lyricsPageRepository,
          title: entry.title,
          artist: entry.artist,
        ),
      ),
    );
  }

  Future<void> _showLyricsForCurrentSong() async {
    final nowPlaying = _nowPlaying;
    if (nowPlaying == null) return;
    // Only record (and let FullScreenLyricsPage actually search) for a supported app — otherwise
    // this song lands in "나의 가사 리스트" despite never having had its lyrics looked up, and
    // reopening it from there later has no packageName to re-check against (a saved entry is
    // trusted as "already validated" — see FullScreenLyricsPage), silently bypassing the block.
    if (SupportedMusicApps.isSupported(nowPlaying.packageName)) {
      await _recordRecentSong(
        title: nowPlaying.title,
        artist: nowPlaying.artist ?? '',
      );
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      _fadeThroughRoute(
        FullScreenLyricsPage(
          lyricsPageRepository: _lyricsPageRepository,
          title: nowPlaying.title,
          artist: nowPlaying.artist ?? '',
          packageName: nowPlaying.packageName,
        ),
      ),
    );
  }

  // Opens the full saved-songs index (its own search field narrows it down — see
  // SavedSongsListPage) — shared by the "최근 들은 곡" header tap, since the home screen no
  // longer has its own separate search field/count button for this.
  void _openSavedSongsList() {
    Navigator.of(context).push(
      _fadeThroughRoute(
        SavedSongsListPage(
          songs: _recentSongsSorted(),
          onOpen: _openSavedLyrics,
          onDelete: _deleteSavedSong,
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Notification access is granted through a system Settings screen, not a runtime
      // dialog, so re-check status whenever the user comes back to the app.
      _refreshStatus();
    }
  }

  Future<void> _refreshStatus() async {
    final results = await Future.wait<dynamic>([
      PermissionStatus.current(),
      NotificationBridge.getCurrentMedia(),
    ]);
    if (!mounted) return;
    setState(() {
      _permissionStatus = results[0] as PermissionStatus;
      // Authoritative snapshot from the native side — including a stop that happened while
      // the app was backgrounded — so this must overwrite, not just fill a gap.
      _nowPlaying = results[1] as NowPlaying?;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Same 360dp-reference ratio pattern the lyrics pages use, applied to this screen's own
    // hardcoded chrome sizes (icons, the wordmark, section headers) so they scale with the
    // actual screen instead of staying fixed dp/pt numbers on every device.
    final screenWidth = MediaQuery.of(context).size.width;
    const titleRatio = 0.0611; // 22/360
    const sectionIconRatio = 0.05; // 18/360
    // Blocks the system back gesture/button too while signing out — there's nothing sensible
    // for it to do here except let the sign-out finish and land on LoginPage, same as every
    // other control on this screen during this window (see the AbsorbPointer below).
    return PopScope(
      canPop: !_signingOut,
      child: Scaffold(
        // Android 15+'s enforced edge-to-edge means the system nav bar is transparent and
        // whatever's actually laid out behind it shows through — without extendBody, Scaffold
        // reserves that strip for system UI and never paints its own body there at all, leaving
        // a plain white box (the window's base background) instead of this gradient.
        extendBody: true,
        appBar: AppBar(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.graphic_eq,
                size: screenWidth * titleRatio,
                color: MetalTheme.steelBright,
              ),
              const SizedBox(width: 8),
              // A flat title read plain against the same gradient every other screen already
              // has — a brushed-chrome shine across the letters (light -> bright -> light)
              // reads as a wordmark instead of a label, matching the rest of the metal look.
              ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  colors: [
                    MetalTheme.steelBright,
                    MetalTheme.textPrimary,
                    MetalTheme.steel,
                  ],
                  stops: [0.0, 0.55, 1.0],
                ).createShader(bounds),
                child: Text(
                  'sing-along',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: screenWidth * titleRatio,
                    letterSpacing: 1.4,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '로그아웃',
              icon: _signingOut
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: MetalTheme.textMuted,
                      ),
                    )
                  : const Icon(Icons.logout),
              onPressed: _signingOut ? null : _signOut,
            ),
          ],
        ),
        // StackFit.expand forces the gradient Container (Stack's one non-positioned child) to
        // size to the Stack's own full extent — the default StackFit.loose instead gives it only
        // a loose constraint, so it was still shrinking to match whatever the "현재 재생 중" card
        // and scroll content added up to; a short song title (shorter card) or a short saved-songs
        // list meant that total fell short of the screen, leaving the gap below it showing the
        // Scaffold's own flat backgroundColor instead of the gradient. SizedBox.expand still
        // matters too, so the Stack itself is asked to be the full body size in the first place.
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
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PermissionOnboarding(
                          status: _permissionStatus,
                          onRequestNotificationAccess: () async {
                            await NotificationBridge.openNotificationListenerSettings();
                          },
                        ),
                        // Tighter when the permission section above is already collapsed to its
                        // compact granted-row form (the common case) than when it's still showing full
                        // cards.
                        SizedBox(
                          height: _permissionStatus.allGranted ? 12 : 24,
                        ),
                        MetalCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.graphic_eq,
                                    size: screenWidth * sectionIconRatio,
                                    color: MetalTheme.steel,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '현재 재생 중',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(letterSpacing: 0.3),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              if (_nowPlaying == null)
                                const Text(
                                  '감지된 곡이 없습니다 — 다른 앱에서 음악을 재생해보세요',
                                  style: TextStyle(
                                    color: MetalTheme.textSecondary,
                                  ),
                                )
                              else if (!SupportedMusicApps.isSupported(
                                _nowPlaying!.packageName,
                              ))
                                Text(
                                  '지원하지 않는 앱에서 재생 중이에요 — '
                                  '${SupportedMusicApps.displayNames.join(', ')}만 지원해요',
                                  style: const TextStyle(
                                    color: MetalTheme.textSecondary,
                                  ),
                                )
                              else ...[
                                Text(
                                  _nowPlaying!.title,
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  _nowPlaying!.artist ?? '',
                                  style: const TextStyle(
                                    color: MetalTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        if (_nowPlaying != null &&
                            SupportedMusicApps.isSupported(
                              _nowPlaying!.packageName,
                            ))
                          MetalButton(
                            icon: Icons.lyrics_outlined,
                            label: '가사 보기',
                            onPressed: _showLyricsForCurrentSong,
                          ),
                        const SizedBox(height: 20),
                        ..._buildRecentSongsSection(context),
                        const SizedBox(height: 24),
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => Navigator.of(
                            context,
                          ).push(_fadeThroughRoute(const MyReportsPage())),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.flag_outlined,
                                  color: MetalTheme.textMuted,
                                  size: 18,
                                ),
                                SizedBox(width: 8),
                                Text(
                                  '내가 신고한 목록',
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
                      ],
                    ),
                  ),
                ),
              ),
              // Blocks every control on the screen below it (not just the logout button itself)
              // while signing out — whatever the user does here, it should just resolve to
              // AuthGate swapping this page for LoginPage once the sign-out finishes, not let a
              // stray tap on something else race against that.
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

  // Hidden entirely until there's at least one song to show — an empty "최근 들은 곡" card on
  // first run would just be clutter with nothing useful in it. The header itself opens the full
  // saved-songs index (see SavedSongsListPage, which has its own search field) — this used to
  // be a separate "총 N곡 저장됨" button below a now-removed home-screen search field; folded in
  // here instead since that was the only other way to reach the full list.
  List<Widget> _buildRecentSongsSection(BuildContext context) {
    final recent = _recentSongsSorted().take(_recentSongsDisplayCount).toList();
    if (recent.isEmpty) return const [];
    // Same 360dp-reference ratio pattern as the rest of this screen — every size here scales
    // with the actual screen width instead of staying a fixed dp/pt number on every device.
    final screenWidth = MediaQuery.of(context).size.width;
    const sectionGapRatio = 0.0667; // 24/360
    const headerIconGapRatio = 0.0222; // 8/360
    const headerIconRatio = 0.05; // 18/360
    // Wider than the icon/text gap above it — this is the gap between the tappable header and
    // the card of tiles below, which reads as a tighter visual grouping than the open space
    // above the header the smaller ratio would give it.
    const headerCardGapRatio = 0.0444; // 16/360
    const tileIconRatio = 0.0667; // 24/360
    const titleFontRatio = 0.0444; // 16/360
    const subtitleFontRatio = 0.0389; // 14/360
    return [
      SizedBox(height: screenWidth * sectionGapRatio),
      InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: _openSavedSongsList,
        child: Row(
          children: [
            Icon(
              Icons.history,
              size: screenWidth * headerIconRatio,
              color: MetalTheme.steel,
            ),
            SizedBox(width: screenWidth * headerIconGapRatio),
            Text(
              '나의 가사 리스트',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(letterSpacing: 0.3),
            ),
            const Spacer(),
            Icon(
              Icons.chevron_right,
              size: screenWidth * headerIconRatio,
              color: MetalTheme.steel,
            ),
          ],
        ),
      ),
      SizedBox(height: screenWidth * headerCardGapRatio),
      MetalCard(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in recent)
              SongTile(
                key: ValueKey(entry.cacheKey),
                entry: entry,
                titleFontSize: screenWidth * titleFontRatio,
                subtitleFontSize: screenWidth * subtitleFontRatio,
                trailingIconSize: screenWidth * tileIconRatio,
                onTap: () => _openSavedLyrics(entry),
              ),
          ],
        ),
      ),
    ];
  }
}

// A gentle cross-fade + scale instead of the default MaterialPageRoute slide-from-right.
PageRoute<T> _fadeThroughRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}
