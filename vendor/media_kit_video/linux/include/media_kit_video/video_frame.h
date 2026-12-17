// Linux video frame geometry and libmpv rgb0 -> Flutter RGBA conversion.
#ifndef MEDIA_KIT_VIDEO_FRAME_H_
#define MEDIA_KIT_VIDEO_FRAME_H_

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <limits>

namespace media_kit {
constexpr int kMaxSoftwareWidth = 1920;
constexpr int kMaxSoftwareHeight = 1080;

struct VideoFrameSize {
  int width;
  int height;

  bool valid() const { return width > 0 && height > 0; }
  size_t stride() const { return static_cast<size_t>(width) * 4; }
};

inline VideoFrameSize frame_size(int64_t w, int64_t h, int64_t rotate,
                                 bool software) {
  if (w <= 0 || h <= 0 || w > std::numeric_limits<int>::max() ||
      h > std::numeric_limits<int>::max()) {
    return {0, 0};
  }
  if (rotate % 180 != 0) {
    std::swap(w, h);
  }
  if (software && (w > kMaxSoftwareWidth || h > kMaxSoftwareHeight)) {
    // Multiply before dividing. Integer division first turned widescreen
    // video such as 2560x1000 into a zero-height texture.
    if (w * kMaxSoftwareHeight >= h * kMaxSoftwareWidth) {
      h = std::max<int64_t>(1, h * kMaxSoftwareWidth / w);
      w = kMaxSoftwareWidth;
    } else {
      w = std::max<int64_t>(1, w * kMaxSoftwareHeight / h);
      h = kMaxSoftwareHeight;
    }
  }
  return {static_cast<int>(w), static_cast<int>(h)};
}

// libmpv explicitly leaves the fourth byte of rgb0 unspecified. Flutter treats
// it as opacity when uploading the pixels to a GL_RGBA8 texture.
inline void make_opaque(uint8_t* pixels, VideoFrameSize size) {
  const size_t length = size.stride() * size.height;
  for (size_t offset = 3; offset < length; offset += 4) {
    pixels[offset] = 0xff;
  }
}
}  // namespace media_kit

#endif  // MEDIA_KIT_VIDEO_FRAME_H_
