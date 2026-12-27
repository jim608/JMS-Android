import 'package:jms/models/items/media_streams_model.dart';

class MediaStreamHelper {
  final MediaStreamsModel mediaStream;
  final Function(MediaStreamsModel changed)? onItemChanged;
  MediaStreamHelper({
    required this.mediaStream,
    this.onItemChanged,
  });
}
