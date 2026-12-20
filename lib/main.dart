import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/lyrics/lyrics_result_page.dart';
import 'app/lyrics/saved_songs_list_page.dart';
import 'app/settings/translation_settings_page.dart';
import 'app/theme/metal_theme.dart';
import 'data/hive/hive_bootstrap.dart';
import 'data/hive/models/recent_song_entry.dart';
import 'data/repositories/lyrics_repository.dart';

// Distinguishes the "full" build (Play Store default — ships the optional DeepL-key settings
// screen) from a "lite" build produced with `--dart-define=ENABLE_CUSTOM_TRANSLATION_KEY=false`,
// which hides that entry point entirely and leaves every install on the always-free on-device
// ML Kit tier — see LyricsRepository._buildResult for how the two tiers are chosen at runtime.
const bool _enableCustomTranslationKey = bool.fromEnvironment(
  'ENABLE_CUSTOM_TRANSLATION_KEY',
  defaultValue: true,
);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The system nav bar defaults to its own light/gray chrome otherwise, which stands out
  // against this app's dark theme.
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

class _HomePageState extends State<HomePage> {
  late final LyricsRepository _lyricsRepository = LyricsRepository(
    cacheBox: widget.boxes.lyrics,
  );
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _artistController = TextEditingController();
  final TextEditingController _savedSearchController = TextEditingController();
  String _savedSearchQuery = '';

  // The "최근 검색한 곡" section on the home screen only ever shows this many — but the box
  // itself keeps far more (see LyricsResultPage._recordRecentSong's own cap) so the
  // saved-songs search field further down can still find something looked up a while ago, not
  // just the last handful.
  static const int _recentSongsDisplayCount = 3;

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _savedSearchController.dispose();
    super.dispose();
  }

  Future<void> _openLyrics({
    required String title,
    required String artist,
  }) async {
    if (title.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    await Navigator.of(context).push(
      _fadeThroughRoute(
        LyricsResultPage(
          lyricsRepository: _lyricsRepository,
          recentSongsBox: widget.boxes.recentSongs,
          title: title.trim(),
          artist: artist.trim(),
        ),
      ),
    );
    // Whatever changed inside (a fresh fetch's recent-song entry, a paste-in, a line
    // correction) only ever touched the Hive boxes this screen reads straight from in
    // build() — nothing here holds a stale copy to refresh, so a plain rebuild is enough to
    // pick it all up once that page is popped.
    if (mounted) setState(() {});
  }

  Future<void> _openSavedLyrics(RecentSongEntry entry) =>
      _openLyrics(title: entry.title, artist: entry.artist);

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
  // has ever fetched lyrics for, not just the "최근 검색한 곡" shortlist.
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

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    const titleRatio = 0.0611; // 22/360
    const sectionIconRatio = 0.05; // 18/360
    const statusTextRatio = 0.0333; // 12/360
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
                MaterialPageRoute(
                  builder: (_) => const TranslationSettingsPage(),
                ),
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
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              16 + MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MetalCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.lyrics_outlined,
                            size: screenWidth * sectionIconRatio,
                            color: MetalTheme.steel,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '가사 찾기',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(letterSpacing: 0.3),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _buildTextField(
                        controller: _titleController,
                        hint: '곡 제목 (필수)',
                      ),
                      const SizedBox(height: 8),
                      _buildTextField(
                        controller: _artistController,
                        hint: '가수 (선택)',
                      ),
                      const SizedBox(height: 12),
                      MetalButton(
                        icon: Icons.search,
                        label: '가사 보기',
                        onPressed: () => _openLyrics(
                          title: _titleController.text,
                          artist: _artistController.text,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                _buildSavedSearchField(context),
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
                if (_savedSearchQuery.trim().isNotEmpty)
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

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
  }) {
    final screenWidth = MediaQuery.of(context).size.width;
    const textRatio = 0.0444; // 16/360
    return TextField(
      controller: controller,
      style: TextStyle(color: Colors.white, fontSize: screenWidth * textRatio),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(
          color: MetalTheme.textMuted,
          fontSize: screenWidth * textRatio,
        ),
        isDense: true,
        filled: true,
        fillColor: MetalTheme.surfaceDark,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: MetalTheme.edgeHighlight),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: MetalTheme.edgeHighlight),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: MetalTheme.steelBright),
        ),
      ),
    );
  }

  // Hidden entirely until there's at least one song to show — an empty "최근 검색한 곡" card on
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
            '최근 검색한 곡',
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

  Widget _buildSavedSearchField(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    const textRatio = 0.0444; // 16/360
    const iconRatio = 0.05; // 18/360
    return TextField(
      controller: _savedSearchController,
      onChanged: (value) => setState(() => _savedSearchQuery = value),
      style: TextStyle(color: Colors.white, fontSize: screenWidth * textRatio),
      decoration: InputDecoration(
        hintText: '곡 제목이나 가수로 저장된 가사 검색',
        hintStyle: TextStyle(
          color: MetalTheme.textMuted,
          fontSize: screenWidth * textRatio,
        ),
        prefixIcon: _savedSearchQuery.isEmpty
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
                  _savedSearchController.clear();
                  setState(() => _savedSearchQuery = '');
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

  // Shown in place of "최근 검색한 곡" whenever the saved-songs search field has text — searches
  // across the full saved-song index (not just the few most recently looked up) by title/artist
  // substring.
  List<Widget> _buildSearchResultsSection(BuildContext context) {
    final results = _searchRecentSongs(_savedSearchQuery);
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
