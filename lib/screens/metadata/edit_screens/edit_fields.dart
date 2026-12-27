import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show PersonKind;
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/providers/edit_item_provider.dart';
import 'package:jms/screens/shared/file_picker.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/media/external_urls.dart';
import 'package:jms/screens/shared/outlined_text_field.dart';
import 'package:jms/util/jelly_id.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/string_extensions.dart';
import 'package:jms/widgets/shared/adaptive_date_picker.dart';
import 'package:jms/widgets/shared/enum_selection.dart';
import 'package:jms/widgets/shared/item_actions.dart';

class EditFields extends ConsumerStatefulWidget {
  final bool advanced;
  const EditFields({required this.advanced, super.key});

  @override
  ConsumerState<EditFields> createState() => _EditFieldsState();
}

class _EditFieldsState extends ConsumerState<EditFields> {
  final _controllers = <String, TextEditingController>{};
  final _expanded = <String>{};
  PersonKind _personType = PersonKind.actor;
  late final _editor = ref.read(editItemProvider.notifier);
  late Map<String, dynamic> _fields = _load();

  Map<String, dynamic> _load() => (widget.advanced ? _editor.advancedFields : _editor.getFields) ?? const {};

  TextEditingController _control(String name, [String initial = '']) =>
      _controllers.putIfAbsent(name, () => TextEditingController(text: initial));

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _label(String key) {
    final l = context.localized;
    return switch (key) {
      'Name' => l.name,
      'OriginalTitle' => l.editorOriginalTitle,
      'Path' => l.path,
      'Overview' => l.overview,
      'PremiereDate' => l.releaseDate,
      'DateCreated' => l.dateAdded,
      'ProductionYear' => l.year(1),
      'DisplayOrder' => l.editorEpisodeOrder,
      'Status' => l.editorShowStatus,
      'People' || 'Cast' => l.castAndCrew,
      'ExternalUrls' => l.editorLinks,
      'Genres' => l.genre(2),
      'Studios' => l.studio(2),
      'SeriesStudio' => l.editorSeriesStudio,
      'Tags' => l.tags,
      'CommunityRating' => l.communityRating,
      'OfficialRating' => l.contentRating,
      'CustomRating' => l.editorCustomRating,
      'ProductionLocations' => l.editorLocations,
      'Runtime' || 'RunTimeTicks' => l.runtimeMinutesTitle,
      'IndexNumber' => l.episode(1),
      'ParentIndexNumber' => l.season(1),
      'SeriesName' => l.editorSeriesName,
      'LockData' => l.editorLock,
      'LockedFields' => l.editorLocks,
      _ => key.toUpperCaseSplit(),
    };
  }

  void _set(String field, dynamic value) {
    if (!mounted) return;
    _editor.updateField(MapEntry(field, value));
    setState(() => _fields = _load());
  }

  List<dynamic> _raw(String key) => List.of(ref.read(editItemProvider).editedJson?[key] as List? ?? const []);

