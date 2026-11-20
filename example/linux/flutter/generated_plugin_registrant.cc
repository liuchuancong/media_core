//
//  Generated file. Do not edit.
//

// clang-format off

#include "generated_plugin_registrant.h"

#include <ffmpeg_kit_extended_flutter/ffmpeg_kit_extended_flutter_plugin.h>
#include <flutter_media_session/flutter_media_session_plugin.h>
#include <media_core_audio/media_core_audio_plugin.h>
#include <media_core_native/media_core_native_plugin.h>
#include <media_kit_video/media_kit_video_plugin.h>
#include <mpv_audio_kit/mpv_audio_kit_plugin.h>

void fl_register_plugins(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) ffmpeg_kit_extended_flutter_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "FfmpegKitExtendedFlutterPlugin");
  ffmpeg_kit_extended_flutter_plugin_register_with_registrar(ffmpeg_kit_extended_flutter_registrar);
  g_autoptr(FlPluginRegistrar) flutter_media_session_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "FlutterMediaSessionPlugin");
  flutter_media_session_plugin_register_with_registrar(flutter_media_session_registrar);
  g_autoptr(FlPluginRegistrar) media_core_audio_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "MediaCoreAudioPlugin");
  media_core_audio_plugin_register_with_registrar(media_core_audio_registrar);
  g_autoptr(FlPluginRegistrar) media_core_native_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "MediaCoreNativePlugin");
  media_core_native_plugin_register_with_registrar(media_core_native_registrar);
  g_autoptr(FlPluginRegistrar) media_kit_video_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "MediaKitVideoPlugin");
  media_kit_video_plugin_register_with_registrar(media_kit_video_registrar);
  g_autoptr(FlPluginRegistrar) mpv_audio_kit_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "MpvAudioKitPlugin");
  mpv_audio_kit_plugin_register_with_registrar(mpv_audio_kit_registrar);
}
