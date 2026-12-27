import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/items/playlist_model.dart';
import 'package:jms/providers/list_membership.dart';

final playlistProvider = StateNotifierProvider.autoDispose<PlaylistNotifier, MediaLists<PlaylistModel>>((ref) {
  final notifier = PlaylistNotifier(ref);
  // A picker opened in the same frame supplies the selection itself.
  Future.microtask(() {
    if (ref.mounted && notifier.generation == 0) notifier.setItems(const []);
  });
  return notifier;
});

class PlaylistNotifier extends MediaListsNotifier<PlaylistModel> {
  PlaylistNotifier(Ref ref) : super(ref, BaseItemKind.playlist, PlaylistModel.fromBaseDto);
}
