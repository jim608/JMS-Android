import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_typeahead/flutter_typeahead.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/library_search_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:jms/screens/shared/outlined_text_field.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/localization_helper.dart';

class SuggestionSearchBar extends ConsumerStatefulWidget {
  final String? title;
  final bool autoFocus;
  final Duration debounceDuration;
  final SuggestionsController<ItemBaseModel>? suggestionsBoxController;
  final Function(String value)? onSubmited;
  final Function(String value)? onChanged;
  final Function(ItemBaseModel value)? onItem;
  const SuggestionSearchBar({
    this.title,
    this.autoFocus = false,
    this.debounceDuration = const Duration(milliseconds: 250),
    this.suggestionsBoxController,
    this.onSubmited,
    this.onChanged,
    this.onItem,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SearchBarState();
}

class _SearchBarState extends ConsumerState<SuggestionSearchBar> {
  final _ownedSuggestions = SuggestionsController<ItemBaseModel>();
  SuggestionsController<ItemBaseModel> get suggestionsBoxController =>
      widget.suggestionsBoxController ?? _ownedSuggestions;
  final TextEditingController textEditingController = TextEditingController();
  late final Key _id = widget.key ?? UniqueKey();
  late String _draft;
  String? _waitingForCommit;
  Completer<List<ItemBaseModel>?>? _pending;

  bool get _composing => !textEditingController.value.composing.isCollapsed;

  void _cancelPending() {
    _pending?.complete(null);
    _pending = null;
  }

  void _edit() {
    final next = textEditingController.text;
    if (_draft != next) {
      final wasEmpty = _draft.isEmpty;
      _draft = next;
      _waitingForCommit = null;
      _cancelPending();
      final box = suggestionsBoxController;
      box.error = null;
      if (box.suggestions != null) box.suggestions = null;
      if (wasEmpty != next.isEmpty) setState(() {});
    }
    // Some IMEs commit without changing the text. TypeAhead only observes
    // text changes, so resume the one query that was deferred during input.
    if (!_composing && _waitingForCommit == next) {
      _waitingForCommit = null;
      suggestionsBoxController.refresh();
    }
  }

  Future<List<ItemBaseModel>?> _suggest(String pattern) async {
    if (!mounted || pattern != _draft || pattern.trim().isEmpty) return null;
    if (_composing) {
      _waitingForCommit = pattern;
      return null;
    }
    final cancel = _pending = Completer<List<ItemBaseModel>?>();
    try {
      return await Future.any([ref.read(librarySearchProvider(_id).notifier).fetchSuggestions(pattern), cancel.future]);
    } finally {
      if (identical(cancel, _pending)) _pending = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _draft = ref.read(librarySearchProvider(_id)).filters.searchQuery;
    textEditingController.text = _draft;
    textEditingController.addListener(_edit);
  }

  @override
  void dispose() {
    _cancelPending();
    textEditingController.dispose();
    _ownedSuggestions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final classic = ref.watch(classicInterfaceProvider);
    final cinematic = ref.watch(adaptiveCinematicInterfaceProvider);
    final useScreenWidth = !classic && MediaQuery.sizeOf(context).width < 600;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final provider = librarySearchProvider(_id);
    void resetSession() {
      _cancelPending();
      _waitingForCommit = null;
      suggestionsBoxController.close();
      textEditingController.clear();
    }

    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) => resetSession());
    ref.listen(serverUrlProvider, (_, _) => resetSession());
    ref.listen(provider.select((value) => value.filters.searchQuery), (previous, next) {
      if (_draft != next) textEditingController.text = next;
    });
    return Container(
      decoration: cinematic
          ? JmsCinematicStyle.surface(context,radius:26)
          : BoxDecoration(color:colors.surfaceContainerLow),
      child: TypeAheadField<ItemBaseModel>(
        debounceDuration: widget.debounceDuration,
        constrainWidth: !useScreenWidth,
        offset: useScreenWidth ? const Offset(12, 6) : null,
        controller: textEditingController,
        hideOnEmpty: _draft.isEmpty,
        retainOnLoading: false,
        errorBuilder: (context, _) => TextButton.icon(
          onPressed: suggestionsBoxController.refresh,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(context.localized.jmsSearchError),
        ),
        emptyBuilder: (context) => Padding(
          padding: const EdgeInsets.all(8.0),
          child: Text("${context.localized.noSuggestionsFound}...", style: Theme.of(context).textTheme.titleMedium),
        ),
        suggestionsController: suggestionsBoxController,
        decorationBuilder: (context, child) => classic
            ? DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  borderRadius: JmsTheme.smallShape.borderRadius,
                ),
                child: child,
              )
            : Material(
                color: colors.surfaceContainerHigh,
                elevation: 4,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
        builder: (context, controller, focusNode) => OutlinedTextField(
          focusNode: focusNode,
          style: cinematic ? theme.textTheme.titleMedium?.copyWith(fontSize: 18) : null,
          autoFocus: widget.autoFocus,
          controller: controller,
          textInputAction: TextInputAction.search,
          onSubmitted: (value) {
            _cancelPending();
            suggestionsBoxController.close();
            widget.onSubmited?.call(value.trim());
          },
          onChanged: widget.onChanged,
          searchQuery: (query) async {
            if (!mounted || query.trim().isEmpty || _composing) return [];
            try {
              final items = await ref.read(librarySearchProvider(_id).notifier).fetchSuggestions(query, limit: 5);
              return items.map((e) => e.name).toList();
            } catch (_) {
              return [];
            }
          },
          placeHolder: widget.title ?? "${context.localized.search}...",
          decoration: InputDecoration(
            hintText: widget.title ?? "${context.localized.search}...",
            prefixIcon: const Icon(IconsaxPlusLinear.search_normal),
            contentPadding: cinematic ? const EdgeInsets.symmetric(vertical: 14) : const EdgeInsets.only(top: 13),
            filled: cinematic ? false : null,
            suffixIcon: controller.text.isNotEmpty
                ? IconButton(
                    tooltip: context.localized.clear,
                    onPressed: () {
                      controller.clear();
                      suggestionsBoxController.close();
                      widget.onChanged?.call('');
                      widget.onSubmited?.call('');
                    },
                    icon: const Icon(Icons.clear),
                  )
                : null,
            border: InputBorder.none,
          ),
        ),
        loadingBuilder: (context) => const SizedBox(
          height: 50,
          child: Center(child: CircularProgressIndicator(strokeCap: StrokeCap.round)),
        ),
        onSelected: (suggestion) {
          if (widget.onItem != null) {
            widget.onItem!(suggestion);
          } else {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => suggestion.detailScreenWidget));
          }
        },
        itemBuilder: (context, suggestion) {
          if (!classic) {
            final image = suggestion.images?.primary;
            final year = suggestion.overview.yearAired;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: 40,
                      height: 54,
                      child: image == null
                          ? ColoredBox(
                              color: colors.surfaceContainerHighest,
                              child: Icon(suggestion.type.icon, color: colors.onSurfaceVariant),
                            )
                          : JmsImage(image: image, fit: BoxFit.cover),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          suggestion.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [suggestion.type.label(context.localized), if (year != null) year].join('  ·  '),
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            title: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50, maxHeight: 65),
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
                    Card(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                      child: AspectRatio(
                        aspectRatio: 0.8,
                        child: JmsImage(image: suggestion.images?.primary, fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Flexible(child: Text(suggestion.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                          if (suggestion.overview.yearAired != null)
                            Flexible(
                              child: Opacity(
                                opacity: 0.45,
                                child: Text(suggestion.overview.yearAired?.toString() ?? ""),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
        suggestionsCallback: _suggest,
      ),
    );
  }
}
