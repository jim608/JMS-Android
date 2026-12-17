// Headless Linux test. Link against Flutter Linux, GTK3, epoxy and libmpv with
// video_output.cc, texture_gl.cc and texture_sw.cc. Pass a short, moving video.
// The registrar stands in for the engine. The plugin and decoder are real.
// Optional --gl after the media path requires a GTK X11 display (e.g. Xvfb).
#include "../../vendor/media_kit_video/linux/include/media_kit_video/texture_sw.h"
#include "../../vendor/media_kit_video/linux/include/media_kit_video/texture_gl.h"

#include <epoxy/gl.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <thread>
#include <vector>

struct TestRegistrar {
  GObject parent;
  FlTexture* texture;
  gint pending;
};

struct TestRegistrarClass {
  GObjectClass parent;
};

static void registrar_interface_init(FlTextureRegistrarInterface* iface) {
  iface->register_texture = [](FlTextureRegistrar* registrar, FlTexture* texture)
      -> gboolean {
    auto* self = reinterpret_cast<TestRegistrar*>(registrar);
    if (self->texture) {
      return FALSE;
    }
    self->texture = FL_TEXTURE(g_object_ref(texture));
    return TRUE;
  };
  iface->mark_texture_frame_available = [](FlTextureRegistrar* registrar,
                                            FlTexture*) -> gboolean {
    g_atomic_int_set(&reinterpret_cast<TestRegistrar*>(registrar)->pending, 1);
    return TRUE;
  };
  iface->unregister_texture = [](FlTextureRegistrar* registrar,
                                  FlTexture*) -> gboolean {
    auto* self = reinterpret_cast<TestRegistrar*>(registrar);
    g_clear_object(&self->texture);
    return TRUE;
  };
}

G_DEFINE_TYPE_WITH_CODE(TestRegistrar, test_registrar, G_TYPE_OBJECT,
                        G_IMPLEMENT_INTERFACE(fl_texture_registrar_get_type(),
                                              registrar_interface_init))
static void test_registrar_class_init(TestRegistrarClass*) {}
static void test_registrar_init(TestRegistrar*) {}

