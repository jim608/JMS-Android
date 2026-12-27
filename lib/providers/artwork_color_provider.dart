import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:palette_generator_master/palette_generator_master.dart';

import 'package:jms/providers/user_provider.dart';

/// Share the first frame across the page, mini player and full player only
/// while observed. An old image must never recolor a newer selection.
final artworkColorProvider = FutureProvider.autoDispose.family<Color?, ImageProvider>((ref, source) async {
  ref.watch(userProvider.select((user) => (user?.id, user?.credentials)));
  final sample = ResizeImage(
    source is ResizeImage ? source.imageProvider : source,
    width: 64,
    height: 64,
    policy: ResizeImagePolicy.fit,
  );
  final frame = Completer<ImageInfo?>();
  void cancel() {
    if (!frame.isCompleted) frame.complete(null);
  }

  final listener = ImageStreamListener((info, _) {
    if (frame.isCompleted) {
      info.dispose();
    } else {
      frame.complete(info);
    }
  }, onError: (_, _) => cancel());
  ref.onDispose(cancel);

  ImageInfo? info;
  try {
    final stream = sample.resolve(ImageConfiguration.empty);
    stream.addListener(listener);
    try {
      info = await frame.future.timeout(const Duration(seconds: 15), onTimeout: () => null);
    } finally {
      stream.removeListener(listener);
    }
    if (info == null || !ref.mounted) return null;
    final colors = await PaletteGeneratorMaster.fromImage(info.image, maximumColorCount: 3, generateHarmony: false);
    return colors.dominantColor?.color ?? colors.vibrantColor?.color;
  } catch (_) {
    // Missing and unsupported covers leave the configured theme intact.
    return null;
  } finally {
    info?.dispose();
  }
});
