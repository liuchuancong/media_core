// A diagnostic harness, not production code: stdout printing is its output,
// names mirror mpv's own C API (event_id, reply_userdata, log_level), and
// the probes read raw dynamic JSON off mpv's properties. The style lints a
// production package rightly asks for do not apply here.
// ignore_for_file: avoid_print, avoid_dynamic_calls, prefer_foreach
// ignore_for_file: cascade_invocations, non_constant_identifier_names, unnecessary_parenthesis
// Usage: dart run repro_dash_audio.dart [--no-headers]
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

const String dllPath =
    r'D:\flutter\pure_live\apps\pure_live\build\windows\x64\runner\Debug\libmpv-2.dll';

// mpv event ids (from mpv/client.h).
const int evLogMessage = 2;
const int evStartFile = 6;
const int evEndFile = 7;
const int evFileLoaded = 8;
const int evPropertyChange = 22;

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

final class MpvEventProperty extends Struct {
  external Pointer<Utf8> name;

  @Int32()
  external int format;

  external Pointer<Void> data;
}

class Mpv {
  Mpv(this._lib) {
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
    _clientVersion = _lib
        .lookup<NativeFunction<Int64 Function()>>('mpv_client_api_version')
        .asFunction<int Function()>();
  }

  final DynamicLibrary _lib;
  late final Pointer<Void> Function() _create;
  late final int Function(Pointer<Void>) _initialize;
  late final int Function(Pointer<Void>, Pointer<Pointer<Utf8>>) _command;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>) _setProperty;
  late final Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>) _getProperty;
  late final void Function(Pointer<Utf8>) _free;
  late final Pointer<Void> Function(Pointer<Void>, double) _waitEvent;
  late final int Function(Pointer<Void>, Pointer<Utf8>) _requestLog;
  late final Pointer<Utf8> Function(int) _errorString;
  late final int Function() _clientVersion;

  late final Pointer<Void> handle;

  void create() {
    final v = _clientVersion();
    print('libmpv client api version: ${(v >> 16)}.${v & 0xFFFF}');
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

  void setProperty(String name, String value) {
    final n = name.toNativeUtf8();
    final v = value.toNativeUtf8();
    final e = _setProperty(handle, n, v);
    calloc.free(n);
    calloc.free(v);
    if (e != 0) print('  setProperty($name) -> ${_err(e)}');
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
    if (log || e != 0) print('  command ${args.join(' ')} -> ${e == 0 ? 'ok' : _err(e)}');
  }

  /// Drains queued events without blocking; prints logs and notable events.
  void pump() {
    while (true) {
      final ev = _waitEvent(handle, 0);
      final e = ev.cast<MpvEvent>();
      final id = e.ref.event_id;
      if (id == 0) return;
      if (id == evLogMessage) {
        final m = e.ref.data.cast<MpvEventLogMessage>();
        print('    [mpv/${m.ref.level.toDartString()}] '
            '${m.ref.prefix.toDartString()}: ${m.ref.text.toDartString().trim()}');
      } else if (id == evStartFile) {
        print('    [event] start-file');
      } else if (id == evFileLoaded) {
        print('    [event] file-loaded');
      } else if (id == evEndFile) {
        final f = e.ref.data.cast<MpvEventEndFile>();
        print('    [event] end-file reason=${f.ref.reason} error=${f.ref.error} (${_err(f.ref.error)})');
      } else if (id == evPropertyChange) {
        final p = e.ref.data.cast<MpvEventProperty>();
        print('    [event] property-change ${p.ref.name.toDartString()}');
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

Future<Map<String, dynamic>> fetchPlayurl(String bvid, String cid) async {
  final client = HttpClient();
  client.userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';
  final req = await client.getUrl(
    Uri.parse('https://api.bilibili.com/x/player/playurl?bvid=$bvid&cid=$cid&fnval=16&qn=32'),
  );
  req.headers.set('Referer', 'https://www.bilibili.com/');
  final res = await req.close();
  final body = await utf8.decodeStream(res);
  client.close();
  return jsonDecode(body) as Map<String, dynamic>;
}

Future<void> main(List<String> args) async {
  final useHeaders = !args.contains('--no-headers');
  final data = await fetchPlayurl('BV1GJ411x7h7', '137649199');
  if (data['code'] != 0) {
    stderr.writeln('playurl failed: ${data['code']} ${data['message']}');
    exitCode = 2;
    return;
  }
  final dash = data['data']['dash'] as Map<String, dynamic>;
  final videoUrl = (dash['video'][0]['base_url'] ?? dash['video'][0]['baseUrl']) as String;
  final audioUrl = (dash['audio'][0]['base_url'] ?? dash['audio'][0]['baseUrl']) as String;
  String clip(String u) => u.length > 100 ? u.substring(0, 100) : u;
  print('video: ${clip(videoUrl)}');
  print('audio: ${clip(audioUrl)}');

  final mpv = Mpv(DynamicLibrary.open(dllPath));
  mpv.create();
  mpv.setProperty('terminal', 'no');
  mpv.setProperty('vid', 'auto');
  mpv.setProperty('pause', 'yes'); // the kernel opens paused, then plays
  mpv.init();

  // media_kit 1.2.6 NativePlayer init property table (real.dart), verbatim.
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
    'cache-on-disk': 'yes',
    'hr-seek': 'yes',
    'hr-seek-framedrop': 'no',
    'correct-downscaling': 'no',
    'linear-downscaling': 'no',
    'sigmoid-upscaling': 'no',
    'hdr-compute-peak': 'no',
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
  mkProperties.forEach(mpv.setProperty);

  // Production sequence from _applyTrackNetworkHeaders: global user-agent +
  // change-list clr + per-entry append, exactly what media_kit's on_load hook
  // would set for the primary but never for external files.
  const referer = 'https://www.bilibili.com/';
  const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';
  if (useHeaders) {
    mpv.setProperty('user-agent', ua);
    mpv.command(['change-list', 'http-header-fields', 'clr', ''], log: false);
    mpv.command(['change-list', 'http-header-fields', 'append', 'Referer: $referer'], log: false);
  } else {
    print('--- running WITHOUT headers');
  }

  mpv.command(['loadfile', videoUrl]);

  // Barrier: wait for track-list/count > 0 like the adapter does.
  final sw = Stopwatch()..start();
  var count = 0;
  while (count == 0 && sw.elapsedMilliseconds < 15000) {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    mpv.pump();
    count = int.tryParse(mpv.getProperty('track-list/count') ?? '') ?? 0;
  }
  print('--- primary track-list/count = $count after ${sw.elapsedMilliseconds} ms');
  print('--- http-header-fields = ${mpv.getProperty('http-header-fields')}');
  print('--- user-agent = ${mpv.getProperty('user-agent')}');

  // Production audio-add command shape.
  mpv.command(['audio-add', audioUrl, 'select', 'audio', 'auto']);

  // Verify window: 8 s like the adapter, plus a longer grace to 16 s.
  sw.reset();
  while (sw.elapsedMilliseconds < 16000) {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    mpv.pump();
    final n = int.tryParse(mpv.getProperty('track-list/count') ?? '') ?? 0;
    if (n != count) {
      count = n;
      print('--- track-list/count now $count at ${sw.elapsedMilliseconds} ms');
    }
  }
  print('--- final track-list/count = ${mpv.getProperty('track-list/count')}');
  print('--- track-list = ${mpv.getProperty('track-list')}');
  mpv.dispose();
}
