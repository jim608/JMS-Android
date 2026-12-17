// Run with a C++17 compiler. No Flutter, GTK or GPU needed.
#include "../../vendor/media_kit_video/linux/include/media_kit_video/video_frame.h"

#include <cassert>
#include <type_traits>

int main() {
  using media_kit::frame_size;
  static_assert(std::is_same_v<decltype(media_kit::VideoFrameSize{}.stride()),
                               size_t>);

  // The SW buffer is a fixed allocation, even for an explicitly requested size.
  const auto wide = frame_size(2560, 1000, 0, true);
  assert(wide.width == 1920 && wide.height == 750);
  assert(wide.stride() == 7680);
  const auto cinema = frame_size(1920, 800, 0, true);
  assert(cinema.width == 1920 && cinema.height == 800);
  const auto uhd = frame_size(3840, 2160, 180, true);
  assert(uhd.width == 1920 && uhd.height == 1080);
  const auto portrait = frame_size(3840, 2160, 90, true);
  assert(portrait.width == 607 && portrait.height == 1080);
  const auto gl = frame_size(3840, 2160, 270, false);
  assert(gl.width == 2160 && gl.height == 3840);
  const auto skinny = frame_size(1, 8000, 0, true);
  assert(skinny.width == 1 && skinny.height == 1080);
  assert(!frame_size(0, 1080, 0, true).valid());
  assert(!frame_size(1920, -1, 0, false).valid());
  assert(!frame_size(INT64_MAX, INT64_MAX, 0, true).valid());

  // The unspecified rgb0 byte must not become Flutter's alpha value.
  uint8_t pixels[] = {0x10, 0x20, 0x30, 0x00, 0x40, 0x50, 0x60, 0x80, 0x99};
  media_kit::make_opaque(pixels, {1, 2});
  assert(pixels[0] == 0x10 && pixels[1] == 0x20 && pixels[2] == 0x30);
  assert(pixels[4] == 0x40 && pixels[5] == 0x50 && pixels[6] == 0x60);
  assert(pixels[3] == 0xff && pixels[7] == 0xff && pixels[8] == 0x99);
}
