import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:jms/models/items/trick_play_model.dart';

class TrickPlayImage extends ConsumerStatefulWidget {
  final TrickPlayModel trickPlay;
  final Duration? position;
  final Widget fallback;

  const TrickPlayImage(this.trickPlay, {this.position, this.fallback = const SizedBox.shrink(), super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _TrickPlayImageState();
}

class _TrickPlayImageState extends ConsumerState<TrickPlayImage> {
  ui.Image? image;
  late TrickPlayModel model = widget.trickPlay;
  late Duration time = widget.position ?? Duration.zero;
  late Offset currentOffset = const Offset(0, 0);
  String? currentUrl;
  int _request = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    loadImage();
  }

  @override
  void dispose() {
    image?.dispose();
    _request++;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TrickPlayImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position || oldWidget.trickPlay != widget.trickPlay) {
      time = widget.position ?? Duration.zero;
      model = widget.trickPlay;
      loadImage();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      child: image != null
          ? CustomPaint(painter: TrickPlayPainter(image!, currentOffset, widget.trickPlay))
          : _failed
          ? widget.fallback
          : const SizedBox.shrink(),
    );
  }

  Future<void> loadImage() async {
    final newUrl = model.getTile(time);
    currentOffset = model.offset(time);
    if (newUrl == currentUrl && newUrl != null) return;
    currentUrl = newUrl;
    final request = ++_request;
    image?.dispose();
    image = null;
    _failed = newUrl == null || newUrl.isEmpty;
    if (newUrl == null || newUrl.isEmpty) return;
    ui.Codec? codec;
    try {
      final Uint8List bytes;
      if (newUrl.startsWith('http')) {
        final response = await http.get(Uri.parse(newUrl)).timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) throw const FormatException();
        bytes = response.bodyBytes;
      } else {
        bytes = await File(newUrl).readAsBytes();
      }
      if (!mounted || request != _request) return;
      codec = await ui.instantiateImageCodec(bytes);
      if (!mounted || request != _request) return;
      final frame = await codec.getNextFrame();
      if (!mounted || request != _request) {
        frame.image.dispose();
        return;
      }
      setState(() => image = frame.image);
    } catch (_) {
      // An unavailable sheet must not break seeking or log a private tile URL.
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      codec?.dispose();
    }
  }
}

@visibleForTesting
class TrickPlayPainter extends CustomPainter {
  final ui.Image image;
  final Offset offset;
  final TrickPlayModel model;

  TrickPlayPainter(this.image, this.offset, this.model);

  @override
  void paint(Canvas canvas, Size size) {
    Rect srcRect = Rect.fromLTWH(offset.dx, offset.dy, model.width.toDouble(), model.height.toDouble());

    Paint paint = Paint();
    Rect dstRect = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawImageRect(image, srcRect, dstRect, paint);
  }

  @override
  bool shouldRepaint(TrickPlayPainter oldDelegate) =>
      image != oldDelegate.image || offset != oldDelegate.offset || model != oldDelegate.model;
}
