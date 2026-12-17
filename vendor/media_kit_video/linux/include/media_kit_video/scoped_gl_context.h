#ifndef MEDIA_KIT_SCOPED_GL_CONTEXT_H_
#define MEDIA_KIT_SCOPED_GL_CONTEXT_H_

#include <gdk/gdk.h>

// Flutter and mpv use separate shared contexts. Release ours before handing
// the render context to another thread, including on early return.
class ScopedGLContext {
 public:
  explicit ScopedGLContext(GdkGLContext* context)
      : previous_(gdk_gl_context_get_current()), context_(context) {
    if (context_ && context_ != previous_) {
      if (previous_) {
        g_object_ref(previous_);
      }
      gdk_gl_context_make_current(context_);
    }
  }

  ~ScopedGLContext() {
    if (context_ && context_ != previous_) {
      if (previous_) {
        gdk_gl_context_make_current(previous_);
        g_object_unref(previous_);
      } else {
        gdk_gl_context_clear_current();
      }
    }
  }

  bool current() const {
    return context_ && gdk_gl_context_get_current() == context_;
  }

  ScopedGLContext(const ScopedGLContext&) = delete;
  ScopedGLContext& operator=(const ScopedGLContext&) = delete;

 private:
  GdkGLContext* previous_;
  GdkGLContext* context_;
};

#endif  // MEDIA_KIT_SCOPED_GL_CONTEXT_H_
