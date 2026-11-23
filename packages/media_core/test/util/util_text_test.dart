import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/src/util/library.dart';

void main() {
  group('UriUtils', () {
    test('parse forgives blank input and trims the rest', () {
      expect(UriUtils.parse(null), isNull);
      expect(UriUtils.parse('   '), isNull);
      expect(UriUtils.parse('  https://a.tv/live  ')!.host, 'a.tv');
      expect(UriUtils.isValid('https://a.tv'), isTrue);
      expect(UriUtils.isValid(''), isFalse);
    });

    test('scheme flags read their own rows', () {
      expect(UriUtils.isHttp('http://a.tv'), isTrue);
      expect(UriUtils.isHttp('https://a.tv'), isTrue);
      expect(UriUtils.isHttp('rtmp://a.tv'), isFalse);
      expect(UriUtils.isHttps('https://a.tv'), isTrue);
      expect(UriUtils.isHttps('http://a.tv'), isFalse);
      expect(UriUtils.isNetwork('rtmp://a.tv/live'), isTrue);
      expect(UriUtils.isNetwork('rtmps://a.tv/live'), isTrue); // TLS variants are network rows too
      expect(UriUtils.isNetwork('srt://a.tv'), isTrue);
      expect(UriUtils.isNetwork('ftp://a.tv/file.mp4'), isTrue);
      expect(UriUtils.isNetwork('file:///c:/movie.mkv'), isFalse);
      expect(UriUtils.scheme('HTTPS://a.tv'), 'https'); // Uri lower-cases schemes
      expect(UriUtils.host('https://a.tv:8080/x'), 'a.tv');
      expect(UriUtils.port('https://a.tv:8080/x'), 8080);
      expect(UriUtils.port('https://a.tv/x'), 443); // Uri answers the scheme's default port
      expect(UriUtils.path('https://a.tv/live/1'), '/live/1');
    });

    test('query readers and surgeries', () {
      const url = 'https://a.tv/live?token=abc&rate=2';

      expect(UriUtils.queryParameters(url), {'token': 'abc', 'rate': '2'});
      expect(UriUtils.query(url, 'token'), 'abc');
      expect(UriUtils.query(url, 'missing'), isNull);

      expect(UriUtils.addQuery(url, 'token', 'new'), 'https://a.tv/live?token=new&rate=2'); // replace, not duplicate
      expect(UriUtils.addQuery('https://a.tv/live', 'k', 'v w'), 'https://a.tv/live?k=v+w'); // the surgery re-encodes
      expect(UriUtils.addQueries(url, {'extra': '1'}), 'https://a.tv/live?token=abc&rate=2&extra=1');
      expect(UriUtils.removeQuery(url, 'rate'), 'https://a.tv/live?token=abc');
      expect(UriUtils.addQuery('http://a.tv:bad/x', 'k', 'v'), 'http://a.tv:bad/x'); // unparseable: untouched
    });

    test('extension reads the file name, not the whole path', () {
      expect(UriUtils.extension('https://a.tv/video.ts'), 'ts');
      expect(UriUtils.extension('https://a.tv/v1.2/name'), isNull); // a dot in a directory is not an extension
      expect(UriUtils.extension('https://a.tv/name.'), isNull);
      expect(UriUtils.extension('https://a.tv/'), isNull);
      expect(UriUtils.fileName('https://a.tv/dir/movie.mkv'), 'movie.mkv');
      expect(UriUtils.fileName('https://a.tv/dir/'), isNull); // trailing slash: no file
    });

    test('fragment, query strip, normalize and credentials', () {
      expect(UriUtils.removeFragment('https://a.tv/x#frag'), 'https://a.tv/x');
      expect(UriUtils.removeQueryParameters('https://a.tv/x?token=abc'), 'https://a.tv/x');
      expect(UriUtils.normalize('https://a.tv/a/../b'), 'https://a.tv/b');
      expect(UriUtils.encode('a b&c'), 'a%20b%26c');
      expect(UriUtils.decode('a%20b%26c'), 'a b&c');
      expect(UriUtils.join('https://a.tv/base/', 'live'), 'https://a.tv/base/live');

      const credentialed = 'https://user:pass@a.tv/live';
      expect(UriUtils.hasCredentials(credentialed), isTrue);
      expect(UriUtils.hasCredentials('https://a.tv'), isFalse);
      expect(UriUtils.removeCredentials(credentialed), 'https://a.tv/live');
    });
  });

  group('StringUtils', () {
    test('null guards and blanks', () {
      expect(StringUtils.emptyIfNull(null), '');
      expect(StringUtils.isEmpty(null), isTrue);
      expect(StringUtils.isEmpty('  '), isFalse); // empty is about length
      expect(StringUtils.isBlank('  '), isTrue); // blank is about content
      expect(StringUtils.isNotEmpty('x'), isTrue);
      expect(StringUtils.trim('  x  '), 'x');
      expect(StringUtils.trim(null), '');
    });

    test('case helpers and shape conversions', () {
      expect(StringUtils.capitalize('hello'), 'Hello');
      expect(StringUtils.capitalize(''), '');
      expect(StringUtils.lowerFirst('Hello'), 'hello');
      expect(StringUtils.snakeCase('myPlayerWidget'), 'my_player_widget');
      expect(StringUtils.snakeCase('my player'), 'my_player');
      expect(StringUtils.kebabCase('myPlayerWidget'), 'my-player-widget');
      expect(StringUtils.camelCase('my_player_widget'), 'myPlayerWidget');
      expect(StringUtils.camelCase('my-player widget'), 'myPlayerWidget');
    });

    test('truncate keeps the suffix budget', () {
      expect(StringUtils.truncate('short', 10), 'short');
      expect(StringUtils.truncate('a very long title', 8), 'a ver...');
      expect(StringUtils.truncate('abcdef', 2), 'ab'); // no room for the suffix: hard cut
    });

    test('mask hides the middle and keeps the ends', () {
      expect(StringUtils.mask('sk-1234567890'), 'sk${'*' * 9}90'); // 13 chars: 2 shown, 9 hidden, 2 shown
      expect(StringUtils.mask('ab'), 'ab'); // nothing left to hide
    });

    test('parsers and emptiness helpers', () {
      expect(StringUtils.toInt('42'), 42);
      expect(StringUtils.toInt('x'), isNull);
      expect(StringUtils.toInt(null), isNull);
      expect(StringUtils.toDouble('1.5'), 1.5);
      expect(StringUtils.firstNotEmpty([null, '', ' ', 'real']), 'real');
      expect(StringUtils.firstNotEmpty([]), '');
      expect(StringUtils.joinNotEmpty(['a', null, 'b'], separator: '-'), 'a-b');
      expect(StringUtils.removeWhitespace(' a b\n c '), 'abc');
    });

    test('limitBytes counts UTF-8 bytes, not characters', () {
      expect(StringUtils.limitBytes('abcdef', 4), 'abcd');
      expect(StringUtils.limitBytes('abcdef', 100), 'abcdef');
      expect(StringUtils.limitBytes('abcdef', 0), '');
      expect(StringUtils.limitBytes('abcdef', -1), '');
      // Two CJK characters are six UTF-8 bytes: a four-byte budget fits one.
      expect(StringUtils.limitBytes('你好', 4), '你');
      expect(StringUtils.limitBytes('你好', 6), '你好');
      expect(StringUtils.limitBytes('你好', 5).length, 1); // never a torn half-character
    });
  });

  group('CookieUtils', () {
    test('parse splits pairs and keeps values that carry equals', () {
      expect(CookieUtils.parse('a=1; b=2'), {'a': '1', 'b': '2'});
      expect(CookieUtils.parse('token=abc=='), {'token': 'abc=='}); // base64 padding survives
      expect(CookieUtils.parse(' ;  ; a=1'), {'a': '1'}); // junk segments are skipped
      expect(CookieUtils.parse(null), isEmpty);
      expect(CookieUtils.parse('   '), isEmpty);
    });

    test('serialize, set, remove and merge round-trip', () {
      expect(CookieUtils.serialize({'a': '1', 'b': '2'}), 'a=1; b=2');
      expect(CookieUtils.serialize(null), '');
      expect(CookieUtils.set('a=1', 'b', '2'), 'a=1; b=2');
      expect(CookieUtils.set('a=1', 'a', '9'), 'a=9');
      expect(CookieUtils.remove('a=1; b=2', 'a'), 'b=2');
      expect(CookieUtils.merge('a=1', 'a=9; b=2'), 'a=9; b=2');
    });

    test('getters and counting', () {
      expect(CookieUtils.get('a=1; b=2', 'b'), '2');
      expect(CookieUtils.get('a=1', 'z'), isNull);
      expect(CookieUtils.contains('a=1', 'a'), isTrue);
      expect(CookieUtils.count('a=1; b=2'), 2);
      expect(CookieUtils.isEmpty(''), isTrue);
      expect(CookieUtils.isNotEmpty('a=1'), isTrue);
    });

    test('header shapes', () {
      expect(CookieUtils.toHeaders('a=1'), {'Cookie': 'a=1'});
      expect(CookieUtils.toHeaders(null), isEmpty);
      expect(CookieUtils.fromMap({'a': '1'}), {'Cookie': 'a=1'});
      expect(CookieUtils.fromMap(null), isEmpty);
    });

    test('parseSetCookie drops the attributes and keeps the value', () {
      expect(CookieUtils.parseSetCookie(['session=abc; Path=/; HttpOnly']), {'session': 'abc'});
      expect(CookieUtils.parseSetCookie(['a=1; Path=/', 'b=2']), {'a': '1', 'b': '2'});
      expect(CookieUtils.parseSetCookie(null), isEmpty);
      expect(CookieUtils.parseSetCookie(['garbage']), isEmpty);
    });

    test('quote helpers and value codecs', () {
      expect(CookieUtils.unquote('"quoted"'), 'quoted');
      expect(CookieUtils.unquote('plain'), 'plain');
      expect(CookieUtils.quote('plain'), '"plain"');
      expect(CookieUtils.quote('"already"'), '"already"');
      expect(CookieUtils.encodeValue('a b'), 'a%20b');
      expect(CookieUtils.decodeValue('a%20b'), 'a b');
    });
  });

  group('HeaderUtils', () {
    test('parse and serialize', () {
      expect(HeaderUtils.parse(['Content-Type: application/json', 'Accept: text/html']), {
        'Content-Type': 'application/json',
        'Accept': 'text/html',
      });
      expect(HeaderUtils.parse(['broken-line', ':no-key']), isEmpty);
      expect(HeaderUtils.serialize({'A': '1'}), ['A: 1']);
      expect(HeaderUtils.serialize(null), isEmpty);
    });

    test('get is case-insensitive, set replaces across spellings', () {
      final headers = {'Content-Type': 'application/json'};

      expect(HeaderUtils.get(headers, 'content-type'), 'application/json');
      expect(HeaderUtils.get(headers, 'CONTENT-TYPE'), 'application/json');
      expect(HeaderUtils.get(null, 'any'), isNull);
      expect(HeaderUtils.contains(headers, 'content-type'), isTrue);

      final replaced = HeaderUtils.set(headers, 'CONTENT-TYPE', 'text/plain');

      expect(replaced, {'CONTENT-TYPE': 'text/plain'}); // one row, new spelling wins
      expect(HeaderUtils.remove(headers, 'content-type'), isEmpty);
    });

    test('merge lets second win', () {
      expect(HeaderUtils.merge({'a': '1'}, {'a': '2', 'b': '3'}), {'a': '2', 'b': '3'});
      expect(HeaderUtils.normalize({'CONTENT-TYPE': 'x'}), {'content-type': 'x'});
    });

    test('the bearer reader forgives the scheme spelling', () {
      expect(HeaderUtils.bearerToken({'Authorization': 'Bearer abc'}), 'abc');
      expect(HeaderUtils.bearerToken({'Authorization': 'bearer abc'}), 'abc'); // RFC 7235: case-insensitive
      expect(HeaderUtils.bearerToken({'Authorization': 'BEARER abc '}), 'abc');
      expect(HeaderUtils.bearerToken({'Authorization': 'Basic abc'}), isNull);
      expect(HeaderUtils.bearerToken({}), isNull);
      expect(HeaderUtils.bearer('t'), {'Authorization': 'Bearer t'});
    });

    test('typed readers', () {
      final headers = {'Content-Type': 'application/json', 'Content-Length': '42', 'Content-Encoding': 'GZIP'};

      expect(HeaderUtils.contentType(headers), 'application/json');
      expect(HeaderUtils.contentLength(headers), 42);
      expect(HeaderUtils.contentLength({'Content-Length': 'x'}), isNull);
      expect(HeaderUtils.userAgent({'User-Agent': 'app/1'}), 'app/1');
      expect(HeaderUtils.authorization({'Authorization': 'Bearer t'}), 'Bearer t');
      expect(HeaderUtils.isJson(headers), isTrue);
      expect(HeaderUtils.isJson({'Content-Type': 'text/html'}), isFalse);
      expect(HeaderUtils.isText({'Content-Type': 'text/html'}), isTrue);
      expect(HeaderUtils.isCompressed(headers), isTrue); // GZIP upper-case still reads compressed
      expect(HeaderUtils.isCompressed({'Content-Encoding': 'identity'}), isFalse);
      expect(HeaderUtils.isCompressed({}), isFalse);
    });

    test('preset headers', () {
      expect(HeaderUtils.json(), {'Content-Type': 'application/json', 'Accept': 'application/json'});
      expect(HeaderUtils.formUrlEncoded(), {'Content-Type': 'application/x-www-form-urlencoded'});
    });
  });

  group('MimeUtils', () {
    test('lookup and classification', () {
      expect(MimeUtils.isVideo('movie.mp4'), isTrue);
      expect(MimeUtils.isVideo('movie.mp3'), isFalse);
      expect(MimeUtils.isAudio('song.mp3'), isTrue);
      expect(MimeUtils.isImage('pic.png'), isTrue);
      expect(MimeUtils.isApplication('data.json'), isTrue);
      expect(MimeUtils.isMedia('video/mp4'), isTrue);
      expect(MimeUtils.isMedia('text/plain'), isFalse);
      expect(MimeUtils.isPlayable('audio/mpeg'), isTrue);
      expect(MimeUtils.isPlayable(null), isFalse);
      expect(MimeUtils.fromFileName('clip.mkv'), 'video/x-matroska');
    });

    test('extension and fromExtension round-trip', () {
      expect(MimeUtils.fromExtension('mp4'), 'video/mp4');
      expect(MimeUtils.fromExtension('.mp4'), 'video/mp4'); // leading dot tolerated
      expect(MimeUtils.fromExtension('m3u8'), 'application/vnd.apple.mpegurl');
      expect(MimeUtils.fromExtension('nope'), isNull);

      expect(MimeUtils.extension('video/mp4'), '.mp4');
      expect(MimeUtils.extension('video/x-flv'), '.flv');
      expect(MimeUtils.extension('image/jpeg'), '.jpg');
      expect(MimeUtils.extension('application/octet-stream'), isNull);

      for (final ext in ['mp4', 'flv', 'webm', 'mkv', 'mp3', 'm4a', 'aac', 'jpg', 'png', 'json', 'xml', 'txt']) {
        expect(MimeUtils.extension(MimeUtils.fromExtension(ext)!), '.$ext');
      }
    });

    test('normalize and equals strip parameters and case', () {
      expect(MimeUtils.normalize('Video/MP4; charset=utf-8'), 'video/mp4');
      expect(MimeUtils.equals('video/mp4', 'VIDEO/MP4'), isTrue);
      expect(MimeUtils.equals('video/mp4', 'video/webm'), isFalse);
      expect(MimeUtils.equals(null, 'video/mp4'), isFalse);
    });

    test('defaultType falls back instead of crashing on null', () {
      expect(MimeUtils.defaultType('movie.mp4'), 'video/mp4');
      expect(MimeUtils.defaultType(null), 'application/octet-stream');
      expect(MimeUtils.defaultType('file.unknownext'), 'application/octet-stream');
    });
  });

  group('MediaFormatConstants', () {
    const backends = {
      'media_kit': (MediaKitFormats.supportedFormats, MediaKitFormats.supportedProtocols),
      'ijk': (IjkFormats.supportedFormats, IjkFormats.supportedProtocols),
      'better_player': (BetterPlayerFormats.supportedFormats, BetterPlayerFormats.supportedProtocols),
      'fvp': (FvpFormats.supportedFormats, FvpFormats.supportedProtocols),
    };

    const subtitleExtensions = {'vtt', 'srt', 'ass', 'sub'};

    test('every entry is a clean lowercase extension or scheme token', () {
      for (final entry in backends.entries) {
        final (formats, protocols) = entry.value;

        for (final format in formats) {
          expect(format, matches(RegExp(r'^[a-z0-9]+$')), reason: '${entry.key}: $format');
        }

        for (final protocol in protocols) {
          expect(protocol, matches(RegExp(r'^[a-z0-9]+$')), reason: '${entry.key}: $protocol');
        }
      }
    });

    test('no backend declares the same entry twice', () {
      for (final entry in backends.entries) {
        final (formats, protocols) = entry.value;

        expect(formats.length, formats.toSet().length, reason: entry.key);
        expect(protocols.length, protocols.toSet().length, reason: entry.key);
      }
    });

    test('subtitles are sidecar tracks and never source formats', () {
      for (final entry in backends.entries) {
        expect(entry.value.$1.intersection(subtitleExtensions), isEmpty, reason: entry.key);
      }
    });

    test('every backend speaks http and https', () {
      for (final entry in backends.entries) {
        expect(entry.value.$2, containsAll(['http', 'https']), reason: entry.key);
      }
    });

    test('the documented absences stay absent', () {
      // better_player: no ASF demuxer, no TLS-variant or SRT/FTP data
      // sources, and asset sources are mapped to null on purpose.
      expect(BetterPlayerFormats.supportedFormats.contains('wmv'), isFalse);
      expect(BetterPlayerFormats.supportedFormats.contains('m3u'), isFalse); // HLS manifests only as m3u8
      for (final protocol in ['rtmps', 'rtsps', 'srt', 'tcp', 'ftp', 'ftps', 'asset']) {
        expect(BetterPlayerFormats.supportedProtocols.contains(protocol), isFalse);
      }

      // ijk: trims mxf and the optional-library protocols.
      expect(IjkFormats.supportedFormats.contains('mxf'), isFalse);
      for (final protocol in ['srt', 'ftp', 'ftps']) {
        expect(IjkFormats.supportedProtocols.contains(protocol), isFalse);
      }

      // fvp: the adapter whitelist blocks the optional protocols.
      for (final protocol in ['srt', 'ftp', 'ftps']) {
        expect(FvpFormats.supportedProtocols.contains(protocol), isFalse);
      }

      // media_kit: local sources are scored on the same scale, so they are declared.
      expect(MediaKitFormats.supportedProtocols, containsAll(['file', 'asset']));
    });
  });
}
