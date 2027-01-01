import 'package:chopper/chopper.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/models/information_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/api_provider.dart';

class InformationProviderModel {
  final InformationModel? model;
  final bool loading;
  InformationProviderModel({
    this.model,
    this.loading = false,
  });

  InformationProviderModel copyWith({
    InformationModel? model,
    bool? loading,
  }) {
    return InformationProviderModel(
      model: model ?? this.model,
      loading: loading ?? this.loading,
    );
  }
}

final informationProvider =
    StateNotifierProvider.autoDispose.family<InformationNotifier, InformationProviderModel, String>((ref, id) {
  return InformationNotifier(ref);
});

class InformationNotifier extends StateNotifier<InformationProviderModel> {
  InformationNotifier(this.ref) : super(InformationProviderModel());

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  Future<Response> getItemInformation(ItemBaseModel item) async {
    state = state.copyWith(loading: true);
    try {
      final response = await api.usersUserIdItemsItemIdGetBaseItem(itemId: item.id);
      if (mounted && response.isSuccessful) {
        state = state.copyWith(model: InformationModel.fromResponse(response.body));
      }
      return response;
    } finally {
      if (mounted) state = state.copyWith(loading: false);
    }
  }
}
