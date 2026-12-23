/// Lyrics search is deliberately limited to a short list of music apps — see
/// FullScreenLyricsPage, which skips the LLM search entirely (no cost, no network call at all)
/// for a currently-playing track from anything else, showing an "unsupported app" screen
/// instead. Keyed by Android package name, as reported by MediaNotificationListenerService.
class SupportedMusicApps {
  SupportedMusicApps._();

  static const String youtubeMusic = 'com.google.android.apps.youtube.music';
  static const String spotify = 'com.spotify.music';
  static const String melon = 'com.iloen.melon';

  static const Set<String> packageNames = {youtubeMusic, spotify, melon};

  static const List<String> displayNames = ['유튜브 뮤직', 'Spotify', '멜론'];

  static bool isSupported(String? packageName) =>
      packageName != null && packageNames.contains(packageName);
}
