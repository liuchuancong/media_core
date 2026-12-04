// A diagnostic harness, not production code: stdout printing is its output,
// names mirror mpv's own C API (event_id, reply_userdata, log_level), and
// the probes read raw dynamic JSON off mpv's properties. The style lints a
// production package rightly asks for do not apply here.
// ignore_for_file: avoid_print, avoid_dynamic_calls, prefer_foreach
// ignore_for_file: cascade_invocations, non_constant_identifier_names
// ignore_for_file: discarded_futures, always_put_required_named_parameters_first
// ignore_for_file: avoid_redundant_argument_values
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const String dllPath =
    r'D:\flutter\pure_live\apps\pure_live\build\windows\x64\runner\Debug\libmpv-2.dll';

// Verbatim from the failing session's log (2026-12-04 00:57-01:00 session).
const String videoUrl =
    'https://upos-sz-mirrorbd.bilivideo.com/upgcxcode/85/84/43457118485/43457118485-1-30080.m4s?'
    'e=ig8euxZM2rNcNbdlhoNvNC8BqJIzNbfqXBvEqxTEto8BTrNvN0GvT90W5JZMkX_YN0MvXg8gNEV4NC8xNEV4N03eN0B5tZlqNxTEto8BTrNvNeZVuJ10Kj_g2UB02J0mN0B5tZlqNCNEto8BTrNvNC7MTX502C8f2jmMQJ6mqF2fka1mqx6gqj0eN0B599M='
    '&platform=pc&deadline=1796353212&uipk=5&gen=playurlv3&os=bdbv&og=hw&mid=22836336&nbs=1&oi=22348587'
    '&trid=05796f4d3b6243608e0bab6a426617cu&upsig=1a5695e379d7cff6c28d4c33d0beb3c1'
    '&uparams=e,platform,deadline,uipk,gen,os,og,mid,nbs,oi,trid&bvc=vod&nettype=0&bw=4445761&lrs=-1'
    '&V=v3.1.4.0&dl=0&f=u_0_0&qn_dyeid=f0d1fc8a548cab9600653fdc6b12109c&agrr=1&buvid=&build=0&orderid=0,3,';
const String audioUrl =
    'https://upos-sz-estgoss.bilivideo.com/upgcxcode/85/84/43457118485/43457118485-1-30280.m4s?'
    'e=ig8euxZM2rNcNbdlhoNvNC8BqJIzNbfqXBvEqxTEto8BTrNvN0GvT90W5JZMkX_YN0MvXg8gNEV4NC8xNEV4N03eN0B5tZlqNxTEto8BTrNvNeZVuJ10Kj_g2UB02J0mN0B5tZlqNCNEto8BTrNvNC7MTX502C8f2jmMQJ6mqF2fka1mqx6gqj0eN0B599M='
    '&mid=22836336&gen=playurlv3&os=estgoss&oi=22348587&deadline=1796353212&uipk=5&og=ali&nbs=1&platform=pc'
    '&trid=05796f4d3b6243608e0bab6a426617cu&upsig=755fdd0cb05e680f3f0c05f87db3136c'
    '&uparams=e,mid,gen,os,oi,deadline,uipk,og,nbs,platform,trid&bvc=vod&nettype=0&bw=204971&lrs=-1'
    '&V=v3.1.4.0&dl=0&f=u_0_0&qn_dyeid=f0d1fc8a548cab9600653fdc6b12109c&agrr=1&buvid=&build=0&orderid=0,3';

const String ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';
const String referer = 'https://www.bilibili.com/';

// mpv event ids (from mpv/client.h).
const int evLogMessage = 2;
const int evStartFile = 6;
const int evEndFile = 7;
const int evFileLoaded = 8;

final class MpvEvent extends Struct {
  @Int32()
  external int event_id;

  @Int32()
  external int error;

  @Int64()
  external int reply_userdata;

  external Pointer<Void> data;
}

final class MpvEventLogMessage extends Struct {
  external Pointer<Utf8> prefix;

