import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/util/localization_helper.dart';

class SettingsDiagnosticsInformation extends ConsumerWidget {
  const SettingsDiagnosticsInformation({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(diagnosticsProvider);
    final labels = context.localized;
    return Column(
      children: [
        SwitchListTile(
          title: Text(labels.jmsDiagnosticsTitle),
          subtitle: Text(
            settings.configured
                ? labels.jmsDiagnosticsHint
                : labels.jmsDiagnosticsUnconfigured,
          ),
          value: settings.enabled,
          onChanged: !settings.configured && !settings.enabled
              ? null
              : (value) async {
                  if (value) {
                    final generation = settings.generation;
                    final receiver = settings.endpointValue;
                    final accepted = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        scrollable: true,
                        title: Text(labels.jmsDiagnosticsTitle),
                        content: Text(
                          '${labels.jmsDiagnosticsConsent}\n\n$receiver',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: Text(labels.cancel),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: Text(labels.jmsDiagnosticsEnable),
                          ),
                        ],
                      ),
                    );
                    if (accepted != true ||
                        settings.generation != generation ||
                        settings.endpointValue != receiver) {
                      return;
                    }
                  }
                  final saved = await settings.setEnabled(value);
                  if (!saved && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(labels.jmsDiagnosticsSaveError)),
                    );
                  }
                },
        ),
        if (settings.enabled)
          ListTile(
            title: Text(labels.jmsExtendedDiagnostics),
            subtitle: Text(
              settings.extendedEnabled
                  ? labels.jmsExtendedDiagnosticsOn
                  : labels.jmsExtendedDiagnosticsHint,
            ),
            trailing: Icon(
              settings.extendedEnabled
                  ? Icons.check_circle_outline
                  : Icons.chevron_right,
            ),
            onTap: () => _toggleExtended(context, settings),
          ),
        ListTile(
          leading: Icon(
            settings.serverProvided ? Icons.dns_outlined : Icons.cloud_outlined,
          ),
          title: Text(labels.jmsDiagnosticsEndpoint),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (settings.endpointValue.isNotEmpty)
                Text(settings.endpointValue),
              if (settings.serverProvided) Text(labels.server),
              Text(labels.jmsDiagnosticsEndpointHint),
            ],
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () => _editEndpoint(context, settings),
        ),
      ],
    );
  }

  Future<void> _toggleExtended(
    BuildContext context,
    DiagnosticsSettings settings,
  ) async {
    final labels = context.localized;
    final generation = settings.generation;
    final extended = !settings.extendedEnabled;
    if (extended) {
      final receiver = settings.endpointValue;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(labels.jmsExtendedDiagnostics),
          content: Text('${labels.jmsExtendedDiagnosticsConsent}\n\n$receiver'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(labels.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(labels.jmsDiagnosticsEnable),
            ),
          ],
        ),
      );
      if (!context.mounted ||
          accepted != true ||
          settings.generation != generation ||
          !settings.enabled ||
          settings.endpointValue != receiver) {
        return;
      }
    }
    final saved = await settings.setEnabled(true, extended: extended);
    if (!saved && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(labels.jmsDiagnosticsSaveError)));
    }
  }

  Future<void> _editEndpoint(
    BuildContext context,
    DiagnosticsSettings settings,
  ) async {
    final labels = context.localized;
    final scope = settings.activeServerScope;
    final receiver = settings.endpointValue;
    final value = await showDialog<String>(
      context: context,
      builder: (context) => _EndpointDialog(value: settings.endpointValue),
    );
    if (value == null ||
        settings.activeServerScope != scope ||
        settings.endpointValue != receiver) {
      return;
    }
    final saved = await settings.setEndpoint(value);
    if (!saved && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(labels.jmsDiagnosticsInvalidEndpoint)),
      );
    }
  }
}

class _EndpointDialog extends StatefulWidget {
  const _EndpointDialog({required this.value});
  final String value;

  @override
  State<_EndpointDialog> createState() => _EndpointDialogState();
}

class _EndpointDialogState extends State<_EndpointDialog> {
  late final controller = TextEditingController(text: widget.value);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.localized;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return AlertDialog(
      scrollable: true,
      insetPadding: keyboardOpen
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
          : null,
      actionsPadding: keyboardOpen
          ? const EdgeInsets.fromLTRB(16, 0, 16, 8)
          : null,
      title: Text(labels.jmsDiagnosticsEndpoint),
      content: TextField(
        controller: controller,
        keyboardType: TextInputType.url,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: labels.jmsDiagnosticsEndpoint,
          helperText: labels.jmsDiagnosticsEndpointHint,
          helperMaxLines: 4,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(labels.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: Text(labels.save),
        ),
      ],
    );
  }
}
