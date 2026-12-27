import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:material_ui/material_ui.dart';

import 'package:jms/util/localization_helper.dart';

Future<void> showLibraryPlayOptions(
  BuildContext context,
  String label, {
  AsyncCallback? playVideos,
  AsyncCallback? playMusic,
  AsyncCallback? viewGallery,
}) async {
  final actions = [
    if (playVideos != null) (context.localized.playVideos, playVideos),
    if (playMusic != null) (context.localized.playMusic, playMusic),
    if (viewGallery != null) (context.localized.viewPhotos, viewGallery),
  ];
  if (actions.isEmpty) return;
  if (actions.length == 1) return actions.single.$2();

  final selected = await showDialog<AsyncCallback>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(label, style: Theme.of(context).textTheme.titleLarge),
              const Divider(),
              for (final (name, action) in actions)
                TextButton(
                  onPressed: () {
                    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context, action);
                  },
                  child: Text(name),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  if (selected != null && context.mounted && ModalRoute.of(context)?.isCurrent != false) await selected();
}