static int play(mpv_handle* player, TestRegistrar* registrar, const char* path,
                GtkWidget* window, GdkGLContext* engine) {
  // The plugin uses only FlView's GTK window. A missing window must cleanly
  // fall back to software. In GL mode, a second context represents Flutter.
  g_autoptr(VideoOutput) output = video_output_new(
      FL_TEXTURE_REGISTRAR(registrar), reinterpret_cast<FlView*>(window),
      reinterpret_cast<gint64>(player), VideoOutputConfiguration(0, 0, true));
  if (!registrar->texture || g_strcmp0(video_output_get_render_api(output),
                                       engine ? "opengl" : "sw") ||
      (engine && gdk_gl_context_get_current() != engine)) {
    return 4;
  }
  g_autoptr(FlTexture) texture = FL_TEXTURE(g_object_ref(registrar->texture));
  std::atomic<bool> resized{false};
  video_output_set_texture_update_callback(
      output, [](gint64, gint64 width, gint64 height, gpointer data) {
        if (width > 1 && height > 1) {
          static_cast<std::atomic<bool>*>(data)->store(true);
        }
      }, &resized);
  const guint8* bytes = nullptr;
  guint32 w = 0, h = 0;
  std::vector<guint8> readback;
  auto copy_frame = [&](GError** error) -> bool {
    if (!engine) {
      return texture_sw_copy_pixels(FL_PIXEL_BUFFER_TEXTURE(texture), &bytes,
                                    &w, &h, error);
    }
    guint32 target = 0, name = 0;
    if (!texture_gl_populate_texture(FL_TEXTURE_GL(texture), &target, &name,
                                     &w, &h, error) ||
        gdk_gl_context_get_current() != engine ||
        target != GL_TEXTURE_2D || !glIsTexture(name) ||
        !w || !h || w > 8192 || h > 8192) {
      return false;
    }
    // Read from the restored engine context, not mpv's context.
    readback.resize(w * h * 4);
    glBindTexture(target, name);
    glGetTexImage(target, 0, GL_RGBA, GL_UNSIGNED_BYTE, readback.data());
    glBindTexture(target, 0);
    bytes = readback.data();
    return glGetError() == GL_NO_ERROR;
  };
  if (!copy_frame(nullptr) || !bytes || w != 1 || h != 1) {
    return 5;
  }
  if (engine) gdk_gl_context_clear_current();
  const char* command[] = {"loadfile", path, nullptr};
  if (mpv_command(player, command) < 0) {
    return 6;
  }

  // Consume only the mpv frame notifications. No GTK loop or idle callbacks.
  std::atomic<bool> stop{false}, failed{false}, changed{false};
  std::thread raster([&] {
    if (engine) gdk_gl_context_make_current(engine);
    uint64_t previous = 0;
    while (!stop.load()) {
      if (g_atomic_int_compare_and_exchange(&registrar->pending, 1, 0)) {
        if (!copy_frame(nullptr) || !bytes || !w || !h ||
            (!engine && (w > 1920 || h > 1080))) {
          failed.store(true);
          break;
        }
        if (w > 1 && h > 1) {
          uint64_t signature = 1469598103934665603ULL;
          bool colored = false;
          for (size_t i = 0; i < w * h * 4; ++i) {
            if (i % 4 == 3) {
              if (bytes[i] != 255) {
                failed.store(true);
                break;
              }
            } else {
              colored |= bytes[i] != 0;
              signature = (signature ^ bytes[i]) * 1099511628211ULL;
            }
          }
          if (colored) {
            if (previous && signature != previous) {
              changed.store(true);
            }
            previous = signature;
          }
        }
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    if (engine) gdk_gl_context_clear_current();
  });
  const auto until = std::chrono::steady_clock::now() + std::chrono::seconds(8);
  while (!failed.load() && !changed.load() &&
         std::chrono::steady_clock::now() < until) {
    mpv_wait_event(player, 0.02);
  }
  stop.store(true);
  raster.join();
  // The engine can retain a callback reference beyond unregister.
  if (engine) gdk_gl_context_make_current(engine);
  g_clear_object(&output);
  g_autoptr(GError) error = nullptr;
  if (registrar->texture || (engine && gdk_gl_context_get_current() != engine) ||
      copy_frame(&error) ||
      !g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CLOSED)) {
    return 7;
  }
  std::printf("%s renderer: %ux%u, changed=%d, resized=%d, failed=%d\n",
              engine ? "GL" : "SW", w, h, changed.load(), resized.load(), failed.load());
  return !failed.load() && changed.load() && resized.load() ? 0 : 8;
}

int main(int argc, char** argv) {
  const bool gl = argc == 3 && !g_strcmp0(argv[2], "--gl");
  if (argc != 2 && !gl) return 2;
  GtkWidget* window = nullptr;
  g_autoptr(GdkGLContext) engine = nullptr;
  if (gl) {
    if (!gtk_init_check(nullptr, nullptr)) return 9;
    window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_widget_realize(window);
    engine = gdk_window_create_gl_context(gtk_widget_get_window(window), nullptr);
    if (!engine || !gdk_gl_context_realize(engine, nullptr)) return 10;
    gdk_gl_context_make_current(engine);
  }
  auto* player = mpv_create();
  if (!player) return 3;
  int result = 3;
  if (mpv_set_option_string(player, "vo", "libmpv") >= 0 &&
      mpv_set_option_string(player, "audio", "no") >= 0 &&
      mpv_set_option_string(player, "hwdec", "no") >= 0 &&
      mpv_initialize(player) >= 0) {
    auto* registrar = static_cast<TestRegistrar*>(
        g_object_new(test_registrar_get_type(), nullptr));
    result = play(player, registrar, argv[1], window, engine);
    g_object_unref(registrar);
  }
  mpv_terminate_destroy(player);
  if (gl) {
    gdk_gl_context_clear_current();
    gtk_widget_destroy(window);
  }
  return result;
}