  @override
  Widget build(BuildContext context) {
    ref.watch(editItemProvider.select((model) => model.invalidNumbers));
    final rows = <({String field, int index})>[];
    // Flatten only the expanded rows. Keep long cast and tag lists lazy.
    _fields.forEach((field, value) {
      rows.add((field: field, index: -1));
      if (value is List && _expanded.contains(field)) {
        for (int i = 0; i <= value.length; i++) {
          rows.add((field: field, index: i));
        }
      }
    });
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final (:field, :index) = rows[i];
        final value = _fields[field];
        return Padding(
          key: ValueKey((field, index)),
          padding: EdgeInsets.symmetric(vertical: index == -1 ? 8 : 2),
          child: value is List && index >= 0
              ? index == value.length
                    ? _addition(field)
                    : _row(field, value[index], index)
              : _field(field, value),
        );
      },
    );
  }

  Widget _field(String field, dynamic value) {
    final l = context.localized;
    final label = _label(field);
    void set(dynamic next) => _set(field, next);
    return switch (value) {
      String text => OutlinedTextField(
        label: label,
        controller: _control(field, text),
        maxLines: field == 'Overview' ? 5 : 1,
        onChanged: (s) => _editor.updateField(MapEntry(field, s)),
      ),
      int() || double() || Duration() => _number(field, value),
      DateTime day => Row(
        children: [
          Expanded(
            child: TextButton(
              onPressed: () => _pick(field, day),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.labelLarge),
                  Text(MaterialLocalizations.of(context).formatMediumDate(day)),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: label,
            onPressed: () => _pick(field, day, calendar: true),
            icon: const Icon(Icons.calendar_month_outlined),
          ),
        ],
      ),
      bool active => _switch(label, active, set),
      Map<EditorLockedFields, bool> locks => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleMedium),
          Text(l.editorLockHelp),
          for (final entry in locks.entries)
            _switch(_label(entry.key.value), !entry.value, (enabled) {
              final fields = _raw(field);
              if (enabled) {
                fields.removeWhere((v) => v == entry.key.value);
              } else {
                fields.add(entry.key.value);
              }
              set(fields);
            }),
        ],
      ),
      Map<String, bool> choices => _choice(label, choices.keys.where((key) => choices[key]!).firstOrNull ?? '', {
        '',
        ...choices.keys,
      }, set),
      ShowStatus status => _choice(label, status.value, ShowStatus.values.map((s) => s.value), set),
      DisplayOrder order => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _choice(label, order.value, DisplayOrder.values.map((o) => o.value), set, split: true),
          Text(l.editorOrderHelp),
        ],
      ),
      List rows => Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() {
            if (!_expanded.remove(field)) _expanded.add(field);
          }),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(child: Text(label, style: Theme.of(context).textTheme.titleMedium)),
                Text('${rows.length}'),
                Icon(_expanded.contains(field) ? Icons.expand_less : Icons.expand_more),
              ],
            ),
          ),
        ),
      ),
      _ => Text(label),
    };
  }

  Widget _number(String key, dynamic value) {
    final invalid = ref.read(editItemProvider).invalidNumbers[key];
    final initial = value is Duration ? value.inMinutes.toString() : value.toString();
    return OutlinedTextField(
      label: _label(key),
      controller: _control(key, invalid ?? initial),
      keyboardType: TextInputType.numberWithOptions(decimal: value is double),
      errorText: invalid != null ? context.localized.editorInvalid : null,
      inputFormatters: value is double ? null : [FilteringTextInputFormatter.digitsOnly],
      onChanged: (raw) {
        final parsed = int.tryParse(raw);
        final num? next = switch (value) {
          double() => double.tryParse(raw.replaceAll(',', '.')),
          Duration() => parsed != null && parsed <= 15372286728 ? parsed * 600000000 : null,
          _ => parsed != null && parsed <= 2147483647 ? parsed : null,
        };
        _editor.updateNumber(key, raw, next);
      },
    );
  }

  Future<void> _pick(String name, DateTime day, {bool calendar = false}) async {
    final next = await showAdaptiveDatePicker(context, initialDateTime: day, useCalendar: calendar);
    if (next != null && mounted) _set(name, next.toIso8601String());
  }

  Widget _switch(String label, bool value, ValueChanged<bool> onChange) => Row(
    children: [
      Expanded(child: Text(label)),
      Semantics(
        label: label,
        child: Switch(value: value, onChanged: onChange),
      ),
    ],
  );

  Widget _choice(
    String name,
    String current,
    Iterable<String> values,
    ValueChanged<String> onChange, {
    bool split = false,
  }) {
    String display(String value) => value.isEmpty
        ? context.localized.editorUnnamed
        : split
        ? value.toUpperCaseSplit()
        : value;
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(name),
        EnumBox<String>(
          current: display(current),
          menuTitle: name,
          itemBuilder: (context) => [
            for (final item in values)
              ItemActionButton(label: Text(display(item)), selected: current == item, action: () => onChange(item)),
          ],
        ),
      ],
    );
  }

  Widget _row(String field, dynamic entry, int index) {
    final l = context.localized;
    final name = switch (entry) {
      String text => text,
      Person person => person.name,
      ExternalUrls link => link.name,
      Studio studio => studio.name,
      _ => '',
    };
    return Row(
      children: [
        if (entry is Person) ...[
          CircleAvatar(child: Text(name.isEmpty ? '?' : name.getInitials())),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name),
              if (entry is Person)
                Text(
                  [entry.role, entry.type?.value ?? ''].where((s) => s.isNotEmpty).join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
        if (entry is ExternalUrls)
          IconButton(
            tooltip: l.editorOpenLink,
            icon: const Icon(Icons.open_in_browser),
            onPressed: validWebLink(entry.url) ? () => launchUrl(context, entry.url) : null,
          ),
        IconButton(
          tooltip: '${l.editorRemove} $name',
          icon: const Icon(Icons.remove),
          onPressed: () => _set(field, _raw(field)..removeAt(index)),
        ),
      ],
    );
  }

  Widget _addition(String field) {
    final l = context.localized;
    final name = _control('$field.name');
    final extra = _control('$field.extra');
    final person = field == 'People';
    final link = field == 'ExternalUrls';
    void add() {
      final text = name.text.trim(), detail = extra.text.trim();
      if (text.isEmpty) return;
      if (link && !validWebLink(detail)) {
        JmsSnack.show(l.invalidUrl, context: context);
        return;
      }
      final data = switch (field) {
        'People' => Person(id: jellyId, name: text, type: _personType, role: detail).toPerson().toJson(),
        'ExternalUrls' => ExternalUrls(name: text, url: detail).toMap(),
        'Studios' => {'Id': jellyId, 'Name': text},
        _ => text,
      };
      _set(field, _raw(field)..add(data));
      name.clear();
      extra.clear();
      _personType = PersonKind.actor;
    }

    return Column(
      spacing: 8,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedTextField(
          controller: name,
          label: link || person ? l.name : l.editorAdd,
          onSubmitted: link || person ? null : (_) => add(),
          textInputAction: link || person ? TextInputAction.next : TextInputAction.done,
        ),
        if (person)
          _choice(
            l.castAndCrew,
            _personType.name,
            PersonKind.values.where((p) => p != PersonKind.swaggerGeneratedUnknown).map((p) => p.name),
            (kind) => setState(() => _personType = PersonKind.values.byName(kind)),
            split: true,
          ),
        if (link || person)
          OutlinedTextField(controller: extra, label: person ? l.editorRole : l.url, onSubmitted: (_) => add()),
        FilledButton.tonalIcon(onPressed: add, icon: const Icon(Icons.add), label: Text(l.editorAdd)),
      ],
    );
  }
}
