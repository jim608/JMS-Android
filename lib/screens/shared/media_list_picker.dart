import 'package:material_ui/material_ui.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/library_search/library_search_model.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/providers/list_membership.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/outlined_text_field.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';

class MediaListPicker<T extends ItemBaseModel> extends ConsumerStatefulWidget {
  final List<ItemBaseModel> items;
  final bool playlist;
  final ValueChanged<T>? onOpen;
  final StateNotifierProvider<MediaListsNotifier<T>, MediaLists<T>> provider;
  const MediaListPicker({required this.items, required this.playlist, required this.provider, this.onOpen, super.key});

  @override
  ConsumerState<MediaListPicker<T>> createState() => _MediaListPickerState<T>();
}

class _MediaListPickerState<T extends ItemBaseModel> extends ConsumerState<MediaListPicker<T>> {
  final _name = TextEditingController();
  final _query = TextEditingController();
  String _filter = '';
  bool _searching = false;
  late final MediaListsNotifier<T> _owner;
  int? _selection;
  bool _writing = false;

  @override
  void initState() {
    super.initState();
    // Pin the account before any asynchronous work or user input.
    _owner = ref.read(widget.provider.notifier);
    _query.addListener(_onQuery);
    Future.microtask(_load);
  }

  void _onQuery() {
    final value = _query.value;
    if (!value.composing.isCollapsed) return;
    final next = value.text.trim().toLowerCase();
    if (_filter != next) setState(() => _filter = next);
  }

  @override
  void didUpdateWidget(covariant MediaListPicker<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selection = _selection;
    if (selection == null || !_current || identical(oldWidget.items, widget.items)) return;
    if (const IterableEquality<Object>().equals(
      oldWidget.items.map((e) => e.libraryKey),
      widget.items.map((e) => e.libraryKey),
    )) {
      return;
    }
    _owner.release(selection);
    _selection = null;
    Future.microtask(_load);
  }

  bool get _current =>
      mounted &&
      identical(ref.read(widget.provider.notifier), _owner) &&
      (_selection == null || _selection == _owner.generation);

  void _load() {
    if (!_current || (_writing && _selection != null)) return;
    _owner.setItems(widget.items);
    _selection = _owner.generation;
  }

