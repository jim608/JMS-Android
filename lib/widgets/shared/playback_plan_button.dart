import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/connectivity_provider.dart' as network;
import 'package:jms/providers/playback_tuning_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/services/playback_tuning.dart';
import 'package:jms/util/bitrate_helper.dart';
import 'package:jms/util/diagnostic_event.dart';
import 'package:jms/widgets/shared/selectable_icon_button.dart';

class PlaybackPlanButton extends StatelessWidget {
  const PlaybackPlanButton({required this.item, super.key});
  final ItemBaseModel item;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final title = zh ? '播放預測與裝置設定' : 'Playback forecast and device settings';
    return Tooltip(
      message: title,
      child: SelectableIconButton(
        icon: Icons.speed_outlined,
        refreshOnEnd: false,
        onPressed: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            scrollable: true,
            content: SizedBox(width: 400, child: _Plan(item: item)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(MaterialLocalizations.of(context).closeButtonLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Plan extends ConsumerWidget {
  const _Plan({required this.item});
  final ItemBaseModel item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final video = item.streamModel?.videoStreams.firstOrNull;
    final connection = ref.watch(network.connectivityStatusProvider);
    final player = ref.watch(videoPlayerSettingsProvider);
    final settings = ref.watch(playbackTuningProvider);
    final tuning = ref.read(playbackTuningProvider.notifier);
    final private = ref.watch(
      userProvider.select((user) => user?.incognitoMode == true),
    );
    final previous = private ? null : tuning.lookup(video);
    final cellular = connection == network.ConnectionState.mobile;
    final offline = connection == network.ConnectionState.offline;
    final limit = mobilePlaybackLimit(
      cellular: cellular,
      enabled: settings.mobileSaver,
      configured: selectPlaybackBitrate(
        homeInternet: connection.homeInternet,
        maxHomeBitrate: player.maxHomeBitrate,
        maxInternetBitrate: player.maxInternetBitrate,
      ),
      sourceBitrate: video?.bitRate,
    );
    final forecast = forecastPlayback(
      video,
      limit,
      browser: kIsWeb,
      nativeSdr: player.wantedPlayer == PlayerOptions.nativePlayer,
    );
    final prediction = offline
        ? (zh ? '離線 · 需有本機檔案' : 'Offline · local copy required')
        : switch (forecast) {
            PlaybackForecast.unknown =>
              zh ? '缺少影片資訊，開播後確認' : 'Insufficient metadata for a prediction',
            PlaybackForecast.direct => zh ? '預期可直接播放' : 'Direct Play likely',
            PlaybackForecast.bandwidth =>
              zh ? '位元率超過上限，可能轉碼' : 'Above bitrate limit · transcoding likely',
            PlaybackForecast.compatibility =>
              zh
                  ? '播放設定不支援此格式，可能轉碼'
                  : 'Format outside player profile · transcoding likely',
          };
    final canTune = !kIsWeb && player.wantedPlayer == PlayerOptions.libMPV;
    final requested = player.hardwareAccel;
    final priorHardware = previous?.decoder == DiagnosticDecoder.hardware;
    final active = ref.watch(playBackModel.select((m) => m != null));
    final hint = kIsWeb
        ? (zh ? '瀏覽器決定解碼方式' : 'Browser selects decoder')
        : requested
        ? (zh ? '優先使用硬體解碼' : 'Hardware decoding requested')
        : (zh ? '已指定軟體解碼' : 'Software decoding requested');
    final link = switch (connection) {
      network.ConnectionState.mobile => zh ? '行動網路' : 'Cellular',
      network.ConnectionState.ethernet => zh ? '有線網路' : 'Ethernet',
      network.ConnectionState.wifi => 'Wi-Fi',
      network.ConnectionState.vpn => 'VPN',
      network.ConnectionState.offline => '',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(prediction, style: Theme.of(context).textTheme.titleMedium),
        if (video != null)
          Text(
            [
              video.prettyName,
              if ((video.bitRate ?? 0) > 0)
                '${(video.bitRate! / 1000000).toStringAsFixed(1)} Mbps',
            ].join(' · '),
          ),
        if (!offline) Text('$link · ${limit.label(context)}'),
        Text(hint),
        if (video != null &&
            video.width >= 3840 &&
            previous?.decoder != DiagnosticDecoder.hardware)
          Text(
            zh
                ? '尚無此類 4K 硬解紀錄。若有掉幀，可改用較低位元率。'
                : 'No confirmed hardware decode for this 4K format. Try a lower bitrate if frames drop.',
          ),
        Text(
          zh
              ? '預測依目前片源及設定。實際結果以開播後的播放資訊為準。'
              : 'Based on the selected source and settings. Check playback details after starting.',
        ),
        const Divider(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(zh ? '行動網路節省流量' : 'Cellular data saver'),
          subtitle: Text(
            zh
                ? '開播時，已知高位元率的影片會要求限制在 6 Mbps。保留較低的手動上限。'
                : 'Request up to 6 Mbps for known high-bitrate videos at startup. Lower limits still apply.',
          ),
          value: settings.mobileSaver,
          onChanged: tuning.setSaver,
        ),
        if (canTune) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              zh ? '記住本機順暢設定' : 'Remember smooth playback on this device',
            ),
            subtitle: Text(
              private
                  ? (zh ? '隱私模式暫停學習' : 'Paused in private mode')
                  : zh
                  ? '按編碼和解析度記住穩定的直接播放設定，優先選用同語言字幕格式並調整環境光負載。解碼器由你決定。'
                  : 'Learn from stable Direct Play by codec and resolution. Prefer a matching subtitle format in the same language and adapt ambient load. Decoder changes are manual.',
            ),
            value: settings.learning,
            onChanged: private ? null : tuning.setLearning,
          ),
          if (previous != null) ...[
            Text(
              [
                zh ? '本機順暢紀錄' : 'Smooth on this device',
                priorHardware
                    ? (zh ? '硬解' : 'Hardware')
                    : (zh ? '軟解' : 'Software'),
                previous.subtitle.name.toUpperCase(),
                switch (previous.ambient) {
                  AmbientWork.normal => zh ? '一般負載' : 'Normal load',
                  AmbientWork.reduced => zh ? '降低負載' : 'Reduced load',
                  AmbientWork.suspended => zh ? '暫停環境光' : 'Ambient paused',
                },
              ].join(' · '),
            ),
            if (requested != priorHardware)
              TextButton(
                onPressed: active
                    ? null
                    : () => ref
                          .read(videoPlayerSettingsProvider.notifier)
                          .setHardwareAccel(priorHardware),
                child: Text(
                  zh ? '將預設解碼改為此設定' : 'Use this decoder setting by default',
                ),
              ),
          ],
          TextButton(
            onPressed: tuning.clearProfiles,
            child: Text(zh ? '清除本機順暢紀錄' : 'Clear device history'),
          ),
        ],
      ],
    );
  }
}
