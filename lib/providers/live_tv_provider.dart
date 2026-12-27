import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/items/channel_program.dart';
import 'package:jms/models/live_tv_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/request_limiter.dart';

part 'live_tv_provider.g.dart';

typedef _Schedule = Map<String, List<ChannelProgram>>;

/// Missing keys are retryable failures. An empty list is a successful response
/// for a station with no listings during this window.
Future<_Schedule> _schedule(
  Ref ref,
  List<String> ids,
  DateTime start,
  DateTime end,
  RequestLimiter limit,
  bool Function() current,
) async {
  if (ids.isEmpty || !current()) return {};
  try {
    final response = await limit.run(() async {
      if (!current()) return null;
      return ref
          .read(jellyApiProvider)
          .liveTvChannelPrograms(channelIds: ids, minEndDate: start.toUtc(), maxStartDate: end.toUtc());
    });
    if (!current() || response == null) return {};
    final items = response.body?.items;
    if (response.isSuccessful && items != null) {
      final result = {for (final id in ids) id: <ChannelProgram>[]};
      var ambiguous = false;
      for (final item in items) {
        final unlinked = (item.channelId ?? item.parentId ?? '').isEmpty;
        if (unlinked && ids.length > 1) {
          ambiguous = true;
          break;
        }
        final entry = ChannelProgram.fromBaseDto(item, ref, channelId: unlinked ? ids.single : null);
        result[entry.channelId]?.add(entry);
      }
      if (!ambiguous) return result;
    } else if (response.statusCode != 400 && response.statusCode != 414) {
      return {};
    }
    // Only older servers that reject the multi-ID filter or omit association
    // data need one request per station. Never multiply outages or auth errors.
    if (ids.length == 1) return {};
    final parts = await Future.wait(ids.map((id) => _schedule(ref, [id], start, end, limit, current)));
    return {for (final part in parts) ...part};
  } catch (_) {
    return {};
  }
}

/// Home and native players need a short preview without starting the full guide.
Future<List<ChannelModel>> channelPreviews(Ref ref, List<ChannelModel> channels, bool Function() current) async {
  if (channels.isEmpty) return [];
  final ids = channels.map((c) => c.id).where((id) => id.isNotEmpty).toSet().toList();
  final from = channels.map((c) => c.startDate).reduce((a, b) => a.isBefore(b) ? a : b);
  final to = channels.map((c) => c.endDate).reduce((a, b) => a.isAfter(b) ? a : b).add(const Duration(hours: 2));
  final programs = await _schedule(ref, ids, from, to, RequestLimiter(4), current);
  if (!current()) return [];
  return [for (final channel in channels) channel.copyChannelWith(programs: programs[channel.id])];
}

LiveTvModel _window(LiveTvStatus status, [List<ChannelModel> channels = const []]) {
  final now = DateTime.now();
  final start = now.subtract(
    Duration(
      minutes: now.minute % 15 + 15,
      seconds: now.second,
      milliseconds: now.millisecond,
      microseconds: now.microsecond,
    ),
  );
  return LiveTvModel(
    status: status,
    channels: channels,
    startDate: start,
    endDate: start.add(const Duration(hours: 16)),
  );
}

@Riverpod(keepAlive: true)
class LiveTv extends _$LiveTv {
  final _limit = RequestLimiter(4);
  final _pending = <String, Completer<List<ChannelProgram>>>{};
  final _queue = <String>[];
  Future<LiveTvModel>? _opening;
  int _generation = 0;

  @override
  LiveTvModel build() {
    final user = ref.watch(userProvider.select((user) => (user?.id, user?.credentials)));
    ref.watch(serverUrlProvider);
    ref.onDispose(() {
      _opening = null;
      _cancelRows();
    });
    if (user.$1 == null) return _window(LiveTvStatus.ready);
    final generation = _generation;
    scheduleMicrotask(() {
      if (_current(generation) && _opening == null) unawaited(fetchDashboard());
    });
    return _window(LiveTvStatus.loading);
  }

