import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/syncing/transcode_download_model.dart';
import 'package:jms/models/syncing/transcode_music_download_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/settings/widgets/transcode_music_settings_popup.dart';
import 'package:jms/screens/settings/widgets/transcode_settings_popup.dart';

// Retain only the owner id. A new instance invalidates an open menu even when
// two servers use the same id or a user leaves and returns to the same account.
final downloadSessionProvider = Provider.autoDispose((ref) {
  final account = ref.watch(userProvider.select((user) => (user?.id, user?.credentials)));
  ref.watch(serverUrlProvider);
  return DownloadSession(account.$1);
});

class DownloadSession {
  DownloadSession(this._userId);
  final String? _userId;

  bool owns(WidgetRef ref, String id) =>
      ref.context.mounted && id.isNotEmpty && id == _userId && identical(this, ref.read(downloadSessionProvider));
}

typedef DownloadOptions = ({TranscodeDownloadModel? video, TranscodeMusicDownloadModel? music});

Future<DownloadOptions?> chooseDownloadOptions(BuildContext context, WidgetRef ref, {required bool music}) async {
  final settings = ref.read(clientSettingsProvider);
  DownloadOptions? options;
  if (music) {
    await showTranscodeMusicSettingsPopup(
      context: context,
      current: settings.transcodeMusicDownloadModel.copyWith(enabled: true),
      onChanged: (draft) => options = (video: null, music: draft),
    );
  } else {
    await showTranscodeSettingsPopup(
      context: context,
      current: settings.transcodeDownloadModel.copyWith(enabled: true),
      onChanged: (draft) => options = (video: draft, music: null),
    );
  }
  return options;
}
