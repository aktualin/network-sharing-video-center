/// Ambil videoId YouTube (11 karakter) dari URL atau id mentah.
///
/// Mendukung `youtube.com/watch?v=`, `youtu.be/`, `/shorts/`, `/embed/`,
/// `/live/`, dan id langsung. Null kalau tidak dikenali.
String? parseYoutubeVideoId(String input) {
  final idPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
  final text = input.trim();
  if (idPattern.hasMatch(text)) return text;

  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null) return null;
  final host = uri.host.toLowerCase().replaceFirst('www.', '').replaceFirst('m.', '');

  String? candidate;
  if (host == 'youtu.be') {
    candidate = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
  } else if (host == 'youtube.com' || host == 'music.youtube.com' || host == 'youtube-nocookie.com') {
    candidate = uri.queryParameters['v'];
    if (candidate == null && uri.pathSegments.length >= 2) {
      const prefixes = {'shorts', 'embed', 'live', 'v'};
      if (prefixes.contains(uri.pathSegments.first)) candidate = uri.pathSegments[1];
    }
  }
  if (candidate == null || !idPattern.hasMatch(candidate)) return null;
  return candidate;
}
