import 'package:flutter/material.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

import '../../core/text/title_normalizer.dart';
import '../../data/hive/models/recent_song_entry.dart';
import '../../data/repositories/lyrics_repository.dart';
import '../theme/metal_theme.dart';

/// Shows a song's 3-tier lyrics (원문/독음/번역) — opened either for a fresh title/artist
/// search or for a previously-saved song, both of which are just "ask LyricsRepository for
/// this title/artist" (cache-first, so reopening a saved song is instant, no network). There
/// is no live playback position here — this app has no way to know what's actually playing —
/// so every line just sits in a plain scrollable list rather than auto-advancing; a long-press
/// still corrects one line in place, and the top-bar edit icon opens a whole-song paste-in for
/// when LRCLIB has nothing (or the wrong thing) for this song.
class LyricsResultPage extends StatefulWidget {
  const LyricsResultPage({
    super.key,
    required this.lyricsRepository,
    required this.recentSongsBox,
    required this.title,
    required this.artist,
    this.durationSeconds,
  });

  final LyricsRepository lyricsRepository;
  // Written to directly (rather than threading a callback back to the home screen) whenever a
  // fetch/paste-in/refetch here resolves to an actual result — the home screen's own "최근 검색
  // 곡" list just reads this same box fresh after this page is popped, via its own setState.
  final Box<RecentSongEntry> recentSongsBox;
  final String title;
  final String artist;
  final int? durationSeconds;

  @override
  State<LyricsResultPage> createState() => _LyricsResultPageState();
}

class _LyricsResultPageState extends State<LyricsResultPage> {
  bool _loading = true;
  bool _savingPastedLyrics = false;
  bool _refetchingFromApi = false;
  bool _showPasteForm = false;
  bool _isUserPasted = false;
  List<LyricsLine> _lines = const [];

  // An otherwise-fully-timed LRCLIB submission occasionally has an untimed leading line (a
  // credit, an intro tag) — checked across every line, not just the first, so that alone
  // doesn't make the correction form treat the whole song as unsynced.
  bool get _hasSyncData => _lines.any((line) => line.timestampMs != null);