  external Pointer<Utf8> level;

  external Pointer<Utf8> text;

  @Uint32()
  external int log_level;
}

final class MpvEventEndFile extends Struct {
  @Int32()
  external int reason;

  @Int32()
  external int error;
}

class Mpv {
  Mpv(this._lib, {this.fullLog = false}) {
    _create = _lib
        .lookup<NativeFunction<Pointer<Void> Function()>>('mpv_create')
        .asFunction<Pointer<Void> Function()>();
    _initialize = _lib
        .lookup<NativeFunction<Int32 Function(Pointer<Void>)>>('mpv_initialize')
        .asFunction<int Function(Pointer<Void>)>();
    _command = _lib
        .lookup<NativeFunction<Int32 Function(Pointer<Void>, Pointer<Pointer<Utf8>>)>>('mpv_command')
        .asFunction<int Function(Pointer<Void>, Pointer<Pointer<Utf8>>)>();
    _setProperty = _lib
        .lookup<NativeFunction<Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)>>('mpv_set_property_string')
        .asFunction<int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)>();
    _getProperty = _lib
        .lookup<NativeFunction<Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>)>>('mpv_get_property_string')
        .asFunction<Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>)>();
    _free = _lib.lookup<NativeFunction<Void Function(Pointer<Utf8>)>>('mpv_free').asFunction();
    _waitEvent = _lib
        .lookup<NativeFunction<Pointer<Void> Function(Pointer<Void>, Double)>>('mpv_wait_event')
        .asFunction<Pointer<Void> Function(Pointer<Void>, double)>();
    _requestLog = _lib
        .lookup<NativeFunction<Int32 Function(Pointer<Void>, Pointer<Utf8>)>>('mpv_request_log_messages')
        .asFunction<int Function(Pointer<Void>, Pointer<Utf8>)>();
    _errorString = _lib
        .lookup<NativeFunction<Pointer<Utf8> Function(Int32)>>('mpv_error_string')
        .asFunction<Pointer<Utf8> Function(int)>();
  }

  final DynamicLibrary _lib;

  /// Print every mpv log line instead of the filtered interesting bands.
  final bool fullLog;
  late final Pointer<Void> Function() _create;
  late final int Function(Pointer<Void>) _initialize;
  late final int Function(Pointer<Void>, Pointer<Pointer<Utf8>>) _command;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>) _setProperty;
  late final Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>) _getProperty;
  late final void Function(Pointer<Utf8>) _free;
  late final Pointer<Void> Function(Pointer<Void>, double) _waitEvent;
  late final int Function(Pointer<Void>, Pointer<Utf8>) _requestLog;
  late final Pointer<Utf8> Function(int) _errorString;

  late final Pointer<Void> handle;

  void create() {
    handle = _create();
    if (handle.address == 0) {
      throw StateError('mpv_create failed');
    }
  }

  void init() {
    final e = _initialize(handle);
    if (e != 0) throw StateError('mpv_initialize: ${_err(e)}');
    final level = 'v'.toNativeUtf8();
    _requestLog(handle, level);
    calloc.free(level);
  }

  String _err(int code) => _errorString(code).toDartString();

  void setProperty(String name, String value, {bool quiet = false}) {
    final n = name.toNativeUtf8();
    final v = value.toNativeUtf8();
    final e = _setProperty(handle, n, v);
    calloc.free(n);
    calloc.free(v);
    if (e != 0) print('  !! setProperty($name, ...) -> ${_err(e)}');
  }

  String? getProperty(String name) {
    final n = name.toNativeUtf8();
    final p = _getProperty(handle, n);
    calloc.free(n);
    if (p.address == 0) return null;
    final s = p.toDartString();
    _free(p);
    return s;
  }

  void command(List<String> args, {bool log = true}) {
    final ptrs = <Pointer<Utf8>>[
      for (final a in args) a.toNativeUtf8(),
      Pointer<Utf8>.fromAddress(0),
    ];
    final array = calloc<Pointer<Utf8>>(ptrs.length);
    for (var i = 0; i < ptrs.length; i++) {
      array[i] = ptrs[i];
    }
    final e = _command(handle, array);
    for (final p in ptrs) {
      calloc.free(p);
    }
    calloc.free(array);
    if (log || e != 0) print('  cmd ${args.take(3).join(' ')}${args.length > 3 ? ' …' : ''} -> ${e == 0 ? 'ok' : _err(e)}');
  }

  void pump() {
    while (true) {
      final ev = _waitEvent(handle, 0);
      final e = ev.cast<MpvEvent>();
      final id = e.ref.event_id;
      if (id == 0) return;
      if (id == evLogMessage) {
        final m = e.ref.data.cast<MpvEventLogMessage>();
        final prefix = m.ref.prefix.toDartString();
        final text = m.ref.text.toDartString().trim();
        final interesting = prefix == 'cplayer' ||
            prefix == 'demux' ||
            prefix == 'lavf' ||
            prefix == 'file' ||
            prefix == 'stream' ||
            prefix == 'cmd' ||
            prefix == 'mconfig' ||
            text.contains('audio-add') ||
            text.contains('http-header') ||
            text.contains('user-agent');
        if (fullLog || interesting) {
          print('    [${m.ref.level.toDartString()}] $prefix: $text');
        }
      } else if (id == evStartFile) {
        print('    [event] start-file');
      } else if (id == evFileLoaded) {
        print('    [event] file-loaded');
      } else if (id == evEndFile) {
        final f = e.ref.data.cast<MpvEventEndFile>();
        print('    [event] end-file reason=${f.ref.reason} error=${f.ref.error} (${_err(f.ref.error)})');
      }
    }
  }

  void dispose() {
    final terminate = _lib
        .lookup<NativeFunction<Void Function(Pointer<Void>)>>('mpv_terminate_destroy')
        .asFunction<void Function(Pointer<Void>)>();
    terminate(handle);
  }
}

