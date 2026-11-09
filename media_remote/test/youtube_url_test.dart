import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/features/youtube/youtube_url.dart';

void main() {
  test('berbagai format URL YouTube', () {
    const id = 'dQw4w9WgXcQ';
    expect(parseYoutubeVideoId(id), id);
    expect(parseYoutubeVideoId('https://www.youtube.com/watch?v=$id&t=10'), id);
    expect(parseYoutubeVideoId('https://m.youtube.com/watch?v=$id'), id);
    expect(parseYoutubeVideoId('youtu.be/$id'), id);
    expect(parseYoutubeVideoId('https://youtu.be/$id?si=abc'), id);
    expect(parseYoutubeVideoId('https://www.youtube.com/shorts/$id'), id);
    expect(parseYoutubeVideoId('https://www.youtube.com/embed/$id'), id);
  });

  test('input tidak valid', () {
    expect(parseYoutubeVideoId(''), isNull);
    expect(parseYoutubeVideoId('https://example.com/watch?v=dQw4w9WgXcQ'), isNull);
    expect(parseYoutubeVideoId('https://youtube.com/watch?v=pendek'), isNull);
  });
}
