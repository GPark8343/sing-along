import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/lyrics/full_screen_lyrics_page.dart';
import 'app/lyrics/saved_songs_list_page.dart';
import 'app/onboarding/permission_screen.dart';
import 'app/settings/translation_settings_page.dart';
import 'app/theme/metal_theme.dart';
import 'core/platform/notification_bridge.dart';
import 'core/text/title_normalizer.dart';
import 'data/api/perplexity_lyrics_search_client.dart';
import 'data/hive/hive_bootstrap.dart';
import 'data/hive/models/recent_song_entry.dart';
import 'data/repositories/lyrics_page_repository.dart';
import 'data/repositories/lyrics_repository.dart';
import 'data/repositories/shared_lyrics_cache.dart';
import 'song_detection/now_playing_model.dart';
import 'song_detection/now_playing_watcher.dart';

// Read from env.local.json via --dart-define-from-file — never a build-time constant checked
// into source. Empty when not supplied, which LyricsPageRepository/PerplexityLyricsSearchClient
// both treat as "feature unavailable" rather than erroring, so a build without this define
// still works, just without the webpage-lookup tier.
const String _perplexityApiKey = String.fromEnvironment('PERPLEXITY_API_KEY');

// Distinguishes the "full" build (Play Store default — ships the optional DeepL-key settings
// screen) from a "lite" build produced with `--dart-define=ENABLE_CUSTOM_TRANSLATION_KEY=false`,
// which hides that entry point entirely and leaves every install on the always-free on-device
// ML Kit tier — see LyricsRepository._buildResult for how the two tiers are chosen at runtime.
const bool _enableCustomTranslationKey =
    bool.fromEnvironment('ENABLE_CUSTOM_TRANSLATION_KEY', defaultValue: true);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Reads android/app/google-services.json (committed — Firebase's own config file isn't a
  // secret the way an API key is; access is enforced through Firestore security rules, not by
  // hiding this), so no define/env plumbing needed the way the LLM provider keys get.
  await Firebase.initializeApp();
  // Every screen shares the same MetalTheme.base background, so this is set once globally
  // rather than per-page — otherwise the system nav bar defaults to its own light/gray chrome,
  // which stands out against this app's dark theme.
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      systemNavigationBarColor: MetalTheme.base,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: MetalTheme.base,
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
      home: HomePage(boxes: boxes),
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
  // Starts true since the app is always launched into the foreground; kept in sync with
  // AppLifecycleState.resumed (a Navigator push within this same app, like the full-screen
  // lyrics page, never changes this — only actually leaving the app does).
  bool _isAppVisible = true;
  // trackKey the currently-held lyrics actually correspond to — lets a catch-up fetch tell
  // whether it's already up to date with what's playing before firing.
  String? _fetchedTrackKey;
  NowPlaying? _nowPlaying;
  late final NowPlayingWatcher _watcher;
  late final LyricsRepository _lyricsRepository = LyricsRepository(
    cacheBox: widget.boxes.lyrics,
  );
  late final LyricsPageRepository _lyricsPageRepository = LyricsPageRepository(
    cacheBox: widget.boxes.lyricsPageUrls,
    searchClient: _perplexityApiKey.isEmpty
        ? null
        : PerplexityLyricsSearchClient(apiKey: _perplexityApiKey).findLyricsPageUrl,
    sharedCache: SharedLyricsCache(),
  );
  StreamSubscription<NowPlaying?>? _positionSubscription;
  StreamSubscription<NowPlaying?>? _trackChangeSubscription;
  String _lyricsStatus = '';
  Timer? _stopDebounceTimer;
  // Some apps settle on a track's real title in stages — a short/partial string first, then
  // the full one a moment later (e.g. "Usseewa" then "うっせぇわ - Usseewa") — each of which is
  // a genuinely different trackKey (title alone, see NowPlaying.trackKey), so without this a
  // single song play was fetching AND caching twice under two different keys, leaving two
  // separate "최근 들은 곡" entries for what's really one song. Debouncing here waits for the
  // title to stop changing before committing to a fetch, the same way _fetchLyricsFor already
  // waits out a blank-artist transition below — this just generalizes that to titles too.
  Timer? _trackChangeDebounceTimer;
  // trackKey of the most recently requested lyrics fetch — lets a fetch that's still running
  // when a newer track change starts recognize it's now stale once it finally completes.
  String? _latestRequestedTrackKey;
  final TextEditingController _songSearchController = TextEditingController();
  final FocusNode _songSearchFocusNode = FocusNode();
  final GlobalKey _songSearchFieldKey = GlobalKey();
  String _songSearchQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _watcher = NowPlayingWatcher();
    _positionSubscription = _watcher.positionStream.listen((event) {
      if (!mounted) return;
      setState(() => _nowPlaying = event);
    });
    _trackChangeSubscription = _watcher.trackChanges.listen(_onTrackChanged);
    _refreshStatus();
    // The keyboard covers the bottom of the screen when the search field is focused, hiding
    // the results list right below it. Two things fix that together: collapsing the "현재 재생
    // 중" card and "가사 보기" button (below) frees up most of the space the keyboard would
    // otherwise eat into, and scrolling the field to the top of the viewport (instead of the
    // default "just barely visible" alignment) uses whatever room is left as efficiently as
    // possible. Note: whether the card/button actually collapse is driven by keyboard
    // visibility (MediaQuery.viewInsets.bottom in build()), not by focus — dismissing the
    // keyboard via the system back button/gesture hides the IME without clearing Flutter's
    // FocusNode.hasFocus, so a focus-driven collapse would get stuck collapsed forever with no
    // way to trigger it back open.
    _songSearchFocusNode.addListener(() {
      if (!_songSearchFocusNode.hasFocus) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final fieldContext = _songSearchFieldKey.currentContext;
        if (fieldContext == null) return;
        Scrollable.ensureVisible(
          fieldContext,
          alignment: 0.0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _positionSubscription?.cancel();
    _trackChangeSubscription?.cancel();
    _stopDebounceTimer?.cancel();
    _trackChangeDebounceTimer?.cancel();
    _songSearchController.dispose();
    _songSearchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _onTrackChanged(NowPlaying? nowPlaying) async {
    if (nowPlaying == null) {
      // A brief "nothing playing" blip — some apps momentarily clear their MediaSession
      // metadata while the user is seeking, which reads identically to "playback stopped" —
      // shouldn't be treated the same as it actually stopping. Wait a beat for a real track
      // to reappear before wiping lyrics state; if it does, this timer gets cancelled below.
      _stopDebounceTimer?.cancel();
      _stopDebounceTimer = Timer(const Duration(milliseconds: 400), () {
        _latestRequestedTrackKey = null;
        if (!mounted) return;
        setState(() => _lyricsStatus = '');
      });
      return;
    }
    _stopDebounceTimer?.cancel();
    // The app isn't visible right now — there's nobody to show a fetch to, so skip the API
    // calls and Hive cache write entirely rather than quietly accumulating data for songs the
    // user never actually looked at. Whatever's playing when the app becomes visible again
    // gets caught up then (see _catchUpLyricsIfNeeded), so nothing is permanently missed.
    if (!_isAppVisible) return;
    // Some apps' MediaSession metadata briefly glitches mid-playback (a position that jumps to
    // equal the duration, a transient blank state) — that resets trackChanges' own dedup (see
    // NowPlaying.trackKey), so the exact same, already-resolved song can fire *another* "track
    // changed" event. Nothing to resend here (no overlay to keep in sync) — just skip re-fetching.
    if (nowPlaying.trackKey == _fetchedTrackKey) return;
    // Wait out any further title changes before actually fetching — see
    // _trackChangeDebounceTimer's own comment for why a single song can otherwise trigger this
    // twice. Reads _nowPlaying (kept fresh by the position stream, independent of this trackKey
    // check) at fire time rather than the possibly-stale `nowPlaying` captured here, so a title
    // that settles within the debounce window is picked up automatically.
    final requestedTrackKey = nowPlaying.trackKey;
    _trackChangeDebounceTimer?.cancel();
    _trackChangeDebounceTimer = Timer(const Duration(milliseconds: 500), () {
      if (!_isAppVisible) return; // app got backgrounded while this was waiting
      final latest = _nowPlaying;
      if (latest == null || latest.trackKey != requestedTrackKey) {
        return; // superseded by yet another title change before this one settled
      }
      if (latest.trackKey == _fetchedTrackKey) return; // resolved in the meantime
      _fetchLyricsFor(latest);
    });
  }

  Future<void> _fetchLyricsFor(NowPlaying nowPlaying) async {
    if (nowPlaying.artist == null || nowPlaying.artist!.trim().isEmpty) {
      // Some apps report the title a beat before the artist tag finishes populating — fetching
      // (and caching!) immediately on a blank artist creates a second, wrongly-keyed cache
      // entry for what's really the same song once the artist does arrive a moment later, and
      // that stray entry's own search (with nothing to narrow it down) is far more likely to
      // land on a completely different, unrelated "same title" song. A short wait lets a
      // same-track update with the real artist attached replace this one before anything is
      // fetched or written to the cache at all.
      await Future.delayed(const Duration(milliseconds: 600));
      final latest = _nowPlaying;
      if (latest != null &&
          latest.trackKey == nowPlaying.trackKey &&
          latest.artist != null &&
          latest.artist!.trim().isNotEmpty) {
        nowPlaying = latest;
      }
    }
    if (mounted) setState(() => _lyricsStatus = '가사 검색 중...');
    // Marks this as the current track for as long as its fetch is running — if the song
    // changes again before it finishes (a fast skip, or several in a row), whichever fetch
    // completes will check this before doing anything, so a slower/earlier one that resolves
    // after a newer one has already landed can recognize it's stale instead of overwriting
    // the now-current song's status with the one that used to be playing.
    final requestedTrackKey = nowPlaying.trackKey;
    _latestRequestedTrackKey = requestedTrackKey;
    final result = await _lyricsRepository.getLyrics(
      title: nowPlaying.title,
      artist: nowPlaying.artist ?? '',
      durationSeconds: nowPlaying.durationMs > 0
          ? (nowPlaying.durationMs / 1000).round()
          : null,
    );
    if (_latestRequestedTrackKey != requestedTrackKey) {
      return; // superseded — drop this result
    }
    _fetchedTrackKey = requestedTrackKey;
    if (mounted) setState(() => _lyricsStatus = _statusFor(result));
    if (result.found) await _recordRecentSong(nowPlaying);
  }

  // Called whenever the app just became visible — if track changes were being skipped while
  // it wasn't, this fetches for whatever's actually playing right now instead of waiting for
  // the *next* track change (which might be minutes away, or never, if the same song keeps
  // playing).
  Future<void> _catchUpLyricsIfNeeded() async {
    final current = _nowPlaying;
    if (current == null || current.trackKey == _fetchedTrackKey) return;
    await _fetchLyricsFor(current);
  }

  // The "최근 들은 곡" section on the home screen only ever shows this many — but the box
  // itself keeps far more (see _recentSongsStorageCap below) so the saved-songs search field
  // further down can still find something looked up a while ago, not just the last handful.
  static const int _recentSongsDisplayCount = 3;
  // A generous safety cap so the box doesn't grow forever over a long listening history — not
  // meant to be reached in normal use.
  static const int _recentSongsStorageCap = 500;

  // Keyed by the same cache key the lyrics box uses, so replaying a song updates its position
  // in the list instead of adding a duplicate. Only title/artist are duplicated here — the
  // actual lyrics are looked up fresh (via Claude) whenever the user opens one.
  Future<void> _recordRecentSong(NowPlaying nowPlaying) async {
    final key = TitleNormalizer.cacheKey(
      nowPlaying.title,
      nowPlaying.artist ?? '',
    );
    await widget.boxes.recentSongs.put(
      key,
      RecentSongEntry(
        title: nowPlaying.title,
        artist: nowPlaying.artist ?? '',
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

  // Removes both the recent-songs index entry and the lyrics cached under the same key — a
  // wrong/duplicate match (e.g. a cover mis-attributed to the wrong artist, saved as a
  // separate entry from the correct one) would otherwise sit in "저장된 곡" forever, since
  // nothing else ever prunes this box on its own.
  Future<void> _deleteSavedSong(RecentSongEntry entry) async {
    await widget.boxes.recentSongs.delete(entry.cacheKey);
    await widget.boxes.lyrics.delete(entry.cacheKey);
    if (mounted) setState(() {});
  }

  // Case-insensitive substring match on title (and artist, so searching "novelbright" finds
  // their songs too even if the query doesn't match any title) — across every song this device
  // has ever played, not just the "최근 들은 곡" shortlist.
  List<RecentSongEntry> _searchRecentSongs(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    return _recentSongsSorted()
        .where(
          (entry) =>
              entry.title.toLowerCase().contains(needle) ||
              entry.artist.toLowerCase().contains(needle),
        )
        .toList();
  }

  // Opens the Claude-found lyrics webpage for a saved song — a one-shot lookup for this exact
  // title/artist (no watcher: this song may not even be what's currently playing, if anything
  // is), independent of whatever's live on the home screen's own "현재 재생 중" card.
  Future<void> _openSavedLyrics(RecentSongEntry entry) async {
    _songSearchFocusNode.unfocus();
    await Navigator.of(context).push(
      _fadeThroughRoute(
        FullScreenLyricsPage(
          lyricsPageRepository: _lyricsPageRepository,
          title: entry.title,
          artist: entry.artist,
        ),
      ),
    );
    _songSearchFocusNode.unfocus();
  }

  Future<void> _showLyricsForCurrentSong() async {
    final nowPlaying = _nowPlaying;
    if (nowPlaying == null) return;
    _songSearchFocusNode.unfocus();
    await Navigator.of(context).push(
      _fadeThroughRoute(
        FullScreenLyricsPage(
          lyricsPageRepository: _lyricsPageRepository,
          title: nowPlaying.title,
          artist: nowPlaying.artist ?? '',
          watcher: _watcher,
        ),
      ),
    );
    _songSearchFocusNode.unfocus();
  }

  String _statusFor(LyricsResult result) {
    final cacheSuffix = result.fromCache ? ' (저장됨)' : '';
    if (!result.found) return '가사를 찾을 수 없음$cacheSuffix';
    final hasPhonetic = result.lines.any((line) => line.phonetic != null);
    final hasTranslation = result.lines.any((line) => line.translation != null);
    final tiers = [if (hasPhonetic) '독음', if (hasTranslation) '번역'];
    final tierLabel = tiers.isEmpty ? '원문만' : tiers.join(' · ');
    return '가사 로드됨 · $tierLabel$cacheSuffix';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasVisible = _isAppVisible;
    _isAppVisible = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) {
      // Notification access is granted through a system Settings screen, not a runtime
      // dialog, so re-check status whenever the user comes back to the app.
      _refreshStatus();
      if (!wasVisible) _catchUpLyricsIfNeeded();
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
    const statusTextRatio = 0.0333; // 12/360
    // Driven by actual keyboard visibility rather than the search field's focus state — the
    // system back button/gesture hides the IME without clearing Flutter's focus, so a
    // focus-driven flag would get stuck collapsed with no way to bring the card/button back.
    final keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    return Scaffold(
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
          if (_enableCustomTranslationKey)
            IconButton(
              icon: const Icon(Icons.translate, color: MetalTheme.steel),
              tooltip: '번역 설정',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const TranslationSettingsPage()),
              ),
            ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: MetalTheme.backgroundGradient,
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            // Extra bottom padding matching the keyboard's height, so there's always enough
            // scroll room to bring the search field (and the results just below it) above the
            // keyboard — without this, a short results list can't be scrolled far enough
            // because the content simply runs out before the field reaches the top.
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              16 + MediaQuery.of(context).viewInsets.bottom,
            ),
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
                SizedBox(height: _permissionStatus.allGranted ? 12 : 24),
                // Collapsed while the search field is focused — the keyboard eats roughly half
                // the screen at that point, and this is by far the biggest reclaimable chunk of
                // space, leaving much more room for the results list to actually show above it.
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: keyboardOpen
                      ? const SizedBox(width: double.infinity)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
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
                                  else ...[
                                    Text(
                                      _nowPlaying!.title,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    Text(
                                      _nowPlaying!.artist ?? '',
                                      style: const TextStyle(
                                        color: MetalTheme.textSecondary,
                                      ),
                                    ),
                                    Text(
                                      '${(_nowPlaying!.positionMs / 1000).toStringAsFixed(0)}s / '
                                      '${(_nowPlaying!.durationMs / 1000).toStringAsFixed(0)}s',
                                      style: const TextStyle(
                                        color: MetalTheme.textMuted,
                                      ),
                                    ),
                                    if (_lyricsStatus.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        _lyricsStatus,
                                        style: TextStyle(
                                          color: MetalTheme.steelBright,
                                          fontSize:
                                              screenWidth * statusTextRatio,
                                        ),
                                      ),
                                    ],
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 24),
                            if (_nowPlaying != null)
                              MetalButton(
                                icon: Icons.lyrics_outlined,
                                label: '가사 보기',
                                onPressed: _showLyricsForCurrentSong,
                              ),
                            const SizedBox(height: 20),
                          ],
                        ),
                ),
                const SizedBox(height: 12),
                _buildSongSearchField(context),
                const SizedBox(height: 10),
                Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: widget.boxes.recentSongs.isEmpty
                        ? null
                        : () => Navigator.of(context).push(
                            _fadeThroughRoute(
                              SavedSongsListPage(
                                songs: _recentSongsSorted(),
                                onOpen: _openSavedLyrics,
                                onDelete: _deleteSavedSong,
                              ),
                            ),
                          ),
                    // At least a 48dp-tall tap target (Android's own minimum touch target
                    // guideline) — the plain underlined text this replaced measured barely
                    // more than the text glyphs themselves, too small and fiddly to tap
                    // reliably.
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 4,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: MetalTheme.edgeHighlight,
                          width: 0.6,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.library_music_outlined,
                            color: MetalTheme.steel,
                            size: screenWidth * sectionIconRatio,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '총 ${widget.boxes.recentSongs.length}곡 저장됨',
                              style: TextStyle(
                                color: MetalTheme.textSecondary,
                                fontSize: screenWidth * statusTextRatio * 1.15,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            color: MetalTheme.steel,
                            size: screenWidth * sectionIconRatio,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_songSearchQuery.trim().isNotEmpty)
                  ..._buildSearchResultsSection(context)
                else
                  ..._buildRecentSongsSection(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Hidden entirely until there's at least one song to show — an empty "최근 들은 곡" card on
  // first run would just be clutter with nothing useful in it.
  List<Widget> _buildRecentSongsSection(BuildContext context) {
    final recent = _recentSongsSorted().take(_recentSongsDisplayCount).toList();
    if (recent.isEmpty) return const [];
    return [
      const SizedBox(height: 24),
      Row(
        children: [
          Icon(
            Icons.history,
            size: MediaQuery.of(context).size.width * 0.05,
            color: MetalTheme.steel,
          ),
          const SizedBox(width: 8),
          Text(
            '최근 들은 곡',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(letterSpacing: 0.3),
          ),
        ],
      ),
      const SizedBox(height: 8),
      MetalCard(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in recent)
              ListTile(
                title: Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: entry.artist.isEmpty
                    ? null
                    : Text(
                        entry.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: MetalTheme.textSecondary),
                      ),
                trailing: const Icon(
                  Icons.chevron_right,
                  color: MetalTheme.steel,
                ),
                onTap: () => _openSavedLyrics(entry),
              ),
          ],
        ),
      ),
    ];
  }

  Widget _buildSongSearchField(BuildContext context) {
    // Same 360dp-reference ratio pattern the rest of this screen uses (icons, wordmark,
    // section headers), applied here so the search field's text and icons scale with the
    // actual screen instead of staying fixed dp/pt sizes on every device.
    final screenWidth = MediaQuery.of(context).size.width;
    const textRatio = 0.0444; // 16/360
    const iconRatio = 0.05; // 18/360
    return TextField(
      key: _songSearchFieldKey,
      controller: _songSearchController,
      focusNode: _songSearchFocusNode,
      onChanged: (value) => setState(() => _songSearchQuery = value),
      style: TextStyle(color: Colors.white, fontSize: screenWidth * textRatio),
      decoration: InputDecoration(
        hintText: '곡 제목이나 가수로 저장된 가사 검색',
        hintStyle: TextStyle(
          color: MetalTheme.textMuted,
          fontSize: screenWidth * textRatio,
        ),
        // The close button takes over this left slot whenever the keyboard is up, not just
        // once there's text — otherwise a tap that focuses the field but hasn't typed
        // anything yet leaves no way to back out short of the system back button/gesture,
        // which the keyboard can make awkward to reach depending on the device's navigation
        // mode. Driven by keyboard visibility rather than the field's own focus state for the
        // same reason the card-collapse above is: the system back button/gesture can hide the
        // IME without clearing Flutter's focus, which would otherwise leave this stuck
        // visible forever.
        prefixIcon:
            (_songSearchQuery.isEmpty &&
                MediaQuery.of(context).viewInsets.bottom == 0)
            ? Icon(
                Icons.search,
                color: MetalTheme.steel,
                size: screenWidth * iconRatio,
              )
            : IconButton(
                icon: Icon(
                  Icons.close,
                  color: MetalTheme.textMuted,
                  size: screenWidth * iconRatio,
                ),
                onPressed: () {
                  _songSearchController.clear();
                  _songSearchFocusNode.unfocus();
                  setState(() => _songSearchQuery = '');
                },
              ),
        filled: true,
        fillColor: MetalTheme.surfaceDark,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: MetalTheme.edgeHighlight),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: MetalTheme.edgeHighlight),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: MetalTheme.steelBright),
        ),
      ),
    );
  }

  // Shown in place of "최근 들은 곡" whenever the saved-songs search field has text — searches
  // across the full saved-song index (not just the few most recently played) by title/artist
  // substring.
  List<Widget> _buildSearchResultsSection(BuildContext context) {
    final results = _searchRecentSongs(_songSearchQuery);
    return [
      const SizedBox(height: 24),
      Row(
        children: [
          Icon(
            Icons.search,
            size: MediaQuery.of(context).size.width * 0.05,
            color: MetalTheme.steel,
          ),
          const SizedBox(width: 8),
          Text(
            '검색 결과',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(letterSpacing: 0.3),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (results.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 4),
          child: Text(
            '일치하는 저장된 가사가 없습니다',
            style: TextStyle(color: MetalTheme.textSecondary),
          ),
        )
      else
        MetalCard(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in results)
                ListTile(
                  title: Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: entry.artist.isEmpty
                      ? null
                      : Text(
                          entry.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: MetalTheme.textSecondary,
                          ),
                        ),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: MetalTheme.steel,
                  ),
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
