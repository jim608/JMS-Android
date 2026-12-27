import 'package:material_ui/material_ui.dart';

import 'package:jms/models/syncing/transcode_download_model.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/widgets/transcode_editor.dart';
import 'package:jms/util/localization_helper.dart';

Future<void> showTranscodeSettingsPopup({
  required BuildContext context,
  required TranscodeDownloadModel current,
  required ValueChanged<TranscodeDownloadModel> onChanged,
  VoidCallback? onClosed,
}) => showTranscodeEditor(context, TranscodeSettingsPopup(current: current, onChanged: onChanged, onClosed: onClosed));

class TranscodeSettingsPopup extends TranscodeEditor<TranscodeDownloadModel> {
  const TranscodeSettingsPopup({required super.current, required super.onChanged, super.onClosed, super.key});
  @override
  List<Widget> fields(BuildContext context, TranscodeDownloadModel draft, ValueChanged<TranscodeDownloadModel> change) {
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
        local.resolutionLabel,
        draft.maxHeight,
        MaxHeight.values,
        (e) => e.label,
        (e) => change(draft.copyWith(maxHeight: e)),
      ),
      choice(
        local.videoCodecLabel,
        draft.videoCodec,
        VideoCodec.values,
        (e) => e.name,
        (e) => change(draft.copyWith(videoCodec: e)),
      ),
      choice(
        local.audioCodecLabel,
        draft.audioCodec,
        AudioCodec.values,
        (e) => e.name,
        (e) => change(draft.copyWith(audioCodec: e)),
      ),
      choice(
        local.containerLabel,
        draft.container,
        VideoContainer.values,
        (e) => e.name,
        (e) => change(draft.copyWith(container: e)),
      ),
    ];
  }
}
