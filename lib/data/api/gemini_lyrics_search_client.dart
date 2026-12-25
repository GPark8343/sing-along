import 'package:dio/dio.dart';

class GeminiLyricsSearchClient {
  GeminiLyricsSearchClient({required this.apiKey, this.dio});

  final String apiKey;
  final Dio? dio;

  static const _model = 'gemini-3.5-flash-lite';
  static const _noneFound = 'NONE';

  Future<String?> findLyricsPageUrl({
    required String title,
    required String artist,
  }) async {
    if (apiKey.isEmpty) return null;
    final client = dio ??
        Dio(BaseOptions(
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 45),
        ));
    final songDescription = artist.isEmpty ? title : '$title by $artist';
    try {
      final response = await client.post<Map<String, dynamic>>(
        '/models/$_model:generateContent',
        queryParameters: {'key': apiKey},
        data: {
          'contents': [
            {
              'parts': [
                {
                  'text':
                      'Find one real, currently-live webpage that shows the song "$songDescription" '
                      'with all three of these together, line by line: (1) the original-language '
                      'lyrics, (2) a Korean pronunciation/reading guide (독음) for them, and (3) a '
                      'Korean translation. Favor Korean lyrics/translation blogs (e.g. tistory.com, '
                      'blog.naver.com, vocaro.wikidot.com (for Vocaloid/Niconico-originated '
                      'songs), or dedicated J-pop/K-pop lyrics-translation sites) that '
                      'typically show all three together; do not waste searches on plain lyrics '
                      'sites like Genius or AZLyrics that only have the original lyrics. Use as few '
                      'searches as possible. Reply with ONLY that page\'s URL and nothing else. If '
                      'you cannot find a genuine page meeting all three conditions, reply with '
                      'exactly "$_noneFound" and nothing else.',
                },
              ],
            },
          ],
          'tools': [
            {'google_search': <String, dynamic>{}},
          ],
        },
      );
      final candidates = response.data?['candidates'] as List<dynamic>?;
      if (candidates == null || candidates.isEmpty) return null;
      final parts = (candidates.first as Map)['content']?['parts'] as List<dynamic>?;
      if (parts == null) return null;
      final answer = parts
          .map((part) => (part as Map)['text'] as String?)
          .where((text) => text != null && text.isNotEmpty)
          .join()
          .trim();
      if (answer.isEmpty || answer == _noneFound) return null;
      final uri = Uri.tryParse(answer);
      final isHttpUrl = uri != null && (uri.isScheme('HTTP') || uri.isScheme('HTTPS'));
      if (!isHttpUrl) return null;
      return answer;
    } on DioException {
      return null;
    }
  }
}
