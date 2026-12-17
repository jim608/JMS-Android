// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "include/media_kit_video/texture_sw.h"

struct _TextureSW {
  FlPixelBufferTexture parent_instance;
  guint32 current_width;
  guint32 current_height;
  VideoOutput* video_output;
  GMutex render_mutex;
  guint8* pixels;
};

G_DEFINE_TYPE(TextureSW, texture_sw, fl_pixel_buffer_texture_get_type())

static void texture_sw_init(TextureSW* self) {
  self->current_width = 1;
  self->current_height = 1;
  self->video_output = NULL;
  g_mutex_init(&self->render_mutex);
  self->pixels = g_new0(guint8, media_kit::kMaxSoftwareWidth *
                                  media_kit::kMaxSoftwareHeight * 4);
}

static void texture_sw_finalize(GObject* object) {
  TextureSW* self = TEXTURE_SW(object);
  g_mutex_clear(&self->render_mutex);
  g_free(self->pixels);
  G_OBJECT_CLASS(texture_sw_parent_class)->finalize(object);
}

static void texture_sw_class_init(TextureSWClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels = texture_sw_copy_pixels;
  G_OBJECT_CLASS(klass)->finalize = texture_sw_finalize;
}

TextureSW* texture_sw_new(VideoOutput* video_output) {
  TextureSW* self = TEXTURE_SW(g_object_new(texture_sw_get_type(), NULL));
  self->video_output = video_output;
  return self;
}

void texture_sw_detach(TextureSW* self) {
  g_autoptr(GMutexLocker) locker G_GNUC_UNUSED = g_mutex_locker_new(&self->render_mutex);
  self->video_output = nullptr;
}

gboolean texture_sw_copy_pixels(FlPixelBufferTexture* texture,
                                const guint8** buffer,
                                guint32* width,
                                guint32* height,
                                GError** error) {
  TextureSW* self = TEXTURE_SW(texture);
  g_autoptr(GMutexLocker) locker G_GNUC_UNUSED = g_mutex_locker_new(&self->render_mutex);
  VideoOutput* video_output = self->video_output;
  if (!video_output) {
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_CLOSED,
                        "Video texture has been detached");
    return FALSE;
  }
#ifdef MPV_RENDER_API_TYPE_SW
  const auto size = video_output_get_size(video_output);
  auto* context = video_output_get_render_context(video_output);
  if (size.valid() && context) {
    int dimensions[]{size.width, size.height};
    size_t pitch = size.stride();
    int block = 0;
    mpv_render_param params[]{
        {MPV_RENDER_PARAM_SW_SIZE, dimensions},
        {MPV_RENDER_PARAM_SW_FORMAT, (void*)"rgb0"},
        {MPV_RENDER_PARAM_SW_STRIDE, &pitch},
        {MPV_RENDER_PARAM_SW_POINTER, self->pixels},
        {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &block},
        {MPV_RENDER_PARAM_INVALID, nullptr},
    };
    const int status = mpv_render_context_render(context, params);
    if (status < 0) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                  "mpv SW render failed: %s", mpv_error_string(status));
      return FALSE;
    }
    media_kit::make_opaque(self->pixels, size);
    if (self->current_width != static_cast<guint32>(size.width) ||
        self->current_height != static_cast<guint32>(size.height)) {
      self->current_width = size.width;
      self->current_height = size.height;
      video_output_notify_texture_update(video_output, size);
    }
  }
#endif
  // Flutter uploads these bytes immediately after this callback. Keep them
  // texture-owned and never write them from GTK while that upload is pending.
  *buffer = self->pixels;
  *width = self->current_width;
  *height = self->current_height;
  return TRUE;
}
