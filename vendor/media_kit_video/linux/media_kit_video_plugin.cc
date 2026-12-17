// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "include/media_kit_video/media_kit_video_plugin.h"

#ifndef MEDIA_KIT_LIBS_NOT_FOUND

#include <gtk/gtk.h>

#include "include/media_kit_video/utils.h"
#include "include/media_kit_video/video_output_manager.h"

#define MEDIA_KIT_VIDEO_PLUGIN(obj)                                     \
  (G_TYPE_CHECK_INSTANCE_CAST((obj), media_kit_video_plugin_get_type(), \
                              MediaKitVideoPlugin))

struct _MediaKitVideoPlugin {
  GObject parent_instance;
  FlMethodChannel* channel;
  FlView* view;
  VideoOutputManager* video_output_manager;
};

G_DEFINE_TYPE(MediaKitVideoPlugin, media_kit_video_plugin, g_object_get_type())

struct ResizeContext {
  GCancellable* lifetime;
  FlMethodChannel* channel;
  gint64 handle;
};

struct PendingResize {
  GCancellable* lifetime;
  FlMethodChannel* channel;
  FlValue* result;
};

// Rendering happens on the raster thread. Deliver on the platform thread only
// while this output exists, even if a later player reuses the same mpv handle.
static void queue_resize(gint64 id, gint64 width, gint64 height, gpointer context) {
  auto* data = static_cast<ResizeContext*>(context);
  auto* pending = g_new0(PendingResize, 1);
  pending->lifetime = G_CANCELLABLE(g_object_ref(data->lifetime));
  pending->channel = FL_METHOD_CHANNEL(g_object_ref(data->channel));
  pending->result = fl_value_new_map();
  FlValue* rect = fl_value_new_map();
  fl_value_set_string_take(rect, "left", fl_value_new_int(0));
  fl_value_set_string_take(rect, "top", fl_value_new_int(0));
  fl_value_set_string_take(rect, "width", fl_value_new_int(width));
  fl_value_set_string_take(rect, "height", fl_value_new_int(height));
  fl_value_set_string_take(pending->result, "handle", fl_value_new_int(data->handle));
  fl_value_set_string_take(pending->result, "id", fl_value_new_int(id));
  fl_value_set_string_take(pending->result, "rect", rect);
  g_idle_add_full(
      G_PRIORITY_DEFAULT_IDLE,
      [](gpointer user_data) -> gboolean {
        auto* resize = static_cast<PendingResize*>(user_data);
        if (!g_cancellable_is_cancelled(resize->lifetime)) {
          fl_method_channel_invoke_method(resize->channel, "VideoOutput.Resize",
                                          resize->result, nullptr, nullptr, nullptr);
        }
        return G_SOURCE_REMOVE;
      },
      pending, [](gpointer user_data) {
        auto* resize = static_cast<PendingResize*>(user_data);
        g_object_unref(resize->lifetime);
        g_object_unref(resize->channel);
        fl_value_unref(resize->result);
        g_free(resize);
      });
}