  // Mirrors exactly which icons the AppBar's `actions` below actually renders, so the title
  // marquee's width calculation stays accurate instead of assuming a fixed icon count.
  int get _appBarActionCount {
    if (_lines.isEmpty) return 0;
    return (_showPasteForm ? 0 : 1) + // edit icon, hidden while already editing
        (_isUserPasted ? 1 : 0); // refresh icon, only for a paste-in
  }

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    final result = await widget.lyricsRepository.getLyrics(
      title: widget.title,
      artist: widget.artist,
      durationSeconds: widget.durationSeconds,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _lines = result.found ? result.lines : const [];
      _isUserPasted = result.isUserPasted;
      _showPasteForm =
          _lines.isEmpty; // nothing found — open straight into paste-in
    });
    if (result.found) await _recordRecentSong();
  }

  // Keyed by the same cache key the lyrics box uses, so looking up this song again updates
  // its position in the "최근 검색 곡" list instead of adding a duplicate.
  Future<void> _recordRecentSong() async {
    final key = TitleNormalizer.cacheKey(widget.title, widget.artist);
    await widget.recentSongsBox.put(
      key,
      RecentSongEntry(
        title: widget.title,
        artist: widget.artist,
        cacheKey: key,
        playedAt: DateTime.now(),
      ),
    );
    // A generous safety cap so the box doesn't grow forever over a long search history — not
    // meant to be reached in normal use.
    const recentSongsStorageCap = 500;
    final box = widget.recentSongsBox;
    if (box.length > recentSongsStorageCap) {
      final sortedKeys = box.keys.toList()
        ..sort((a, b) => box.get(b)!.playedAt.compareTo(box.get(a)!.playedAt));
      final staleKeys = sortedKeys.skip(recentSongsStorageCap);
      await box.deleteAll(staleKeys);
    }
  }

  // Corrects one line's 원문/독음/번역 in place — most commonly the on-device Kuromoji reading
  // getting a single word wrong, which doesn't warrant discarding the whole song's lines the
  // way the whole-song paste form would.
  Future<void> _editLine(int index) async {
    if (index < 0 || index >= _lines.length) return;
    final line = _lines[index];
    final originalController = TextEditingController(text: line.original);
    final phoneticController = TextEditingController(text: line.phonetic ?? '');
    final translationController = TextEditingController(
      text: line.translation ?? '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MetalTheme.surfaceDark,
        title: const Text('가사 줄 수정', style: TextStyle(color: Colors.white)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: originalController,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: '원문',
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneticController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: '독음',
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: translationController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: '번역',
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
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
            child: const Text('저장'),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final result = await widget.lyricsRepository.updateLine(
      title: widget.title,
      artist: widget.artist,
      lineIndex: index,
      original: originalController.text,
      phonetic: phoneticController.text,
      translation: translationController.text,
    );
    if (result == null || !mounted) return;
    setState(() => _lines = result.lines);
  }

  // LRCLIB either doesn't have this song or (rarely, despite the matching safeguards) matched
  // the wrong one — this lets the user paste in lyrics they found themselves as a fallback,
  // going through the same on-device phonetic/translation pipeline a real fetch would and
  // landing in the same cache slot.
  Future<void> _savePastedLyrics(List<LyricsLine> lines) async {
    if (_savingPastedLyrics) return;
    setState(() => _savingPastedLyrics = true);
    final result = await widget.lyricsRepository.savePastedLyrics(
      title: widget.title,
      artist: widget.artist,
      lines: lines,
    );
    if (!mounted) return;
    setState(() {
      _savingPastedLyrics = false;
      _lines = result.found ? result.lines : const [];
      _isUserPasted = result.isUserPasted;
      _showPasteForm = false;
    });
    if (result.found) await _recordRecentSong();
  }

  // A safety net for a paste-in that turns out to have been the wrong call — this discards it
  // and asks LRCLIB again, exactly as if this song were being looked up for the first time.
  Future<void> _refetchOriginalFromApi() async {
    if (_refetchingFromApi) return;
    setState(() {
      _refetchingFromApi = true;
      _loading = true;
    });
    final result = await widget.lyricsRepository.refetchFromApi(
      title: widget.title,
      artist: widget.artist,
      durationSeconds: widget.durationSeconds,
    );
    if (!mounted) return;
    setState(() {
      _refetchingFromApi = false;
      _loading = false;
      _lines = result.found ? result.lines : const [];
      _isUserPasted = result.isUserPasted;
    });
    if (result.found) await _recordRecentSong();
  }

  String _titleAndArtist() => widget.artist.isEmpty
      ? widget.title
      : '${widget.title} - ${widget.artist}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MetalTheme.base,
      appBar: AppBar(
        backgroundColor: MetalTheme.base,
        foregroundColor: Colors.white,
        elevation: 0,
        title: _MarqueeText(
          text: _titleAndArtist(),
          style: TextStyle(
            color: Colors.white,
            fontSize: MediaQuery.of(context).size.width * 0.05,
          ),
          // 56 ~= the back button, 48 per icon button, 20 ~= AppBar's own title padding.
          reservedWidth: 56 + _appBarActionCount * 48 + 20,
        ),
        actions: [
          if (_lines.isNotEmpty) ...[
            if (!_showPasteForm)
              IconButton(
                tooltip: '가사가 틀렸나요? 직접 입력',
                icon: const Icon(Icons.edit_note, color: Colors.white70),
                onPressed: () => setState(() => _showPasteForm = true),
              ),
            if (_isUserPasted)
              IconButton(
                tooltip: '직접 입력한 가사를 버리고 원본을 다시 불러오기',
                icon: _refetchingFromApi
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white70,
                        ),
                      )
                    : const Icon(Icons.refresh, color: Colors.white70),
                onPressed: _refetchingFromApi ? null : _refetchOriginalFromApi,
              ),
          ],
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: MetalTheme.backgroundGradient,
        ),
        child: SafeArea(
          top: false,
          child: _loading
              ? const Center(
                  child: Text(
                    '가사 불러오는 중...',
                    style: TextStyle(color: Colors.white54),
                  ),
                )
              : (_lines.isEmpty || _showPasteForm)
              ? _PasteLyricsForm(
                  initialLines: _lines,
                  isSynced: _hasSyncData,
                  saving: _savingPastedLyrics,
                  onSave: _savePastedLyrics,
                  onCancel: _lines.isNotEmpty
                      ? () => setState(() => _showPasteForm = false)
                      : null,
                )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    MediaQuery.of(context).size.width * 0.0667,
                    MediaQuery.of(context).size.height * 0.03,
                    MediaQuery.of(context).size.width * 0.0667,
                    MediaQuery.of(context).size.height * 0.04,
                  ),
                  itemCount: _lines.length,
                  itemBuilder: (context, index) => _LyricRow(
                    line: _lines[index],
                    onEdit: () => _editLine(index),
                  ),
                ),
        ),
      ),
    );
  }
}