HttpServer? echoServer;
final List<String> echoSeen = <String>[];

Future<void> startEcho() async {
  echoServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  echoServer!.listen((request) {
    final uaSent = request.headers.value(HttpHeaders.userAgentHeader) ?? '(none)';
    final refererSent = request.headers.value(HttpHeaders.refererHeader) ?? '(none)';
    final lines = <String>[
      'ECHO ${request.method} ${request.uri.path}',
      'ECHO-UA $uaSent',
      'ECHO-REF $refererSent',
    ];
    echoSeen.addAll(lines);
    final hasRange = request.headers.value(HttpHeaders.rangeHeader) != null;
    final body = Uint8List(256 * 1024);
    final status = hasRange ? 206 : 200;
    request.response.statusCode = status;
    if (hasRange) {
      request.response.headers.set('content-range', 'bytes 0-262143/262144');
    }
    request.response.headers.set('content-type', 'application/octet-stream');
    request.response.add(body);
    request.response.close().then((_) {
      for (final line in lines) {
        print('    $line');
      }
    });
  });
  print('--- echo server on http://127.0.0.1:${echoServer!.port}/audio.m4s');
}

/// media_kit's NativePlayer init property table (real.dart), as the app runs it.
void applyMediaKitInitProperties(Mpv mpv) {
  final bufferSize = (32 * 1024 * 1024).toString();
  const protocolWhitelist = 'udp,rtp,tcp,tls,data,file,http,https,crypto';
  final mkProperties = <String, String>{
    'idle': 'yes',
    'pause': 'yes',
    'keep-open': 'yes',
    'audio-display': 'no',
    'network-timeout': '5',
    'scale': 'bilinear',
    'dscale': 'bilinear',
    'dither': 'no',
    'cache': 'yes',
    'hr-seek': 'yes',
    'hr-seek-framedrop': 'no',
    'osc': 'no',
    'osd-level': '0',
    'demuxer-max-bytes': bufferSize,
    'demuxer-max-back-bytes': bufferSize,
    'demuxer-lavf-o':
        'seg_max_retry=5,strict=experimental,allowed_extensions=ALL,protocol_whitelist=[$protocolWhitelist]',
    'sub-ass': 'no',
    'sub-visibility': 'no',
    'secondary-sub-visibility': 'no',
  };
  mkProperties.forEach((name, value) => mpv.setProperty(name, value, quiet: true));
}