static void media_kit_video_plugin_handle_method_call(
    MediaKitVideoPlugin* self,
    FlMethodCall* method_call) {
  g_autoptr(FlMethodResponse) response = NULL;
  const gchar* method = fl_method_call_get_name(method_call);
  if (g_strcmp0(method, "VideoOutputManager.Create") == 0) {
    FlValue* arguments = fl_method_call_get_args(method_call);
    FlValue* handle = fl_value_lookup_string(arguments, "handle");
    FlValue* configuration = fl_value_lookup_string(arguments, "configuration");

    gint64 handle_value =
        g_ascii_strtoll(fl_value_get_string(handle), NULL, 10);
    VideoOutputConfiguration configuration_value = {};

    const gchar* configuration_width =
        fl_value_get_string(fl_value_lookup_string(configuration, "width"));
    const gchar* configuration_height =
        fl_value_get_string(fl_value_lookup_string(configuration, "height"));
    const bool configuration_enable_hardware_acceleration = fl_value_get_bool(
        fl_value_lookup_string(configuration, "enableHardwareAcceleration"));

    if (g_strcmp0(configuration_width, "null") != 0) {
      configuration_value.width =
          g_ascii_strtoll(configuration_width, NULL, 10);
    }
    if (g_strcmp0(configuration_height, "null") != 0) {
      configuration_value.height =
          g_ascii_strtoll(configuration_height, NULL, 10);
    }
    configuration_value.enable_hardware_acceleration =
        configuration_enable_hardware_acceleration;

    auto* output = video_output_manager_create(
        self->video_output_manager, handle_value, configuration_value);
    if (!output) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "VideoOutputError", "Could not create mpv video output", nullptr));
    } else {
      auto* data = g_new0(ResizeContext, 1);
      data->lifetime = g_cancellable_new();
      data->channel = self->channel;
      data->handle = handle_value;
      g_object_set_data_full(G_OBJECT(output), "media-kit-resize", data,
                             [](gpointer context) {
                               auto* data = static_cast<ResizeContext*>(context);
                               g_cancellable_cancel(data->lifetime);
                               g_object_unref(data->lifetime);
                               g_free(data);
                             });
      video_output_set_texture_update_callback(output, queue_resize, data);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  } else if (g_strcmp0(method, "VideoOutputManager.SetSize") == 0) {
    FlValue* arguments = fl_method_call_get_args(method_call);
    FlValue* handle = fl_value_lookup_string(arguments, "handle");
    FlValue* width = fl_value_lookup_string(arguments, "width");
    FlValue* height = fl_value_lookup_string(arguments, "height");
    gint64 handle_value =
        g_ascii_strtoll(fl_value_get_string(handle), NULL, 10);
    gint64 width_value = 0;
    gint64 height_value = 0;
    if (g_strcmp0(fl_value_get_string(width), "null") != 0) {
      width_value = g_ascii_strtoll(fl_value_get_string(width), NULL, 10);
    }
    if (g_strcmp0(fl_value_get_string(height), "null") != 0) {
      height_value = g_ascii_strtoll(fl_value_get_string(height), NULL, 10);
    }
    video_output_manager_set_size(self->video_output_manager, handle_value,
                                  width_value, height_value);
    FlValue* result = fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "VideoOutputManager.Dispose") == 0) {
    FlValue* arguments = fl_method_call_get_args(method_call);
    FlValue* handle = fl_value_lookup_string(arguments, "handle");
    gint64 handle_value =
        g_ascii_strtoll(fl_value_get_string(handle), NULL, 10);
    video_output_manager_dispose(self->video_output_manager, handle_value);
    FlValue* result = fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));

  } else if (g_strcmp0(method, "VideoOutputManager.GetRenderCapabilities") == 0) {
    FlValue* arguments = fl_method_call_get_args(method_call);
    FlValue* handle = arguments && fl_value_get_type(arguments) == FL_VALUE_TYPE_MAP
                          ? fl_value_lookup_string(arguments, "handle")
                          : nullptr;
    gchar* end = nullptr;
    const gchar* text = handle && fl_value_get_type(handle) == FL_VALUE_TYPE_STRING
                            ? fl_value_get_string(handle)
                            : "";
    const gint64 value = g_ascii_strtoll(text, &end, 10);
    if (value <= 0 || end == text || *end != '\0') {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "invalid-handle", "Expected a positive native player handle", nullptr));
    } else {
      g_autoptr(FlValue) result = video_output_manager_get_render_capabilities(
          self->video_output_manager, value);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    }
  } else if (g_strcmp0(method, "Utils.EnterNativeFullscreen") == 0) {
    utils_enter_native_fullscreen(
        gtk_widget_get_toplevel(GTK_WIDGET(self->view)));
    FlValue* result = fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "Utils.ExitNativeFullscreen") == 0) {
    utils_exit_native_fullscreen(
        gtk_widget_get_toplevel(GTK_WIDGET(self->view)));
    FlValue* result = fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

static void media_kit_video_plugin_dispose(GObject* object) {
  G_OBJECT_CLASS(media_kit_video_plugin_parent_class)->dispose(object);
}

static void media_kit_video_plugin_class_init(MediaKitVideoPluginClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = media_kit_video_plugin_dispose;
}

static void media_kit_video_plugin_init(MediaKitVideoPlugin* self) {
  self->channel = NULL;
  self->video_output_manager = NULL;
}

static void method_call_cb(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data) {
  MediaKitVideoPlugin* plugin = MEDIA_KIT_VIDEO_PLUGIN(user_data);
  media_kit_video_plugin_handle_method_call(plugin, method_call);
}

static MediaKitVideoPlugin* media_kit_video_plugin_new(
    FlPluginRegistrar* registrar) {
  MediaKitVideoPlugin* self = MEDIA_KIT_VIDEO_PLUGIN(
      g_object_new(media_kit_video_plugin_get_type(), nullptr));
  g_autoptr(FlMethodCodec) codec =
      FL_METHOD_CODEC(fl_standard_method_codec_new());
  self->channel =
      fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar),
                            "com.alexmercerind/media_kit_video", codec);
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb, self,
                                            g_object_unref);
  FlTextureRegistrar* texture_registrar =
      fl_plugin_registrar_get_texture_registrar(registrar);
  FlView* view = fl_plugin_registrar_get_view(registrar);
  self->view = view;
  self->video_output_manager =
      video_output_manager_new(texture_registrar, view);
  return self;
}

void media_kit_video_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  media_kit_video_plugin_new(registrar);
}

#else

#include <iostream>

void media_kit_video_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  std::cout << "media_kit: WARNING: package:media_kit_libs_*** not found."
            << std::endl;
}

#endif
