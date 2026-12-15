import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/item_stream_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';

class AudioUrlResolver {
  const AudioUrlResolver(this.ref);

  final Ref ref;

  Future<String> resolve(ItemBaseModel item) async {
    final synced = await ref.read(syncProvider.notifier).getSyncedItem(item.id);
    if (synced != null && synced.videoFile.existsSync()) {
      return synced.videoFile.path;
    }
    return _directUrl(item);
  }

  String _directUrl(ItemBaseModel item) {
    final token = ref.read(userProvider)?.credentials.token;
    final params = <String, String?>{
      'Static': 'true',
      'ApiKey': ?token,
    };

    var streamId = item.id;
    if (item is ItemStreamModel) {
      final mediaSourceId = item.mediaStreams.currentVersionStream?.id;
      if (mediaSourceId != null && mediaSourceId.isNotEmpty) {
        streamId = mediaSourceId;
        params['mediaSourceId'] = mediaSourceId;
      }
    }

    return buildServerUrl(ref, pathSegments: ['Audio', streamId, 'stream'], queryParameters: params);
  }
}