/// The adapter's `_applyTrackNetworkHeaders`, verbatim mechanics: user-agent
/// via its own option, everything else as clr + per-entry append.
void applyTrackHeaders(Mpv mpv) {
  mpv.setProperty('user-agent', ua);
  mpv.command(<String>['change-list', 'http-header-fields', 'clr', ''], log: false);
  mpv.command(<String>['change-list', 'http-header-fields', 'append', 'referer: $referer'], log: false);
}

/// media_kit's on_load hook equivalent: the per-Media header array as a set.
void applyHookHeaders(Mpv mpv) {
  mpv.command(<String>['change-list', 'http-header-fields', 'clr', ''], log: false);
  mpv.command(<String>['change-list', 'http-header-fields', 'append', 'user-agent: $ua'], log: false);
  mpv.command(<String>['change-list', 'http-header-fields', 'append', 'referer: $referer'], log: false);
}

bool trackListHasExternalAudio(Mpv mpv) {
  final raw = mpv.getProperty('track-list');
  if (raw == null) return false;
  try {
    final decoded = jsonDecode(raw);
    return decoded is List &&
        decoded.any((entry) => entry is Map && entry['type'] == 'audio' && entry['external'] == true);
  } on FormatException {
    return false;
  }
}

/// The full variant flow. Returns a one-line verdict.
Future<String> runVariant({
  required String name,
  required bool headersBeforeLoad,
  required bool hookPhase,
  bool streamLavfHeaders = false,
  bool alsoSetUaOption = false,
  required String audioUrlFor,
  String? videoUrlFor,
  bool fullLog = false,
}) async {
  final primaryUrl = videoUrlFor ?? videoUrl;
  print('=== VARIANT $name (audio: ${Uri.parse(audioUrlFor).host})');
  echoSeen.clear();
  final mpv = Mpv(DynamicLibrary.open(dllPath), fullLog: fullLog);
  mpv.create();
  mpv.setProperty('terminal', 'no', quiet: true);
  mpv.setProperty('vid', 'auto', quiet: true);
  mpv.setProperty('pause', 'yes', quiet: true);
  mpv.init();
  applyMediaKitInitProperties(mpv);

  // The adapter's onBeforeOpen side-channel reset runs when a previous
  // composite used them; a fresh player's first open skips it, but the
  // failing session's player was reused, so mirror the reset either way.
  mpv.setProperty('user-agent', 'libmpv', quiet: true);
  mpv.command(<String>['change-list', 'http-header-fields', 'clr', ''], log: false);

  if (headersBeforeLoad) applyHookHeaders(mpv);
  if (alsoSetUaOption) mpv.setProperty('user-agent', ua);
  mpv.command(<String>['loadfile', primaryUrl], log: false);
  if (!headersBeforeLoad && hookPhase) applyHookHeaders(mpv);

  // The adapter's barrier: track-list/count > 0.
  final sw = Stopwatch()..start();
  var count = 0;
  while (count == 0 && sw.elapsedMilliseconds < 15000) {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    mpv.pump();
    count = int.tryParse(mpv.getProperty('track-list/count') ?? '') ?? 0;
  }
  if (count == 0) {
    print('  !! primary video never opened; variant invalid');
    mpv.dispose();
    return 'RESULT $name: INVALID (primary never opened)';
  }
  print('  primary track-list/count=$count after ${sw.elapsedMilliseconds}ms');

  if (hookPhase) applyTrackHeaders(mpv);
  if (streamLavfHeaders) {
    mpv.setProperty('stream-lavf-o', 'user_agent=$ua,referer=$referer');
  }

  mpv.command(<String>['audio-add', audioUrlFor, 'select', 'mp4a.40.2', 'auto']);

  var attachedAt = -1;
  sw.reset();
  while (sw.elapsedMilliseconds < 20000) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    mpv.pump();
    if (attachedAt < 0 && trackListHasExternalAudio(mpv)) {
      attachedAt = sw.elapsedMilliseconds;
      print('  external audio track APPEARED at ${attachedAt}ms');
    }
    if (attachedAt >= 0 && sw.elapsedMilliseconds > attachedAt + 2000) break;
  }

  final raw = mpv.getProperty('track-list');
  final externalCount = raw == null
      ? 0
      : (jsonDecode(raw) as List? ?? const []).where((e) => e is Map && e['type'] == 'audio' && e['external'] == true).length;
  final echoRequests = echoSeen.where((line) => line.startsWith('ECHO ')).length;
  final echoUa = echoSeen.where((line) => line.startsWith('ECHO-UA ')).map((l) => l.substring(8)).toList();
  final echoRef = echoSeen.where((line) => line.startsWith('ECHO-REF ')).map((l) => l.substring(9)).toList();
  final verdict = StringBuffer('RESULT $name: ${attachedAt >= 0 ? 'ATTACHED at ${attachedAt}ms' : 'NOT-ATTACHED'}');
  if (audioUrlFor.startsWith('http://127.0.0.1')) {
    final uaSent = echoUa.isNotEmpty && echoUa.every((v) => v == ua);
    final refererSent = echoRef.isNotEmpty && echoRef.every((v) => v == referer);
    verdict.write(' echoRequests=$echoRequests uaSent=$uaSent(${echoUa.take(1).join()}) refererSent=$refererSent(${echoRef.take(1).join()})');
  } else {
    verdict.write(' externalAudioTracks=$externalCount');
  }
  print('  $verdict');
  print('  final track-list: ${raw ?? '(null)'}');
  mpv.dispose();
  return verdict.toString();
}