  @override
  void dispose() {
    final selection = _selection;
    if (selection != null) _owner.release(selection);
    _query.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save({T? group, Future<ListMembership?>? lookup, bool remove = false}) async {
    if (!_current || _writing || _selection == null) return;
    final name = group?.name ?? _name.text.trim();
    if (group == null && name.isEmpty) return;
    setState(() => _writing = true);
    try {
      final success = group == null ? await _owner.create(name) : await _owner.apply(group, lookup!);
      if (!_current || success == null) return;
      final l = context.localized;
      if (success && group == null && _name.text.trim() == name) _name.clear();
      final message = !success
          ? l.somethingWentWrong
          : switch ((widget.playlist, remove)) {
              (true, true) => l.removedFromPlaylist(name),
              (true, false) => l.addedToPlaylist(name),
              (false, true) => l.removedFromCollection(name),
              (false, false) => l.addedToCollection(name),
            };
      JmsSnack.show(message, context: context);
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Widget _row(T group) {
    final lookup = _owner.membership(group);
    return FutureBuilder<ListMembership?>(
      key: ValueKey(group.id),
      future: lookup,
      builder: (context, snapshot) {
        final waiting = snapshot.connectionState != ConnectionState.done;
        final status = snapshot.data;
        if (status == null) {
          return ListTile(
            title: Text(group.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: waiting
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator.adaptive(strokeWidth: 2))
                : IconButton(
                    tooltip: context.localized.retry,
                    onPressed: _writing
                        ? null
                        : () => setState(() {
                            _owner.membership(group, retry: true);
                          }),
                    icon: const Icon(Icons.refresh),
                  ),
          );
        }
        final l = context.localized;
        if (status.needsEntryChoice) {
          return ListTile(
            title: Text(group.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(l.removeFromPlaylist),
            trailing: IconButton(
              tooltip: '${l.goTo} · ${group.name}',
              icon: const Icon(Icons.open_in_new),
              onPressed: _writing || widget.onOpen == null
                  ? null
                  : () {
                      if (!_current) return;
                      widget.onOpen!(group);
                      Navigator.of(context).pop();
                    },
            ),
          );
        }
        final checked = status.checked;
        final hint = widget.playlist ? l.addToPlaylist : l.addToCollection;
        void toggle() {
          if (!waiting && !_writing) _save(group: group, lookup: lookup, remove: status.remove);
        }

        final tile = CheckboxListTile(
          title: Text(group.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: checked == null ? Text('$hint · ${status.ids.length} / ${status.selected}') : null,
          value: checked,
          tristate: true,
          selected: status.remove,
          selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          onChanged: waiting || _writing ? null : (_) => toggle(),
        );
        return AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad
            ? FocusButton(
                onTap: toggle,
                child: Material(type: MaterialType.transparency, child: tile),
              )
            : tile;
      },
    );
  }

  Widget _input(bool loading) {
    final l = context.localized;
    final create = widget.playlist ? l.addToNewPlaylist : l.addToNewCollection;
    return Row(
      children: [
        Expanded(
          child: OutlinedTextField(
            key: ValueKey(_searching),
            label: _searching ? l.search : create,
            controller: _searching ? _query : _name,
            autoFocus: _searching,
            enabled: !_writing,
          ),
        ),
        if (_searching)
          IconButton(tooltip: l.clear, onPressed: _query.clear, icon: const Icon(Icons.clear))
        else
          ValueListenableBuilder(
            valueListenable: _name,
            builder: (context, value, _) => IconButton(
              tooltip: create,
              onPressed: _writing || loading || value.text.trim().isEmpty ? null : () => _save(),
              icon: const Icon(Icons.add_rounded),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(widget.provider);
    final current = identical(ref.watch(widget.provider.notifier), _owner) && _current;
    final l = context.localized;
    final count = widget.items.length;
    final title = switch ((widget.playlist, count)) {
      (true, 1) => l.addToPlaylist,
      (false, 1) => l.addToCollection,
      (true, _) => l.addItemsToPlaylist(count),
      (false, _) => l.addItemsToCollection(count),
    };
    final groups = current && _selection != null ? catalog.value ?? <T>[] : <T>[];
    final rows = _searching && _filter.isNotEmpty
        ? groups.where((item) => item.name.toLowerCase().contains(_filter)).toList()
        : groups;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (current && (_searching || groups.isNotEmpty))
                IconButton(
                  tooltip: l.search,
                  icon: Icon(_searching ? Icons.search_off : Icons.search),
                  onPressed: _writing ? null : () => setState(() => _searching = !_searching),
                ),
              if (current)
                IconButton(
                  tooltip: l.refresh,
                  onPressed: _writing || catalog.isLoading ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
              CloseButton(onPressed: () => Navigator.of(context).pop()),
            ],
          ),
          if (!current)
            Expanded(child: Center(child: Text(l.somethingWentWrong)))
          else
            Expanded(
              child: ListView.builder(
                key: ValueKey(_searching),
                itemCount: 1 + (rows.isEmpty ? 1 : rows.length),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      children: [
                        if (count == 1 && !_searching) ItemBottomSheetPreview(item: widget.items.first),
                        _input(!catalog.hasValue),
                        if (_writing) const LinearProgressIndicator(),
                      ],
                    );
                  }
                  if (rows.isNotEmpty) return _row(rows[index - 1]);
                  return Center(
                    child: catalog.isLoading
                        ? const CircularProgressIndicator.adaptive()
                        : catalog.hasError
                        ? TextButton(onPressed: _load, child: Text(l.retry))
                        : Text(_searching && _filter.isNotEmpty ? l.noResults : l.noItemsToShow),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