// One lyric line's worth of editable text — original/phonetic/translation kept together as a
// unit (rather than three parallel lists matched by index) so adding, removing or reordering a
// line can never desync which phonetic/translation belongs to which original.
class _LineControllers {
  _LineControllers({
    String original = '',
    String phonetic = '',
    String translation = '',
    this.timestampMs,
  }) : original = TextEditingController(text: original),
       phonetic = TextEditingController(text: phonetic),
       translation = TextEditingController(text: translation);

  final TextEditingController original;
  final TextEditingController phonetic;
  final TextEditingController translation;
  // Carried through untouched from whatever this line already had (null for a brand new line,
  // or one that started out unsynced) — this is what lets correcting a synced song's text
  // through this same form keep its timestamps instead of losing them, see _save()'s _synced
  // branch. Nothing in this app currently reads a line's timestamp back out, but preserving it
  // here costs nothing and keeps a cached entry's data intact either way.
  final int? timestampMs;

  void dispose() {
    original.dispose();
    phonetic.dispose();
    translation.dispose();
  }
}

// Two layouts, switched by whether this song already has real LRC timestamps:
//  - Synced: one row per line (원문/독음/번역 kept together) — worth protecting a synced
//    song's line-for-line structure (and its timestamps) rather than restructuring it.
//  - Unsynced: three separate plain-text fields (원문/독음/번역), each one song line per text
//    line, matched across the three by *position* (row 1 of 원문 pairs with row 1 of 독음 and
//    row 1 of 번역, and so on) rather than interleaving all three tiers into a single field —
//    that used to silently scramble an ordinary copy-paste (every 3rd real lyric line read as
//    "원문", the other two misread as that line's own 독음/번역). 독음/번역 are allowed to have
//    fewer lines than 원문 (or be empty entirely) — anything past the end of a shorter field is
//    just left null for that line.
class _PasteLyricsForm extends StatefulWidget {
  const _PasteLyricsForm({
    required this.initialLines,
    required this.isSynced,
    required this.saving,
    required this.onSave,
    this.onCancel,
  });

  final List<LyricsLine> initialLines;
  final bool isSynced;
  final bool saving;
  final void Function(List<LyricsLine> lines) onSave;
  // Present only when there's an existing (if wrong) result behind this form to go back to
  // without saving — null for the auto-opened not-found case, where there's nothing to cancel to.
  final VoidCallback? onCancel;

  @override
  State<_PasteLyricsForm> createState() => _PasteLyricsFormState();
}

class _PasteLyricsFormState extends State<_PasteLyricsForm> {
  late List<_LineControllers> _lineGroups;
  late final TextEditingController _bulkOriginal;
  late final TextEditingController _bulkPhonetic;
  late final TextEditingController _bulkTranslation;
  late bool _synced;

  @override
  void initState() {
    super.initState();
    _synced = widget.isSynced;
    _lineGroups = widget.initialLines.isEmpty
        ? [_LineControllers()]
        : [
            for (final line in widget.initialLines)
              _LineControllers(
                original: line.original,
                phonetic: line.phonetic ?? '',
                translation: line.translation ?? '',
                timestampMs: line.timestampMs,
              ),
          ];
    _bulkOriginal = TextEditingController(
      text: _bulkTextFrom(_lineGroups, (g) => g.original.text),
    );
    _bulkPhonetic = TextEditingController(
      text: _bulkTextFrom(_lineGroups, (g) => g.phonetic.text),
    );
    _bulkTranslation = TextEditingController(
      text: _bulkTextFrom(_lineGroups, (g) => g.translation.text),
    );
  }