Future<Map<String, dynamic>?> fetchFreshPlayurl() async {
  final client = HttpClient();
  client.userAgent = ua;
  final req = await client.getUrl(
    Uri.https('api.bilibili.com', '/x/player/playurl', {
      'bvid': 'BV17dWx6PEEJ',
      'cid': '43457118485',
      'qn': '127',
      'fnval': '4048',
      'fnver': '0',
      'fourk': '1',
      'platform': 'pc',
      'otype': 'json',
    }),
  );
  req.headers.set('Referer', referer);
  final res = await req.close();
  final body = await utf8.decodeStream(res);
  client.close();
  final decoded = jsonDecode(body) as Map<String, dynamic>;
  if (decoded['code'] != 0) {
    print('  !! fresh playurl failed: ${decoded['code']} ${decoded['message']}');
    return null;
  }
  return decoded;
}

Future<void> main(List<String> args) async {
  await startEcho();
  final results = <String>[];
  final quick = args.contains('quick');

  final echoAudio = 'http://127.0.0.1:${echoServer!.port}/audio.m4s';

  if (quick) {
    results.add(
      await runVariant(name: 'A-real', headersBeforeLoad: false, hookPhase: true, audioUrlFor: audioUrl, fullLog: true),
    );
    results.add(
      await runVariant(name: 'B-real', headersBeforeLoad: true, hookPhase: true, audioUrlFor: audioUrl, fullLog: true),
    );
    await echoServer?.close(force: true);
    print('=== SUMMARY');
    for (final line in results) {
      print(line);
    }
    return;
  }

  if (args.contains('dup')) {
    // F: the app's exact wire state — user-agent BOTH as the option and as
    // an http-header-fields entry (what media_kit's load hook leaves behind).
    // G: user-agent only as the header entry, option untouched (what a plain
    // media_kit source sends).
    results.add(
      await runVariant(
        name: 'F-dup-real',
        headersBeforeLoad: true,
        hookPhase: false,
        alsoSetUaOption: true,
        audioUrlFor: audioUrl,
      ),
    );
    results.add(
      await runVariant(
        name: 'G-fields-only-real',
        headersBeforeLoad: true,
        hookPhase: false,
        alsoSetUaOption: false,
        audioUrlFor: audioUrl,
      ),
    );
    await echoServer?.close(force: true);
    print('=== SUMMARY');
    for (final line in results) {
      print(line);
    }
    return;
  }

  if (args.contains('proxy')) {
    // Route both essences through the header-logging proxy so every refused
    // fetch can be attributed: missing headers in mpv's request vs the CDN
    // refusing a well-formed one.
    const proxyBase = 'http://127.0.0.1:8760/p?u=';
    final proxiedVideo = '$proxyBase${Uri.encodeComponent(videoUrl)}';
    final proxiedAudio = '$proxyBase${Uri.encodeComponent(audioUrl)}';
    for (var i = 1; i <= 4; i++) {
      results.add(
        await runVariant(
          name: 'A-proxy$i',
          headersBeforeLoad: false,
          hookPhase: true,
          audioUrlFor: proxiedAudio,
          videoUrlFor: proxiedVideo,
        ),
      );
    }
    results.add(
      await runVariant(
        name: 'B-proxy',
        headersBeforeLoad: true,
        hookPhase: true,
        audioUrlFor: proxiedAudio,
        videoUrlFor: proxiedVideo,
      ),
    );
    await echoServer?.close(force: true);
    print('=== SUMMARY');
    for (final line in results) {
      print(line);
    }
    return;
  }

  if (args.contains('loop')) {    for (var i = 1; i <= 5; i++) {
      results.add(
        await runVariant(name: 'A-loop$i', headersBeforeLoad: false, hookPhase: true, audioUrlFor: audioUrl, fullLog: true),
      );
    }
    await echoServer?.close(force: true);
    print('=== SUMMARY');
    for (final line in results) {
      print(line);
    }
    return;
  }

  results.add(
    await runVariant(name: 'A-echo', headersBeforeLoad: false, hookPhase: true, audioUrlFor: echoAudio),
  );
  results.add(
    await runVariant(name: 'B-echo', headersBeforeLoad: true, hookPhase: true, audioUrlFor: echoAudio),
  );
  results.add(await runVariant(name: 'A-real', headersBeforeLoad: false, hookPhase: true, audioUrlFor: audioUrl));
  results.add(await runVariant(name: 'B-real', headersBeforeLoad: true, hookPhase: true, audioUrlFor: audioUrl));
  results.add(
    await runVariant(
      name: 'C-real',
      headersBeforeLoad: false,
      hookPhase: true,
      streamLavfHeaders: true,
      audioUrlFor: audioUrl,
    ),
  );

  // E-real: same failing URL, host swapped to the video's mirror edge — the
  // signature rides in the query, bilibili's upos edges are host-agnostic.
  final audioMirror = audioUrl.replaceFirst('upos-sz-estgoss.bilivideo.com', 'upos-sz-mirrorbd.bilivideo.com');
  results.add(await runVariant(name: 'E-real', headersBeforeLoad: false, hookPhase: true, audioUrlFor: audioMirror));

  // D-real: fresh anonymous signatures, same BV/cid.
  final fresh = await fetchFreshPlayurl();
  if (fresh != null) {
    final dash = fresh['data']['dash'] as Map<String, dynamic>;
    final audio = (dash['audio'] as List).first as Map<String, dynamic>;
    final freshAudio = (audio['base_url'] ?? audio['baseUrl']) as String;
    print('  fresh audio host: ${Uri.parse(freshAudio).host}');
    results.add(await runVariant(name: 'D-real', headersBeforeLoad: true, hookPhase: true, audioUrlFor: freshAudio));
  } else {
    results.add('RESULT D-real: SKIPPED (playurl failed)');
  }

  await echoServer?.close(force: true);
  print('=== SUMMARY');
  for (final line in results) {
    print(line);
  }
}