  bool _current(int generation) => generation == _generation && ref.mounted;

  void _cancelRows() {
    _generation++;
    _queue.clear();
    for (final waiter in _pending.values) {
      waiter.complete(const []);
    }
    _pending.clear();
  }

  Future<LiveTvModel> fetchDashboard() {
    if (_opening case final job?) return job;
    late final Future<LiveTvModel> job;
    job = _refresh(_generation).whenComplete(() {
      if (identical(job, _opening)) _opening = null;
    });
    return _opening = job;
  }

  Future<LiveTvModel> _refresh(int generation) async {
    try {
      if (state.channels.isEmpty && state.status != LiveTvStatus.loading) {
        state = state.copyWith(status: LiveTvStatus.loading);
      }
      final response = await ref.read(jellyApiProvider).liveTvChannelsGet();
      if (!_current(generation)) return _window(LiveTvStatus.ready);
      final items = response.body?.items;
      if (response.isSuccessful && items != null) {
        final seen = <String>{};
        final channels = [
          for (final item in items)
            if (item.id?.isNotEmpty == true && seen.add(item.id!)) ChannelModel.fromBaseDto(item, ref),
        ];
        _cancelRows();
        return state = _window(LiveTvStatus.ready, channels);
      }
    } catch (_) {
      // Preserve a usable existing schedule when a manual refresh fails.
    }
    if (!_current(generation)) return _window(LiveTvStatus.ready);
    return state = state.copyWith(status: LiveTvStatus.failed);
  }

  Future<List<ChannelProgram>> fetchPrograms(ChannelModel channel) async {
    if (state.channels.isEmpty && state.status == LiveTvStatus.loading) {
      final result = await fetchDashboard();
      if (!ref.mounted || result.channels.isEmpty) return const [];
    }
    final id = channel.id;
    if (id.isEmpty) return const [];
    if (state.loadedChannelIds.contains(id)) {
      return state.channels.where((c) => c.id == id).firstOrNull?.programs ?? const [];
    }
    final existing = _pending[id];
    if (existing != null) return existing.future;
    final waiter = _pending[id] = Completer<List<ChannelProgram>>();
    if (_queue.isEmpty) {
      final generation = _generation;
      scheduleMicrotask(() {
        if (!_current(generation)) return;
        final ids = _queue.toList();
        _queue.clear();
        state = state.copyWith(
          loadingChannelIds: {...state.loadingChannelIds, ...ids},
          failedChannelIds: {...state.failedChannelIds}..removeAll(ids),
        );
        for (final group in ids.slices(8)) {
          unawaited(_loadRows(generation, group));
        }
      });
    }
    _queue.add(id);
    return waiter.future;
  }

  Future<void> _loadRows(int generation, List<String> ids) async {
    final programs = await _schedule(ref, ids, state.startDate, state.endDate, _limit, () => _current(generation));
    if (!_current(generation)) return;
    for (final id in ids) {
      _pending.remove(id)!.complete(programs[id] ?? const []);
    }
    state = state.copyWith(
      channels: [
        for (final c in state.channels)
          if (programs.containsKey(c.id)) c.copyChannelWith(programs: programs[c.id]) else c,
      ],
      loadedChannelIds: {...state.loadedChannelIds, ...programs.keys},
      loadingChannelIds: {...state.loadingChannelIds}..removeAll(ids),
      failedChannelIds: {
        ...state.failedChannelIds,
        for (final id in ids)
          if (!programs.containsKey(id)) id,
      },
    );
  }

  Future<List<ChannelProgram>> fetchProgramsForChannel(ChannelModel channelModel) async {
    final owner = ref;
    final channels = await channelPreviews(owner, [channelModel], () => owner.mounted);
    return channels.firstOrNull?.programs ?? const [];
  }
}