  String _bulkTextFrom(
    List<_LineControllers> groups,
    String Function(_LineControllers) pick,
  ) => [for (final group in groups) pick(group)].join('\n');

  @override
  void didUpdateWidget(covariant _PasteLyricsForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isSynced == _synced) return;
    final wasSynced = _synced;
    setState(() {
      if (wasSynced) {
        _bulkOriginal.text = _bulkTextFrom(_lineGroups, (g) => g.original.text);
        _bulkPhonetic.text = _bulkTextFrom(_lineGroups, (g) => g.phonetic.text);
        _bulkTranslation.text = _bulkTextFrom(
          _lineGroups,
          (g) => g.translation.text,
        );
      }
      _synced = widget.isSynced;
    });
  }

  @override
  void dispose() {
    for (final group in _lineGroups) {
      group.dispose();
    }
    _bulkOriginal.dispose();
    _bulkPhonetic.dispose();
    _bulkTranslation.dispose();
    super.dispose();
  }

  void _clearAll() {
    setState(() {
      for (final group in _lineGroups) {
        group.dispose();
      }
      _lineGroups = [_LineControllers()];
      _bulkOriginal.clear();
      _bulkPhonetic.clear();
      _bulkTranslation.clear();
    });
  }

  void _save() {
    List<LyricsLine> lines;
    if (_synced) {
      lines = [
        for (final group in _lineGroups)
          LyricsLine(
            timestampMs: group.timestampMs,
            original: group.original.text,
            phonetic: group.phonetic.text,
            translation: group.translation.text,
          ),
      ];
    } else {
      final originalTimestampByText = <String, int?>{};
      for (final group in _lineGroups) {
        originalTimestampByText.putIfAbsent(
          group.original.text,
          () => group.timestampMs,
        );
      }
      final originalLines = _bulkOriginal.text.split('\n');
      final phoneticLines = _bulkPhonetic.text.split('\n');
      final translationLines = _bulkTranslation.text.split('\n');
      lines = [
        for (var i = 0; i < originalLines.length; i++)
          LyricsLine(
            timestampMs: originalTimestampByText[originalLines[i]],
            original: originalLines[i],
            phonetic: i < phoneticLines.length ? phoneticLines[i] : null,
            translation: i < translationLines.length
                ? translationLines[i]
                : null,
          ),
      ];
    }
    widget.onSave(lines);
  }

  @override
  Widget build(BuildContext context) {
    final saving = widget.saving;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.onCancel != null ? '가사가 잘못됐나요?' : '가사를 찾을 수 없음',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 16),
                ),
                const SizedBox(height: 8),
                Text(
                  _synced
                      ? '한 줄씩 원문·독음·번역을 고치세요 — 독음/번역은 비워둬도 됩니다'
                      : '원문을 그대로 붙여넣으세요 (한 줄에 한 소절) — 독음·번역은 같은 줄 번호끼리 짝지어지며, 비워둬도 됩니다',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white38, fontSize: 13),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: saving ? null : _clearAll,
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: Colors.white54,
                    ),
                    label: const Text(
                      '전체 삭제',
                      style: TextStyle(color: Colors.white54),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (_synced)
                  for (var i = 0; i < _lineGroups.length; i++) _buildLineRow(i)
                else ...[
                  _buildField(
                    controller: _bulkOriginal,
                    hint: '원문을 여기에 붙여넣으세요 (필수)',
                    boxed: true,
                    minLines: 3,
                  ),
                  const SizedBox(height: 12),
                  _buildField(
                    controller: _bulkPhonetic,
                    hint: '독음 (선택, 원문과 같은 줄 순서로)',
                    boxed: true,
                    minLines: 3,
                  ),
                  const SizedBox(height: 12),
                  _buildField(
                    controller: _bulkTranslation,
                    hint: '번역 (선택, 원문과 같은 줄 순서로)',
                    boxed: true,
                    minLines: 3,
                  ),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MetalButton(
                label: saving ? '저장 중...' : '저장',
                icon: Icons.save_outlined,
                onPressed: saving ? null : _save,
              ),
              if (widget.onCancel != null) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: saving ? null : widget.onCancel,
                  child: const Text(
                    '취소',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLineRow(int index) {
    final group = _lineGroups[index];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildField(
            controller: group.original,
            hint: '원문 (필수)',
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
          const SizedBox(height: 4),
          _buildField(
            controller: group.phonetic,
            hint: '독음',
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 14,
              fontStyle: FontStyle.italic,
            ),
          ),
          const SizedBox(height: 4),
          _buildField(
            controller: group.translation,
            hint: '번역',
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
          if (index < _lineGroups.length - 1) ...[
            const SizedBox(height: 10),
            const Divider(color: MetalTheme.edgeHighlight, height: 1),
          ],
        ],
      ),
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String hint,
    TextStyle? style,
    bool boxed = false,
    int? minLines,
  }) {
    return TextField(
      controller: controller,
      maxLines: null,
      minLines: minLines,
      style: style ?? const TextStyle(color: Colors.white, fontSize: 14),
      decoration: boxed
          ? InputDecoration(
              isDense: true,
              hintText: hint,
              hintStyle: const TextStyle(color: Colors.white24, fontSize: 13),
              filled: true,
              fillColor: MetalTheme.surfaceDark,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(
                  color: MetalTheme.edgeHighlight,
                  width: 0.6,
                ),
              ),
            )
          : InputDecoration(
              isDense: true,
              isCollapsed: true,
              hintText: hint,
              hintStyle: const TextStyle(color: Colors.white24, fontSize: 13),
              border: InputBorder.none,
            ),
    );
  }
}

