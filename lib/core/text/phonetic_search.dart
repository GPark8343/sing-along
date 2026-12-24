/// Lets "로쿠데나시"-style Korean typing find a saved song/artist actually stored as Japanese
/// kana (e.g. "ロクデナシ") or already-latin text, by folding both the search query and each
/// candidate string down to a shared, approximate Latin spelling before comparing.
///
/// This can only ever help where a reading actually exists in the text itself: Hangul (which
/// IS a phonetic spelling) and kana (hiragana/katakana, also phonetic) both convert cleanly.
/// Kanji doesn't — "春泥棒" has no reading encoded in the characters themselves, and reading
/// it correctly needs a real Japanese dictionary/morphological analyzer, which is well out of
/// scope here. A kanji-titled song is therefore only findable by whatever latin/kana portion
/// (if any) appears alongside it — e.g. an artist name stored in katakana still matches even
/// when the song title itself is kanji-only.
class PhoneticSearch {
  PhoneticSearch._();

  /// Lowercases, and converts any Hangul syllable or kana character to an approximate latin
  /// spelling — then folds a handful of known Hepburn-vs-Revised-Romanization spelling
  /// mismatches (시/し both sound like "shi" but romanize as "si"/"shi" respectively) so the two
  /// systems actually line up. Everything else (kanji, already-latin text, punctuation) passes
  /// through unchanged (just lowercased), so this is always safe to call on any string.
  static String normalize(String input) {
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      final hangul = _hangulToRomaja(rune);
      if (hangul != null) {
        buffer.write(hangul);
        continue;
      }
      final kana = _kanaToRomaji(rune);
      if (kana != null) {
        buffer.write(kana);
        continue;
      }
      buffer.writeCharCode(rune);
    }
    return _foldPhonetics(buffer.toString().toLowerCase());
  }

  static bool matches(String haystack, String needle) {
    if (needle.isEmpty) return true;
    if (normalize(haystack).contains(normalize(needle))) return true;
    // Korean renders English loanwords through its own sound inventory (no v/f/z/th, no
    // l-vs-r distinction, and a filler "eu" vowel breaking up consonant clusters Korean can't
    // pronounce bare — "브라이트" for "bright") — close enough to the original spelling for a
    // person, but far enough that the direct romanization above won't line up with it. This
    // second pass folds both sides toward that same simplified Korean-loanword spelling instead
    // (dropping the filler vowel on the Hangul side, approximating it away on the Latin side),
    // so "노벨브라이트" can still find "Novelbright".
    return _normalizeLoanword(haystack).contains(_normalizeLoanword(needle));
  }

  // ---- Hangul (U+AC00-U+D7A3) -> approximate Revised Romanization ----

  static const _initials = [
    'g', 'kk', 'n', 'd', 'tt', 'r', 'm', 'b', 'pp', 's',
    'ss', '', 'j', 'jj', 'ch', 'k', 't', 'p', 'h',
  ];
  static const _medials = [
    'a', 'ae', 'ya', 'yae', 'eo', 'e', 'yeo', 'ye', 'o', 'wa',
    'wae', 'oe', 'yo', 'u', 'wo', 'we', 'wi', 'yu', 'eu', 'ui', 'i',
  ];
  // Simplified single-sound approximations — not the official final-consonant assimilation
  // rules, just enough to fold two Hangul spellings of the same rough sound together.
  static const _finals = [
    '', 'k', 'k', 'k', 'n', 'n', 'n', 't', 'l', 'k',
    'm', 'l', 'l', 'l', 'l', 'l', 'm', 'p', 'p', 't',
    't', 'ng', 't', 't', 'k', 't', 'p', 'h',
  ];

  static String? _hangulToRomaja(int rune) {
    final decoded = _decodeHangul(rune);
    if (decoded == null) return null;
    final (initial, medial, finalIdx) = decoded;
    return '${_initials[initial]}${_medials[medial]}${_finals[finalIdx]}';
  }

  // Same decomposition, but a syllable with the "eu"(으) filler vowel and no batchim collapses
  // to its bare initial consonant — that filler is what Korean inserts to pronounce a foreign
  // consonant cluster/ending it otherwise couldn't (브 ~"beu" standing in for a bare "b"), not a
  // real vowel sound, so keeping it only hurts a loanword comparison against the Latin original.
  static String? _hangulToRomajaLoanword(int rune) {
    final decoded = _decodeHangul(rune);
    if (decoded == null) return null;
    final (initial, medial, finalIdx) = decoded;
    if (medial == _euMedialIndex && finalIdx == 0) return _initials[initial];
    return '${_initials[initial]}${_medials[medial]}${_finals[finalIdx]}';
  }

  static const _euMedialIndex = 18; // ㅡ in _medials

  static (int, int, int)? _decodeHangul(int rune) {
    if (rune < 0xAC00 || rune > 0xD7A3) return null;
    final offset = rune - 0xAC00;
    final initial = offset ~/ (21 * 28);
    final medial = (offset % (21 * 28)) ~/ 28;
    final finalIdx = offset % 28;
    return (initial, medial, finalIdx);
  }

  // ---- Hiragana/katakana -> Hepburn-ish romaji ----
  // Katakana (U+30A1-U+30F6) mirrors hiragana (U+3041-U+3096) one-for-one at a fixed offset,
  // so both are handled by normalizing to the hiragana codepoint first, then one lookup table.
  // Small-kana digraphs (きゃ -> kya) aren't special-cased — they fall through to their plain
  // per-character readings instead (ki + ya), which is close enough for fuzzy matching.
  static const _kanaMap = {
    'あ': 'a', 'い': 'i', 'う': 'u', 'え': 'e', 'お': 'o',
    'か': 'ka', 'き': 'ki', 'く': 'ku', 'け': 'ke', 'こ': 'ko',
    'が': 'ga', 'ぎ': 'gi', 'ぐ': 'gu', 'げ': 'ge', 'ご': 'go',
    'さ': 'sa', 'し': 'shi', 'す': 'su', 'せ': 'se', 'そ': 'so',
    'ざ': 'za', 'じ': 'ji', 'ず': 'zu', 'ぜ': 'ze', 'ぞ': 'zo',
    'た': 'ta', 'ち': 'chi', 'つ': 'tsu', 'て': 'te', 'と': 'to',
    'だ': 'da', 'ぢ': 'ji', 'づ': 'zu', 'で': 'de', 'ど': 'do',
    'な': 'na', 'に': 'ni', 'ぬ': 'nu', 'ね': 'ne', 'の': 'no',
    'は': 'ha', 'ひ': 'hi', 'ふ': 'fu', 'へ': 'he', 'ほ': 'ho',
    'ば': 'ba', 'び': 'bi', 'ぶ': 'bu', 'べ': 'be', 'ぼ': 'bo',
    'ぱ': 'pa', 'ぴ': 'pi', 'ぷ': 'pu', 'ぺ': 'pe', 'ぽ': 'po',
    'ま': 'ma', 'み': 'mi', 'む': 'mu', 'め': 'me', 'も': 'mo',
    'や': 'ya', 'ゆ': 'yu', 'よ': 'yo',
    'ら': 'ra', 'り': 'ri', 'る': 'ru', 'れ': 're', 'ろ': 'ro',
    'わ': 'wa', 'ゐ': 'wi', 'ゑ': 'we', 'を': 'o', 'ん': 'n',
    'ゔ': 'vu',
    'ぁ': 'a', 'ぃ': 'i', 'ぅ': 'u', 'ぇ': 'e', 'ぉ': 'o',
    'っ': '', 'ゃ': 'ya', 'ゅ': 'yu', 'ょ': 'yo',
  };

  static String? _kanaToRomaji(int rune) {
    if (rune == 0x30FC) return ''; // ー long-vowel mark folds away
    int? hiraganaRune;
    if (rune >= 0x3041 && rune <= 0x3096) {
      hiraganaRune = rune;
    } else if (rune >= 0x30A1 && rune <= 0x30F6) {
      // The katakana block sits exactly 0x60 above its hiragana counterpart.
      hiraganaRune = rune - 0x60;
    }
    if (hiraganaRune == null) return null;
    return _kanaMap[String.fromCharCode(hiraganaRune)];
  }

  static String _normalizeLoanword(String input) {
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      final hangul = _hangulToRomajaLoanword(rune);
      if (hangul != null) {
        buffer.write(hangul);
        continue;
      }
      final kana = _kanaToRomaji(rune);
      if (kana != null) {
        buffer.write(kana);
        continue;
      }
      buffer.writeCharCode(rune);
    }
    return _foldForLoanwordMatch(buffer.toString().toLowerCase());
  }

  // Approximates how Korean would render this text's sounds — not the other direction (this
  // never needs to run on the Hangul side, whose own romanization above already lands in the
  // same place) — so a plain-Latin candidate string lines up with a Hangul query's loanword
  // romanization. Order matters: multi-letter patterns first, before the single-letter
  // substitutions they'd otherwise be partly caught by.
  static String _foldForLoanwordMatch(String s) {
    var out = s
        .replaceAll('ck', 'k')
        .replaceAllMapped(RegExp('c(?=[eiy])'), (_) => 's')
        .replaceAll('c', 'k')
        .replaceAll('igh', 'ai')
        .replaceAll('gh', '')
        .replaceAll('ph', 'p')
        .replaceAll('qu', 'kw')
        .replaceAll('th', 't')
        .replaceAll('oy', 'oi')
        .replaceAll('ay', 'ei')
        .replaceAll('x', 'ks')
        .replaceAll('v', 'b')
        .replaceAll('f', 'p')
        .replaceAll('z', 'j')
        .replaceAll('l', 'r');
    // "Magic e" — a single vowel + one consonant + a silent trailing e lengthens that vowel
    // ("life", "name") rather than leaving it short, so this has to turn into the matching
    // long-vowel spelling instead of just losing the e outright.
    out = out
        .replaceAllMapped(
          RegExp(r'i([bcdgjkmnpqrstvwxz])e(?=[^a-z]|$)'),
          (m) => 'ai${m[1]}',
        )
        .replaceAllMapped(
          RegExp(r'a([bcdgjkmnpqrstvwxz])e(?=[^a-z]|$)'),
          (m) => 'ei${m[1]}',
        );
    // Any other silent word-final "e" after a consonant ("note", "tune") has no sound of its
    // own for Korean to render at all — dropped so it doesn't count against an "eu"-stripped
    // Hangul loanword ending in that same consonant.
    out = out.replaceAllMapped(
      RegExp(r'([bcdgjkmnpqrstvwxz])e(?=[^a-z]|$)'),
      (m) => m[1]!,
    );
    return out.replaceAll(RegExp('[^a-z0-9]'), '');
  }

  static String _foldPhonetics(String s) {
    return s
        .replaceAll('shi', 'si')
        .replaceAll('sha', 'sya')
        .replaceAll('shu', 'syu')
        .replaceAll('sho', 'syo')
        .replaceAll('chi', 'ti')
        .replaceAll('cha', 'tya')
        .replaceAll('chu', 'tyu')
        .replaceAll('cho', 'tyo')
        .replaceAll('tsu', 'cheu')
        .replaceAll('fu', 'hu');
  }
}
