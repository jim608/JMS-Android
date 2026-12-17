// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "include/media_kit_video/video_output.h"
#include "include/media_kit_video/texture_gl.h"
#include "include/media_kit_video/texture_sw.h"
#include "include/media_kit_video/scoped_gl_context.h"

#include <epoxy/egl.h>
#include <epoxy/glx.h>
#include <gdk/gdkwayland.h>
#include <gdk/gdkx.h>

struct _VideoOutput {
  GObject parent_instance;
  TextureGL* texture_gl;
  GdkGLContext* gdk_gl_context;
  TextureSW* texture_sw;
  GMutex size_mutex;
  mpv_handle* handle;
  mpv_render_context* render_context;
  const gchar* render_api;
  gint64 width;
  gint64 height;
  VideoOutputConfiguration configuration;
  TextureUpdateCallback texture_update_callback;
  gpointer texture_update_callback_context;
  FlTextureRegistrar* texture_registrar;
  gint destroyed;
};

G_DEFINE_TYPE(VideoOutput, video_output, G_TYPE_OBJECT)

static void video_output_dispose(GObject* object) {
  VideoOutput* self = VIDEO_OUTPUT(object);
  if (!g_atomic_int_compare_and_exchange(&self->destroyed, FALSE, TRUE)) {
    G_OBJECT_CLASS(video_output_parent_class)->dispose(object);
    return;
  }
  self->render_api = "unknown";

  // Make sure that no more callbacks are invoked from mpv.
  if (self->render_context) {
    mpv_render_context_set_update_callback(self->render_context, NULL, NULL);
  }

  if (self->texture_gl) {
    texture_gl_detach(self->texture_gl);
    fl_texture_registrar_unregister_texture(self->texture_registrar,
                                            FL_TEXTURE(self->texture_gl));
    ScopedGLContext current(self->gdk_gl_context);
    if (self->render_context) {
      mpv_render_context_free(self->render_context);
      self->render_context = NULL;
    }
    g_clear_object(&self->texture_gl);
  }
  g_clear_object(&self->gdk_gl_context);
  if (self->texture_sw) {
    texture_sw_detach(self->texture_sw);
    fl_texture_registrar_unregister_texture(self->texture_registrar,
                                            FL_TEXTURE(self->texture_sw));
    if (self->render_context) {
      mpv_render_context_free(self->render_context);
      self->render_context = NULL;
    }
    g_clear_object(&self->texture_sw);
  }

  g_mutex_clear(&self->size_mutex);
  g_print("media_kit: VideoOutput: video_output_dispose: %ld\n",
          (gint64)self->handle);
  G_OBJECT_CLASS(video_output_parent_class)->dispose(object);
}

static void video_output_class_init(VideoOutputClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = video_output_dispose;
}

static void video_output_init(VideoOutput* self) {
  self->texture_gl = NULL;
  self->gdk_gl_context = NULL;
  self->texture_sw = NULL;
  self->handle = NULL;
  self->render_context = NULL;
  self->render_api = "unknown";
  self->width = 0;
  self->height = 0;
  self->configuration = VideoOutputConfiguration{};
  self->texture_update_callback = NULL;
  self->texture_update_callback_context = NULL;
  self->texture_registrar = NULL;
  self->destroyed = FALSE;
  g_mutex_init(&self->size_mutex);
}

// mpv invokes this from its own threads. Only signal the Flutter engine here.
// The texture callback does the rendering, so no idle closure can outlive self.
static void video_output_signal_frame(void* data) {
  VideoOutput* self = static_cast<VideoOutput*>(data);
  if (g_atomic_int_get(&self->destroyed)) {
    return;
  }
  FlTexture* texture = self->texture_gl ? FL_TEXTURE(self->texture_gl)
                                        : FL_TEXTURE(self->texture_sw);
  fl_texture_registrar_mark_texture_frame_available(self->texture_registrar,
                                                     texture);
}