class _LyricRow extends StatelessWidget {
  const _LyricRow({required this.line, required this.onEdit});

  final LyricsLine line;
  // Long-press to fix one line's 원문/독음/번역 without discarding the whole song — see
  // _LyricsResultPageState._editLine. Long-press rather than a plain tap since a tap is easy
  // to trigger by accident while scrolling through the list.
  final VoidCallback onEdit;

  static const double _originalFontRatio = 0.0472;
  static const double _tierFontRatio = 0.0389;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    return InkWell(
      onLongPress: onEdit,
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: MediaQuery.of(context).size.height * 0.0125,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              line.original,
              style: TextStyle(
                color: Colors.white,
                fontSize: screenWidth * _originalFontRatio,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (line.phonetic != null) ...[
              const SizedBox(height: 2),
              Text(
                line.phonetic!,
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: screenWidth * _tierFontRatio,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            if (line.translation != null) ...[
              const SizedBox(height: 2),
              Text(
                line.translation!,
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: screenWidth * _tierFontRatio,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A single-line text that, if too long to fit its available width, slides left to reveal
/// the rest and then slides back to the start — otherwise renders as plain static text.
class _MarqueeText extends StatefulWidget {
  const _MarqueeText({
    required this.text,
    required this.style,
    required this.reservedWidth,
  });

  final String text;
  final TextStyle style;
  final double reservedWidth;

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _progress;

  static const double _holdStart = 0.12;
  static const double _holdEnd = 0.82;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();
    _progress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(_holdStart, _holdEnd, curve: Curves.easeInOut),
    );
  }

  @override
  void didUpdateWidget(covariant _MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _controller
        ..reset()
        ..repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final availableWidth =
        MediaQuery.of(context).size.width - widget.reservedWidth;
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final overflow = (painter.width - availableWidth).clamp(
      0.0,
      double.infinity,
    );
    return SizedBox(
      width: availableWidth,
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _progress,
          builder: (context, child) => Transform.translate(
            offset: Offset(-overflow * _progress.value, 0),
            child: child,
          ),
          child: Text(
            widget.text,
            style: widget.style,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
          ),
        ),
      ),
    );
  }
}
