/// Cleans up the raw title/artist strings a notification hands us before they're used as a
/// cache key or a lyrics-page search query — notification titles carry a lot of noise:
/// "(Official Video)", trailing "- Topic" from YouTube's auto-generated artist channels,
/// multiple co-artists joined together, etc.
class TitleNormalizer {
  TitleNormalizer._();

  // Some Korean-region apps append a Hangul pronunciation guide right after a foreign
  // name — "Luis Fonsi(루이스 폰시)", "Justin Bieber(저스틴 비버)" — which LRCLIB's own
  // metadata never has any idea about. Matched by content (parens containing *only* Hangul
  // and whitespace) rather than needing to know which names this happens to, so it strips
  // cleanly wherever it shows up — including nested inside a "(feat. X(...))" clause, before
  // _featureClause/_multiArtistSplit below ever have to deal with it.
  static final RegExp _hangulReadingParen = RegExp(r'[([（][가-힣\s]+[)\]）]');

  static final RegExp _liveMarkerPattern = RegExp(
    r'\s*[-–]\s*live\b.*$|\s*\(live[^)]*\)|\s*\[live[^\]]*\]',
    caseSensitive: false,
  );

  // Bracketed/parenthesized noise that never appears in LRCLIB's own
  // trackName field: "(Official Video)", "[Lyric Video]", "(MV)", "(Audio)"...
  static final RegExp _noiseBracket = RegExp(
    r'[([（【][^)\]）】]*\b(official|video|audio|lyrics?|visualizer|mv|performance|ver\.?|version|hd|4k|prod\.?)\b[^)\]）】]*[)\]）】]',
    caseSensitive: false,
  );

  // "feat. X" / "ft. X" / "featuring X" clauses — LRCLIB's trackName is
  // usually just the bare title without the featured-artist clause.
  static final RegExp _featureClause = RegExp(
    r'\s*[-([]?\s*(feat\.?|ft\.?|featuring)\s+[^)\]]*[)\]]?$',
    caseSensitive: false,
  );

  static final RegExp _trailingDescriptor = RegExp(
    r'\s*[-–]\s*(official.*|lyrics?.*|audio.*|mv)$',
    caseSensitive: false,
  );

  static final RegExp _whitespace = RegExp(r'\s+');

  static String normalizeTitle(String title) {
    var result = title;
    result = result.replaceAll(_hangulReadingParen, '');
    result = result.replaceAll(_liveMarkerPattern, '');
    result = result.replaceAll(_noiseBracket, '');
    result = result.replaceAll(_featureClause, '');
    result = result.replaceAll(_trailingDescriptor, '');
    result = result.replaceAll(_whitespace, ' ').trim();
    return result.isEmpty ? title.trim() : result;
  }

  static final RegExp _topicSuffix = RegExp(r'\s*-\s*topic$', caseSensitive: false);
  static final RegExp _vevoSuffix = RegExp(r'\s*vevo$', caseSensitive: false);
  // "및" is Korean for "and" — some apps localize a multi-artist credit as "Novelbright 및
  // Vaundy" for Korean-region users instead of "&"/"," the way they would for other locales.
  static final RegExp _multiArtistSplit =
      RegExp(r'\s*(?:,|&|/| x | X | 및 |feat\.?|ft\.?|featuring)\s*');

  /// The single primary artist LRCLIB is most likely indexed under — the
  /// first name out of however many the notification's artist field lists.
  static String primaryArtist(String artist) {
    var result = artist;
    result = result.replaceAll(_hangulReadingParen, '');
    result = result.replaceAll(_topicSuffix, '');
    result = result.replaceAll(_vevoSuffix, '');
    result = result.replaceAll(_whitespace, ' ').trim();
    final parts = result.split(_multiArtistSplit);
    final first = parts.firstWhere((part) => part.trim().isNotEmpty, orElse: () => result);
    return first.trim();
  }

  /// The Hive cache key for a song — same normalization as the LRCLIB
  /// query, so a repeat play of a song normalizes to the same key even if
  /// the notification's title/artist strings vary slightly between plays
  /// (e.g. a player occasionally including "(Official Video)").
  static String cacheKey(String title, String artist) {
    final normalizedTitle = normalizeTitle(title).toLowerCase().trim();
    final normalizedArtist = primaryArtist(artist).toLowerCase().trim();
    // This key is used as a literal Firestore document ID (lyricsPages, missingLyricsReports,
    // ...), where "/" is a path separator rather than a plain character — a cover-channel title
    // like "<title> [<original> | <artist>] / <cover artist> Cover" can leave one in even after
    // normalizeTitle, which breaks every Firestore read/write for that song with "Document
    // references must have an even number of segments" instead of a clean miss.
    return '$normalizedTitle::$normalizedArtist'.replaceAll('/', '-');
  }

  // Cover-upload channels (common on YouTube/YouTube Music for J-pop/K-indie covers) tend to
  // title the video "<cover title> [<original title> | <original artist>] / <cover artist>
  // Cover" — the bracket is only trustworthy as an original-song marker when some form of
  // "cover"/"커버" also appears in the title, since a bracketed "A | B" could otherwise just be
  // an alternate-name annotation unrelated to covers.
  static final RegExp _coverKeyword = RegExp(r'\bcovers?\b|커버', caseSensitive: false);
  static final RegExp _originalBracket = RegExp(
    r'[\[(（]\s*([^|\]\)）]+?)\s*\|\s*([^\]\)）]+?)\s*[\])）]',
  );

  /// The lyrics belong to whoever wrote/originally performed a song, not whoever covered it —
  /// a cover of the same song shouldn't cost a second lyrics-page search, or risk landing on a
  /// page about the cover artist instead. Returns the (original title, original artist) a cover
  /// video's own title names, or null if this doesn't look like a cover upload.
  static ({String title, String artist})? resolveCoverOriginal(String title) {
    if (!_coverKeyword.hasMatch(title)) return null;
    final match = _originalBracket.firstMatch(title);
    final originalTitle = match?.group(1)?.trim();
    final originalArtist = match?.group(2)?.trim();
    if (originalTitle == null ||
        originalTitle.isEmpty ||
        originalArtist == null ||
        originalArtist.isEmpty) {
      return null;
    }
    return (title: originalTitle, artist: originalArtist);
  }
}