VideoOutput* video_output_new(FlTextureRegistrar* texture_registrar,
                              FlView* view,
                              gint64 handle,
                              VideoOutputConfiguration configuration) {
  g_print("media_kit: VideoOutput: video_output_new: %ld\n", handle);
  VideoOutput* self = VIDEO_OUTPUT(g_object_new(video_output_get_type(), NULL));
  self->texture_registrar = texture_registrar;
  self->handle = (mpv_handle*)handle;
  self->width = configuration.width;
  self->height = configuration.height;
  self->configuration = configuration;
#ifndef MPV_RENDER_API_TYPE_SW
  // MPV_RENDER_API_TYPE_SW must be available for S/W rendering.
  if (!self->configuration.enable_hardware_acceleration) {
    g_printerr("media_kit: VideoOutput: S/W rendering is not supported.\n");
  }
  self->configuration.enable_hardware_acceleration = TRUE;
#endif
  mpv_set_option_string(self->handle, "video-sync", "audio");
  mpv_set_option_string(self->handle, "video-timing-offset", "0");
  gboolean hardware_acceleration_supported = FALSE;
  if (self->configuration.enable_hardware_acceleration) {
    g_autoptr(GError) error = nullptr;
    GdkWindow* window = view ? gtk_widget_get_window(GTK_WIDGET(view)) : nullptr;
    if (window) {
      self->gdk_gl_context = gdk_window_create_gl_context(window, &error);
    }
    if (self->gdk_gl_context && gdk_gl_context_realize(self->gdk_gl_context, &error)) {
      ScopedGLContext current(self->gdk_gl_context);
      if (current.current()) {
        self->texture_gl = texture_gl_new(self);
        if (fl_texture_registrar_register_texture(
                texture_registrar, FL_TEXTURE(self->texture_gl))) {
          // Request H/W decoding.
          mpv_opengl_init_params gl_init_params{
              [](auto, auto name) {
                GdkDisplay* display = gdk_display_get_default();
                if (GDK_IS_WAYLAND_DISPLAY(display)) {
                  return (void*)eglGetProcAddress(name);
                }
                if (GDK_IS_X11_DISPLAY(display)) {
                  return (void*)glXGetProcAddressARB((const GLubyte*)name);
                }
                return (void*)NULL;
              },
              NULL,
          };
          mpv_render_param params[] = {
              {MPV_RENDER_PARAM_API_TYPE, (void*)MPV_RENDER_API_TYPE_OPENGL},
              {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, (void*)&gl_init_params},
              {MPV_RENDER_PARAM_INVALID, (void*)0},
              {MPV_RENDER_PARAM_INVALID, (void*)0},
          };
          // VAAPI acceleration requires passing X11/Wayland display.
          GdkDisplay* display = gdk_display_get_default();
          if (GDK_IS_WAYLAND_DISPLAY(display)) {
            params[2].type = MPV_RENDER_PARAM_WL_DISPLAY;
            params[2].data = gdk_wayland_display_get_wl_display(display);
          } else if (GDK_IS_X11_DISPLAY(display)) {
            params[2].type = MPV_RENDER_PARAM_X11_DISPLAY;
            params[2].data = gdk_x11_display_get_xdisplay(display);
          }
          if (mpv_render_context_create(&self->render_context, self->handle,
                                        params) == 0) {
            hardware_acceleration_supported = TRUE;
            self->render_api = "opengl";
            g_print("media_kit: VideoOutput: Using H/W rendering.\n");
          } else {
            fl_texture_registrar_unregister_texture(texture_registrar,
                                                    FL_TEXTURE(self->texture_gl));
          }
        }
      }
    }
    if (!hardware_acceleration_supported) {
      g_clear_object(&self->texture_gl);
      g_clear_object(&self->gdk_gl_context);
    }
    if (error) {
      g_print("media_kit: VideoOutput: GError: %d\n", error->code);
      g_print("media_kit: VideoOutput: GError: %s\n", error->message);
    }
  }
#ifdef MPV_RENDER_API_TYPE_SW
  if (!hardware_acceleration_supported) {
    // H/W rendering failed somewhere down the line. Fallback to S/W
    // rendering.
    self->texture_sw = texture_sw_new(self);
    if (fl_texture_registrar_register_texture(texture_registrar,
                                              FL_TEXTURE(self->texture_sw))) {
      mpv_render_param params[] = {
          {MPV_RENDER_PARAM_API_TYPE, (void*)MPV_RENDER_API_TYPE_SW},
          {MPV_RENDER_PARAM_INVALID, (void*)0},
      };
      if (mpv_render_context_create(&self->render_context, self->handle,
                                    params) == 0) {
        self->render_api = "sw";
        g_print("media_kit: VideoOutput: Using S/W rendering.\n");
      } else {
        fl_texture_registrar_unregister_texture(texture_registrar,
                                                FL_TEXTURE(self->texture_sw));
      }
    }
    if (!self->render_context) {
      g_clear_object(&self->texture_sw);
    }
  }
#endif
  if (self->render_context) {
    mpv_render_context_set_update_callback(self->render_context,
                                           video_output_signal_frame, self);
  }
  return self;
}

