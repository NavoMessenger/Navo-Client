//
//  link_preview.dart
//
//  Client-side link preview for the composer: extracts the last URL from the
//  draft and scrapes Open Graph metadata (title / description / image) the
//  way the official clients do before send. TDLib 1.8.65 has no
//  getWebPagePreview, so previews are fetched locally and the chosen URL is
//  attached via linkPreviewOptions when the message is sent.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class LinkPreview {
  const LinkPreview({
    required this.url,
    this.title = '',
    this.description = '',
    this.imageUrl = '',
  });

  final String url;
  final String title;
  final String description;
  final String imageUrl;

  bool get isEmpty =>
      title.trim().isEmpty && description.trim().isEmpty && imageUrl.isEmpty;
}

class LinkPreviewFetcher {
  LinkPreviewFetcher._();

  static final _urlPattern = RegExp(
    '(https?://[^\\s<>"\')\\]}]+)',
    caseSensitive: false,
  );

  /// Last URL in [text], with trailing punctuation stripped.
  static String? extractLastUrl(String text) {
    final matches = _urlPattern.allMatches(text).toList();
    if (matches.isEmpty) return null;
    var url = matches.last.group(1)?.trim() ?? '';
    url = url.replaceFirst(RegExp(r'[.,;:!?。，；：！？…]+$'), '');
    return url.isEmpty ? null : url;
  }

  static Future<LinkPreview?> fetch(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 5));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36',
      );
      request.headers.set(
        HttpHeaders.acceptHeader,
        'text/html,application/xhtml+xml',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      if (response.statusCode < 200 || response.statusCode >= 400) return null;
      final mime = response.headers.contentType?.mimeType ?? '';
      if (!mime.contains('text/html')) return null;
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 6));
      final html = body.length > 400000 ? body.substring(0, 400000) : body;
      return _parse(html, url);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static LinkPreview? _parse(String html, String baseUrl) {
    String meta(String property) {
      for (final pattern in [
        '<meta[^>]+(?:property|name)=["\']$property["\'][^>]*content=["\']([^"\']*)["\']',
        '<meta[^>]+content=["\']([^"\']*)["\'][^>]+(?:property|name)=["\']$property["\']',
      ]) {
        final m = RegExp(pattern, caseSensitive: false).firstMatch(html);
        if (m != null) {
          final v = m.group(1)?.trim() ?? '';
          if (v.isNotEmpty) return _decodeEntities(v);
        }
      }
      return '';
    }

    var title = meta('og:title');
    if (title.isEmpty) {
      final m = RegExp(
        '<title[^>]*>([^<]*)</title>',
        caseSensitive: false,
      ).firstMatch(html);
      title = m == null ? '' : _decodeEntities(m.group(1)?.trim() ?? '');
    }
    final description = meta('og:description');
    var image = meta('og:image');
    if (image.isNotEmpty && !image.startsWith('http')) {
      try {
        image = Uri.parse(baseUrl).resolve(image).toString();
      } catch (_) {}
    }

    final preview = LinkPreview(
      url: baseUrl,
      title: title,
      description: description,
      imageUrl: image,
    );
    return preview.isEmpty ? null : preview;
  }

  static String _decodeEntities(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ');
}
