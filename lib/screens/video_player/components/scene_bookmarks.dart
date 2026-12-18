import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/providers/remote_playback_port_provider.dart';
import 'package:jms/providers/scene_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/scene_store.dart';

String _time(int ms) => Duration(milliseconds: ms).toString().split('.').first;

class SceneBookmarks extends ConsumerWidget {
  const SceneBookmarks({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(sceneProvider);
    if (store == null) return const SizedBox.shrink();
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final title = zh ? '場景書籤' : 'Scene bookmarks';
    return ListTile(
      leading: const Icon(Icons.bookmarks_outlined),
      title: Text(title),
      onTap: () async {
        final model = ref.read(playBackModel);
        final occurrence = model?.currentPlaylistItemId;
        final time = ref.read(mediaPlaybackProvider).position.inMilliseconds;
        bool valid() =>
            context.mounted &&
            ref.read(sceneProvider)?.key == store.key &&
            ref.read(playBackModel)?.currentPlaylistItemId == occurrence &&
            ref.read(playBackModel)?.reportingScope?.isOwned != false;
        final chosen = await showDialog<int>(
          context: context,
          builder: (context) => _SceneDialog(
            store: store,
            ms: time,
            valid: valid,
            title: title,
            zh: zh,
          ),
        );
        if (chosen == null ||
            !context.mounted ||
            !valid() ||
            ref.read(remotePlaybackPortProvider).blockedBySyncPlay) {
          return;
        }
        final player = ref.read(videoPlayerProvider);
        Navigator.of(context).pop();
        await player.seek(Duration(milliseconds: chosen));
      },
    );
  }
}

class _SceneDialog extends ConsumerStatefulWidget {
  const _SceneDialog({
    required this.store,
    required this.ms,
    required this.valid,
    required this.zh,
    required this.title,
  });
  final SceneStore store;
  final int ms;
  final bool Function() valid;
  final bool zh;
  final String title;
  @override
  ConsumerState<_SceneDialog> createState() => _SceneState();
}

class _SceneState extends ConsumerState<_SceneDialog> {
  final note = TextEditingController();
  bool saving = false, failed = false;
  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> edit(int ms, String? value) async {
    if (saving || !widget.valid()) return;
    setState(() => saving = true);
    final ok = await widget.store.save(ms, value);
    if (!mounted) return;
    if (ok && value != null) note.clear();
    setState(() {
      saving = false;
      failed = !ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(sceneProvider);
    final zh = widget.zh;
    if (!widget.valid()) {
      return AlertDialog(content: Text(zh ? '影片已變更' : 'Playback changed'));
    }
    final entries = widget.store.list();
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: note,
              maxLength: 120,
              decoration: InputDecoration(
                labelText: zh ? '備註（選填）' : 'Optional note',
                hintText: _time(widget.ms),
              ),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: saving ? null : () => edit(widget.ms, note.text),
              label: Text('${zh ? '儲存' : 'Save'}  ${_time(widget.ms)}'),
            ),
            if (failed)
              Text(
                zh
                    ? '無法儲存，每部影片最多 100 筆'
                    : 'Could not save. Limit of 100 per video.',
              ),
            for (final entry in entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_time(entry['ms'] as int)),
                subtitle: entry['note'] == ''
                    ? null
                    : Text(entry['note'] as String),
                onTap: saving
                    ? null
                    : () => Navigator.of(context).pop(entry['ms']),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: zh ? '刪除' : 'Delete',
                  onPressed: saving
                      ? null
                      : () => edit(entry['ms'] as int, null),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}
