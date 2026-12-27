import 'package:material_ui/material_ui.dart';

import 'package:jms/models/syncing/transcode_music_download_model.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/widgets/transcode_editor.dart';
import 'package:jms/util/localization_helper.dart';

Future<void> showTranscodeMusicSettingsPopup({
  required BuildContext context,
  required TranscodeMusicDownloadModel current,
  required ValueChanged<TranscodeMusicDownloadModel> onChanged,
  VoidCallback? onClosed,
}) => showTranscodeEditor(
  context,
  TranscodeMusicSettingsPopup(current: current, onChanged: onChanged, onClosed: onClosed),
);

class TranscodeMusicSettingsPopup extends TranscodeEditor<TranscodeMusicDownloadModel> {
  const TranscodeMusicSettingsPopup({required super.current, required super.onChanged, super.onClosed, super.key});
  @override
  List<Widget> fields(
    BuildContext context,
    TranscodeMusicDownloadModel draft,
    ValueChanged<TranscodeMusicDownloadModel> change,
  ) {
    final local = context.localized;
    return [
      SettingsListTile(
        label: Text(local.enabled),
        trailing: Switch(
          value: draft.enabled,
          onChanged: (value) => change(draft.copyWith(enabled: value)),
        ),
        onTap: () => change(draft.copyWith(enabled: !draft.enabled)),
      ),
      bitRate(context, draft.maxBitrate, (e) => change(draft.copyWith(maxBitrate: e))),
      choice(
        local.audioCodecLabel,
        draft.audioCodec,
        MusicAudioCodec.values,
        (e) => e.label,
        (e) => change(draft.copyWith(audioCodec: e)),
      ),
      choice(
        local.containerLabel,
        draft.container,
        MusicContainer.values,
        (e) => e.label,
        (e) => change(draft.copyWith(container: e)),
      ),
    ];
  }
}
