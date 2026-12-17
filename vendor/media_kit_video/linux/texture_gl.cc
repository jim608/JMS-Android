// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "include/media_kit_video/texture_gl.h"

#include "include/media_kit_video/scoped_gl_context.h"

#include <epoxy/gl.h>

struct _TextureGL {
  FlTextureGL parent_instance;
  guint32 name;
  guint32 fbo;
  guint32 current_width;
  guint32 current_height;
  VideoOutput* video_output;
  GMutex render_mutex;
};

G_DEFINE_TYPE(TextureGL, texture_gl, fl_texture_gl_get_type())

static void texture_gl_init(TextureGL* self) {
  self->name = 0;
  self->fbo = 0;
  self->current_width = 1;
  self->current_height = 1;
  self->video_output = NULL;
  g_mutex_init(&self->render_mutex);
}

void texture_gl_detach(TextureGL* self) {
  g_autoptr(GMutexLocker) locker G_GNUC_UNUSED = g_mutex_locker_new(&self->render_mutex);
  if (self->video_output && (self->name || self->fbo)) {
    ScopedGLContext current(video_output_get_gdk_gl_context(self->video_output));
    if (current.current()) {
      glDeleteTextures(1, &self->name);
      glDeleteFramebuffers(1, &self->fbo);
    }
  }
  self->name = 0;
  self->fbo = 0;
  self->video_output = nullptr;
}

static void texture_gl_finalize(GObject* object) {
  TextureGL* self = TEXTURE_GL(object);
  g_mutex_clear(&self->render_mutex);
  G_OBJECT_CLASS(texture_gl_parent_class)->finalize(object);
}

static void texture_gl_class_init(TextureGLClass* klass) {
  FL_TEXTURE_GL_CLASS(klass)->populate = texture_gl_populate_texture;
  G_OBJECT_CLASS(klass)->finalize = texture_gl_finalize;
}

TextureGL* texture_gl_new(VideoOutput* video_output) {
  TextureGL* self = TEXTURE_GL(g_object_new(texture_gl_get_type(), NULL));
  self->video_output = video_output;
  return self;
}

gboolean texture_gl_populate_texture(FlTextureGL* texture,
                                     guint32* target,
                                     guint32* name,
                                     guint32* width,
                                     guint32* height,
                                     GError** error) {
  TextureGL* self = TEXTURE_GL(texture);
  g_autoptr(GMutexLocker) locker G_GNUC_UNUSED = g_mutex_locker_new(&self->render_mutex);
  VideoOutput* video_output = self->video_output;
  if (!video_output) {
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_CLOSED,
                        "Video texture has been detached");
    return FALSE;
  }
  ScopedGLContext current(video_output_get_gdk_gl_context(video_output));
  auto* context = video_output_get_render_context(video_output);
  if (!current.current() || !context) {
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                        "Failed to activate mpv's OpenGL context");
    return FALSE;
  }

  const auto size = video_output_get_size(video_output);
  // Supply a complete placeholder before mpv has decoded the first frame.
  const guint32 w = size.valid() ? size.width : 1;
  const guint32 h = size.valid() ? size.height : 1;
  const bool resize = !self->name || self->current_width != w ||
                      self->current_height != h;
  if (resize) {
    if (self->name) {
      glDeleteTextures(1, &self->name);
      glDeleteFramebuffers(1, &self->fbo);
    }
    glGenFramebuffers(1, &self->fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, self->fbo);
    glGenTextures(1, &self->name);
    glBindTexture(GL_TEXTURE_2D, self->name);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE,
                 nullptr);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                           self->name, 0);
    if (!self->name || !self->fbo ||
        glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
      glDeleteTextures(1, &self->name);
      glDeleteFramebuffers(1, &self->fbo);
      self->name = self->fbo = 0;
      glBindFramebuffer(GL_FRAMEBUFFER, 0);
      g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                          "Incomplete mpv OpenGL framebuffer");
      return FALSE;
    }
  } else {
    glBindFramebuffer(GL_FRAMEBUFFER, self->fbo);
  }
  if (size.valid()) {
    mpv_opengl_fbo fbo{static_cast<int>(self->fbo), size.width, size.height, 0};
    int block = 0;
    mpv_render_param params[] = {
        {MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
        {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &block},
        {MPV_RENDER_PARAM_INVALID, nullptr},
    };
    const int status = mpv_render_context_render(context, params);
    if (status < 0) {
      glBindFramebuffer(GL_FRAMEBUFFER, 0);
      if (resize) {
        glDeleteTextures(1, &self->name);
        glDeleteFramebuffers(1, &self->fbo);
        self->name = self->fbo = 0;
      }
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                  "mpv GL render failed: %s", mpv_error_string(status));
      return FALSE;
    }
  }
  glBindFramebuffer(GL_FRAMEBUFFER, 0);
  glFlush();
  if (resize) {
    self->current_width = w;
    self->current_height = h;
    if (size.valid()) {
      video_output_notify_texture_update(video_output, size);
    }
  }
  *target = GL_TEXTURE_2D;
  *name = self->name;
  *width = w;
  *height = h;
  return TRUE;
}
