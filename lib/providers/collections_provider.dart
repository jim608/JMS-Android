import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/boxset_model.dart';
import 'package:jms/providers/list_membership.dart';

final collectionsProvider = StateNotifierProvider.autoDispose<BoxSetNotifier, MediaLists<BoxSetModel>>(
  (ref) => BoxSetNotifier(ref),
);

class BoxSetNotifier extends MediaListsNotifier<BoxSetModel> {
  BoxSetNotifier(Ref ref) : super(ref, BaseItemKind.boxset, BoxSetModel.fromBaseDto);
}
