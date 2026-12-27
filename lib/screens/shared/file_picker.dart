import 'package:desktop_drop/desktop_drop.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/outlined_text_field.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:path/path.dart' as p;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class JmsFile {
  final String name;
  final String? path;
  final Uint8List? data;
  JmsFile({required this.name, this.path, this.data});

  static final Set<String> imageTypes = {"png", "jpg", "jpeg", "webp", "gif"};

  @override
  String toString() => 'JmsFile(name: $name, path: $path, data: ${data?.length})';
}

class FilePickerBar extends ConsumerStatefulWidget {
  final Function(List<JmsFile> file)? onFilesPicked;
  final Function(String url)? urlPicked;
  final Set<String> extensions;
  final bool multipleFiles;
  final double stripesAngle;
  const FilePickerBar({
    this.onFilesPicked,
    this.urlPicked,
    this.multipleFiles = false,
    this.stripesAngle = -0.90,
    this.extensions = const {},
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _FilePickerBarState();
}

class _FilePickerBarState extends ConsumerState<FilePickerBar> {
  final controller = TextEditingController();
  bool dragStart = false, inputField = false, invalid = false, loading = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _submit(String value) {
    final url = value.trim();
    if (!validWebLink(url)) {
      setState(() => invalid = true);
      return;
    }
    widget.urlPicked?.call(url);
    controller.clear();
    setState(() => inputField = invalid = false);
  }

  Future<void> _read({List<DropItem>? drop}) async {
    if (loading) return;
    setState(() {
      dragStart = false;
      loading = true;
    });
    bool hasTemporaryFiles = false;
    try {
      final files = <({String name, String? path, Future<Uint8List> Function() read})>[];
      if (drop != null) {
        for (final item in drop) {
          files.add((name: item.name, path: item.path, read: item.readAsBytes));
        }
      } else {
        final extensions = widget.extensions.toList();
        final picked = widget.multipleFiles
            ? await FilePicker.pickFiles(allowedExtensions: extensions, type: FileType.custom)
            : [?await FilePicker.pickFile(allowedExtensions: extensions, type: FileType.custom)];
        hasTemporaryFiles = picked.isNotEmpty;
        if (!mounted) return;
        for (final item in picked) {
          files.add((name: item.name, path: kIsWeb ? null : item.path, read: item.readAsBytes));
        }
      }
      if (files.isEmpty) return;
      final result = <JmsFile>[];
      for (final file in widget.multipleFiles ? files : [files.last]) {
        final ext = p.extension(file.name).toLowerCase();
        if (widget.extensions.isNotEmpty && (ext.length < 2 || !widget.extensions.contains(ext.substring(1)))) continue;
        final bytes = await file.read();
        if (!mounted) return;
        if (bytes.isNotEmpty) result.add(JmsFile(name: file.name, path: file.path, data: bytes));
      }
      if (result.isEmpty) throw const FormatException();
      widget.onFilesPicked?.call(result);
    } catch (_) {
      if (mounted) JmsSnack.show(context.localized.somethingWentWrong, context: context);
    } finally {
      if (hasTemporaryFiles &&
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
        try {
          await FilePicker.clearTemporaryFiles();
        } catch (_) {
          // The bytes have already been copied. Cache maintenance must not resubmit an upload.
        }
      }
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.localized;
    final offColor = theme.colorScheme.secondaryContainer;
    final onColor = offColor.withValues(alpha: 0.70);
    return DropTarget(
      enable: !inputField && !loading,
      onDragEntered: (_) => setState(() => dragStart = true),
      onDragDone: (details) => _read(drop: details.files),
      onDragExited: (_) => setState(() => dragStart = false),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment(widget.stripesAngle, 0),
            stops: const [0, 0.5, 0.5, 1],
            colors: [offColor, offColor, onColor, onColor],
            tileMode: TileMode.repeated,
          ),
        ),
        child: loading
            ? const Center(child: CircularProgressIndicator.adaptive())
            : inputField
            ? Column(
                children: [
                  OutlinedTextField(
                    label: l.url,
                    controller: controller,
                    autoFocus: true,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    onSubmitted: _submit,
                    errorText: invalid ? l.invalidUrl : null,
                    onChanged: (_) {
                      if (invalid) setState(() => invalid = false);
                    },
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(onPressed: () => setState(() => inputField = invalid = false), child: Text(l.cancel)),
                      FilledButton(onPressed: () => _submit(controller.text), child: Text(l.editorAdd)),
                    ],
                  ),
                ],
              )
            : Wrap(
                alignment: WrapAlignment.spaceEvenly,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  if (AdaptiveLayout.of(context).isDesktop || kIsWeb)
                    Text(
                      l.editorDrop,
                      style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSecondaryContainer),
                    ),
                  TextButton(onPressed: () => setState(() => inputField = true), child: Text(l.url)),
                  FilledButton(
                    onPressed: dragStart ? null : () => _read(),
                    child: Text(widget.multipleFiles ? l.editorFiles : l.editorFile),
                  ),
                ],
              ),
      ),
    );
  }
}

bool validWebLink(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty &&
      !url.contains(RegExp(r'\s'));
}