void video_output_set_texture_update_callback(
    VideoOutput* self,
    TextureUpdateCallback texture_update_callback,
    gpointer texture_update_callback_context) {
  self->texture_update_callback = texture_update_callback;
  self->texture_update_callback_context = texture_update_callback_context;
  // Notify initial dimensions as (1, 1) if |width| & |height| are 0 i.e.
  // texture & video frame size is based on playing file's resolution. This
  // will make sure that `Texture` widget on Flutter's widget tree is actually
  // mounted & |fl_texture_registrar_mark_texture_frame_available| actually
  // invokes the |TextureGL| or |TextureSW| callbacks. Otherwise it will be a
  // never ending deadlock where no video frames are ever rendered.
  gint64 texture_id = video_output_get_texture_id(self);
  if (self->width == 0 || self->height == 0) {
    self->texture_update_callback(texture_id, 1, 1,
                                  self->texture_update_callback_context);
  } else {
    self->texture_update_callback(texture_id, self->width, self->height,
                                  self->texture_update_callback_context);
  }
}

void video_output_set_size(VideoOutput* self, gint64 width, gint64 height) {
  g_autoptr(GMutexLocker) locker G_GNUC_UNUSED = g_mutex_locker_new(&self->size_mutex);
  self->width = width;
  self->height = height;
}

mpv_render_context* video_output_get_render_context(VideoOutput* self) {
  return self->render_context;
}

const gchar* video_output_get_render_api(VideoOutput* self) {
  return self->destroyed || self->render_context == NULL ? "unknown"
                                                        : self->render_api;
}

GdkGLContext* video_output_get_gdk_gl_context(VideoOutput* self) {
  return self->gdk_gl_context;
}

media_kit::VideoFrameSize video_output_get_size(VideoOutput* self) {
  const bool software = self->texture_sw != nullptr;
  {
    g_autoptr(GMutexLocker) locker G_GNUC_UNUSED = g_mutex_locker_new(&self->size_mutex);
    if (self->width > 0 && self->height > 0) {
      return media_kit::frame_size(self->width, self->height, 0, software);
    }
  }

  // Read both dimensions from one snapshot. mpv may legitimately have no
  // output parameters during startup, track changes or a seek.
  mpv_node params{};
  if (mpv_get_property(self->handle, "video-out-params", MPV_FORMAT_NODE,
                       &params) < 0) {
    return {0, 0};
  }
  int64_t dw = 0, dh = 0, rotate = 0;
  if (params.format == MPV_FORMAT_NODE_MAP && params.u.list) {
    for (int32_t i = 0; i < params.u.list->num; i++) {
      const char* key = params.u.list->keys[i];
      const auto& value = params.u.list->values[i];
      if (value.format != MPV_FORMAT_INT64) {
        continue;
      }
      if (strcmp(key, "dw") == 0) {
        dw = value.u.int64;
      } else if (strcmp(key, "dh") == 0) {
        dh = value.u.int64;
      } else if (strcmp(key, "rotate") == 0) {
        rotate = value.u.int64;
      }
    }
  }
  mpv_free_node_contents(&params);
  return media_kit::frame_size(dw, dh, rotate, software);
}

gint64 video_output_get_texture_id(VideoOutput* self) {
  // H/W
  if (self->texture_gl) {
    return (gint64)self->texture_gl;
  }
  // S/W
  if (self->texture_sw) {
    return (gint64)self->texture_sw;
  }
  return -1;
}

void video_output_notify_texture_update(VideoOutput* self,
                                        media_kit::VideoFrameSize size) {
  if (self->texture_update_callback && !g_atomic_int_get(&self->destroyed)) {
    self->texture_update_callback(video_output_get_texture_id(self),
                                  size.width, size.height,
                                  self->texture_update_callback_context);
  }
}
