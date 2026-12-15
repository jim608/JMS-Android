import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/screens/crash_screen/crash_screen.dart';
import 'package:fladder/screens/settings/settings_list_tile.dart';
import 'package:fladder/screens/settings/settings_scaffold.dart';
import 'package:fladder/screens/settings/widgets/settings_update_information.dart';
import 'package:fladder/screens/settings/widgets/settings_diagnostics_information.dart';
import 'package:fladder/screens/shared/fladder_icon.dart';
import 'package:fladder/screens/shared/fladder_logo.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/application_info.dart';
import 'package:fladder/util/brand.dart';
import 'package:fladder/util/build_info.dart';
import 'package:fladder/util/list_padding.dart';
import 'package:fladder/util/localization_helper.dart';

@RoutePage()
class AboutSettingsPage extends ConsumerWidget {
  const AboutSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final applicationInfo = ref.watch(applicationInfoProvider);

    return SettingsScaffold(
      label: ref.watch(classicInterfaceProvider) ? "" : context.localized.about,
      items: [
        const FladderLogo(),
        Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(context.localized.aboutVersion(applicationInfo.versionAndPlatform)),
            Text(context.localized.aboutBuild(applicationInfo.buildNumber)),
            const SelectableText(JmsBuildInfo.id),
            const SizedBox(height: 16),
            const Text(Brand.fullName),
          ],
        ),
        const FractionallySizedBox(widthFactor: 0.25, child: Divider(indent: 16, endIndent: 16)),
        const JmsProjectLinks(),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.tonal(
              onPressed: () => showLicensePage(
                context: context,
                applicationIcon: const FladderIcon(size: 55),
                applicationVersion: applicationInfo.versionPlatformBuild,
                applicationName: Brand.name,
                applicationLegalese: context.localized.jmsSourceAttribution,
                useRootNavigator: true,
              ),
              child: Text(context.localized.aboutLicenses),
            ),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.tonal(
              onPressed: () => showDialog(context: context, builder: (context) => const CrashScreen()),
              child: Text(context.localized.errorLogs),
            ),
          ],
        ),
        const SettingsUpdateInformation(),
        const SettingsDiagnosticsInformation(),
      ].addInBetween(const SizedBox(height: 16)),
    );
  }
}

/// Public links only. Never append the active account, server, or diagnostic log.
class JmsProjectLinks extends StatelessWidget {
  const JmsProjectLinks({super.key, this.openExternalLink});

  final Future<bool> Function(Uri)? openExternalLink;

  Future<void> _open(BuildContext context, String title, String address, bool useQr) async {
    if (!useQr) {
      try {
        final uri = Uri.parse(address);
        final launched = await (openExternalLink?.call(uri) ?? launchUrl(uri, mode: LaunchMode.externalApplication));
        if (launched) return;
      } catch (_) {
        // Devices without a browser can still show the same public URL.
      }
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.localized.jmsScanProjectLink, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            SizedBox.square(
              dimension: 224,
              child: PrettyQrView(
                qrImage: QrImage(QrCode.fromData(data: address, errorCorrectLevel: QrErrorCorrectLevel.M)),
                decoration: const PrettyQrDecoration(
                  quietZone: PrettyQrPixelsQuietZone(24),
                  background: Colors.white,
                  shape: PrettyQrSmoothSymbol(color: Colors.black),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SelectableText(address, textAlign: TextAlign.center),
          ],
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.localized.close),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.localized;
    final layout = AdaptiveLayout.of(context);
    final useQr =
        layout.viewSize == ViewSize.television || layout.controllerMode || layout.inputDevice == InputDevice.dPad;
    final external = Icon(useQr ? Icons.qr_code_rounded : Icons.open_in_new_rounded);
    return Column(
      children: [
        SettingsListTile(
          icon: Icons.bug_report_outlined,
          label: Text(labels.jmsReportProblem),
          trailing: external,
          onTap: () => _open(context, labels.jmsReportProblem, Brand.issueTracker, useQr),
        ),
        SettingsListTile(
          icon: Icons.code_rounded,
          label: Text(labels.jmsProjectSource),
          trailing: external,
          onTap: () => _open(context, labels.jmsProjectSource, Brand.projectSource, useQr),
        ),
        ExpansionTile(
          title: Text(labels.aboutLicenses),
          children: [
            ListTile(
              title: Text(labels.jmsSourceAttribution),
              subtitle: const Text('GPL-3.0 / Noto Sans CJK: SIL OFL 1.1'),
              trailing: external,
              onTap: () => _open(context, labels.jmsSourceAttribution, Brand.upstreamSource, useQr),
            ),
          ],
        ),
      ],
    );
  }
}
