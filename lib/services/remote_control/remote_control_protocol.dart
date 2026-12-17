import 'dart:convert';

import 'package:jms/util/bitrate_helper.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as jellyfin;
import 'package:jms/services/remote_control/remote_control_models.dart';

abstract interface class RemoteSequencedCommand {
  String get controllerId;
  String get requestId;
  int get sequence;
}

class RemoteSettingsRequest implements RemoteSequencedCommand {
  const RemoteSettingsRequest(
    this.controllerId,
    this.requestId,
    this.sequence,
    this.expiresAt,
  );
  @override
  final String controllerId; // Jellyfin session for the authenticated reply.
  @override
  final String requestId;
  @override
  final int sequence;
  final DateTime expiresAt;
}

class RemoteOpenCommand implements RemoteSequencedCommand {
  const RemoteOpenCommand(
    this.itemId,
    this.position,
    this.controllerId,
    this.requestId,
    this.sequence,
    this.expiresAt,
  );
  final String itemId;
  final Duration position;
  @override
  final String controllerId;
  @override
  final String requestId;
  @override
  final int sequence;
  final DateTime expiresAt;
}

class RemoteControlCommand implements RemoteSequencedCommand {
  const RemoteControlCommand({
    required this.action,
    required this.binding,
    required this.sessionId,
    required this.controllerId,
    required this.requestId,
    required this.sequence,
    required this.issuedAt,
    required this.expiresAt,
    required this.controllingUserId,
  });

  final RemoteAction action;
  final RemotePlaybackBinding binding;
  final String sessionId;
  @override
  final String controllerId;
  @override
  final String requestId;
  @override
  final int sequence;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final String controllingUserId;
}

/// The bounded JMS command subset carried by Jellyfin GeneralCommand.
class RemoteControlProtocol {
  static const _maximumTtl = Duration(seconds: 15);
  static const _clockSkew = Duration(seconds: 5);
  static const _maximumInteger = 9007199254740991;
  static const _metadataKeys = {
    'JmsRemoteVersion',
    'JmsTargetSessionId',
    'JmsItemId',
    'JmsMediaSourceId',
    'JmsPlaybackId',
    'JmsControllerId',
    'JmsRequestId',
    'JmsSequence',
    'JmsIssuedAt',
    'JmsExpiresAt',
  };
  static final _unsignedInteger = RegExp(r'^(0|[1-9][0-9]*)$');
  static final _utcTimestamp = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?Z$',
  );

  // Both command types share the account, expiry and replay window. An
  // idle receiver accepts only an explicitly idle binding, never a wildcard.
  static ({
    String name,
    Map<String, String> args,
    String controllerId,
    String requestId,
    int sequence,
    DateTime issuedAt,
    DateTime expiresAt,
  })?
  _parseEnvelope(
    Object? message, {
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding? binding,
    required DateTime now,
  }) {
    if (message is! Map ||
        !_validId(userId) ||
        !_validId(sessionId) ||
        (binding != null && !_validBinding(binding))) {
      return null;
    }
    Map command = message;
    if (message.containsKey('MessageType')) {
      if (message['MessageType'] != 'GeneralCommand' ||
          message['Data'] is! Map) {
        return null;
      }
      command = message['Data'] as Map;
    }
    if (command['Name'] is! String ||
        command['ControllingUserId'] != userId ||
        command['Arguments'] is! Map) {
      return null;
    }
    final rawArguments = command['Arguments'] as Map;
    if (rawArguments.length > 12 ||
        rawArguments.entries.any(
          (entry) =>
              entry.key is! String ||
              entry.value is! String ||
              (entry.value as String).length > 4096,
        )) {
      return null;
    }
    final arguments = Map<String, String>.from(rawArguments);
    final controllerId = arguments['JmsControllerId'];
    final requestId = arguments['JmsRequestId'];
    if (arguments['JmsRemoteVersion'] != '1' ||
        arguments['JmsTargetSessionId'] != sessionId ||
        arguments['JmsItemId'] != (binding?.itemId ?? '') ||
        arguments['JmsMediaSourceId'] != (binding?.mediaSourceId ?? '') ||
        arguments['JmsPlaybackId'] != (binding?.playbackId ?? '') ||
        !_validId(controllerId, maxLength: 128) ||
        !_validId(requestId, maxLength: 128)) {
      return null;
    }
    final sequence = _nonnegativeInteger(arguments['JmsSequence']);
    final issuedAt = _parseUtc(arguments['JmsIssuedAt']);
    final expiresAt = _parseUtc(arguments['JmsExpiresAt']);
    if (sequence == null ||
        sequence == 0 ||
        issuedAt == null ||
        expiresAt == null) {
      return null;
    }
    final ttl = expiresAt.difference(issuedAt);
    if (ttl <= Duration.zero ||
        ttl > _maximumTtl ||
        issuedAt.isAfter(now.add(_clockSkew)) ||
        !expiresAt.isAfter(now)) {
      return null;
    }

    return (
      name: command['Name'] as String,
      args: arguments,
      controllerId: controllerId!,
      requestId: requestId!,
      sequence: sequence,
      issuedAt: issuedAt,
      expiresAt: expiresAt,
    );
  }

  static final _itemId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  static RemoteOpenCommand? parseOpen(
    Object? message, {
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding? binding,
    required DateTime now,
  }) {
    final data = _parseEnvelope(
      message,
      userId: userId,
      sessionId: sessionId,
      binding: binding,
      now: now,
    );
    if (data == null ||
        data.name != 'Play' ||
        !_hasOnlyArguments(data.args, const {
          'JmsOpenItemId',
          'StartPositionTicks',
        })) {
      return null;
    }
    final itemId = data.args['JmsOpenItemId'];
    final ticks = _nonnegativeInteger(data.args['StartPositionTicks']);
    if (itemId == null || !_itemId.hasMatch(itemId) || ticks == null) {
      return null;
    }
    return RemoteOpenCommand(
      itemId,
      Duration(microseconds: ticks ~/ 10),
      data.controllerId,
      data.requestId,
      data.sequence,
      data.expiresAt,
    );
  }

  static RemoteControlCommand? parse(
    Object? message, {
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding binding,
    required DateTime now,
  }) {
    final data = _parseEnvelope(
      message,
      userId: userId,
      sessionId: sessionId,
      binding: binding,
      now: now,
    );
    if (data == null) return null;
    final arguments = data.args;
    final RemoteAction action;
    switch (data.name) {
      case 'PlayState':
        switch (arguments['Command']) {
          case 'Unpause':
            if (!_hasOnlyArguments(arguments, const {'Command'})) return null;
            action = const RemoteAction.play();
          case 'Pause':
            if (!_hasOnlyArguments(arguments, const {'Command'})) return null;
            action = const RemoteAction.pause();
          case 'Seek':
            if (!_hasOnlyArguments(arguments, const {
              'Command',
              'SeekPositionTicks',
            })) {
              return null;
            }
            final ticks = _nonnegativeInteger(arguments['SeekPositionTicks']);
            if (ticks == null) return null;
            action = RemoteAction.seek(Duration(microseconds: ticks ~/ 10));
          default:
            return null;
        }
      case 'SetAudioStreamIndex':
        if (!_hasOnlyArguments(arguments, const {'Index'})) return null;
        final index = _nonnegativeInteger(arguments['Index']);
        if (index == null || index > 0x7fffffff) return null;
        action = RemoteAction.audio(index);
      case 'SetMaxStreamingBitrate':
        if (!_hasOnlyArguments(arguments, const {'Bitrate'})) return null;
        final bitrate = _bitrate(arguments['Bitrate']);
        if (bitrate == null) return null;
        action = RemoteAction.quality(bitrate);
      case 'SetSubtitleStreamIndex':
        if (_hasOnlyArguments(arguments, const {'Index', 'JmsOffsetMs'})) {
          final index = _nonnegativeInteger(arguments['Index']);
          final ms = arguments['JmsOffsetMs'];
          final offset = int.tryParse(ms ?? '');
          if (index == null ||
              index > 0x7fffffff ||
              offset == null ||
              offset.toString() != ms ||
              offset < -60000 ||
              offset > 60000) {
            return null;
          }
          action = RemoteAction.subtitleOffset(
            Duration(milliseconds: offset),
            subtitleIndex: index,
          );
          break;
        }
        if (!_hasOnlyArguments(arguments, const {'Index'})) return null;
        final rawIndex = arguments['Index'];
        final index = rawIndex == '-1' ? -1 : _nonnegativeInteger(rawIndex);
        if (index == null) return null;
        action = RemoteAction.subtitle(index);
      default:
        return null;
    }

    return RemoteControlCommand(
      action: action,
      binding: binding,
      sessionId: sessionId,
      controllerId: data.controllerId,
      requestId: data.requestId,
      sequence: data.sequence,
      issuedAt: data.issuedAt,
      expiresAt: data.expiresAt,
      controllingUserId: userId,
    );
  }

  static Map<String, String> _metadata({
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding? binding,
    required String controllerId,
    required String requestId,
    required int sequence,
    required DateTime now,
    required Duration ttl,
  }) {
    if (!_validId(userId) ||
        !_validId(sessionId) ||
        (binding != null && !_validBinding(binding)) ||
        !_validId(controllerId, maxLength: 128) ||
        !_validId(requestId, maxLength: 128) ||
        sequence < 1 ||
        sequence > _maximumInteger ||
        ttl <= Duration.zero ||
        ttl > _maximumTtl) {
      throw ArgumentError('Invalid remote control command metadata.');
    }
    final issuedAt = now.toUtc();
    return <String, String>{
      'JmsRemoteVersion': '1',
      'JmsTargetSessionId': sessionId,
      'JmsItemId': binding?.itemId ?? '',
      'JmsMediaSourceId': binding?.mediaSourceId ?? '',
      'JmsPlaybackId': binding?.playbackId ?? '',
      'JmsControllerId': controllerId,
      'JmsRequestId': requestId,
      'JmsSequence': sequence.toString(),
      'JmsIssuedAt': issuedAt.toIso8601String(),
      'JmsExpiresAt': issuedAt.add(ttl).toIso8601String(),
    };
  }

  static jellyfin.GeneralCommand encodeOpen({
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding? binding,
    required String itemId,
    required Duration position,
    required String controllerId,
    required String requestId,
    required int sequence,
    required DateTime now,
    Duration ttl = const Duration(seconds: 10),
  }) {
    if (!_itemId.hasMatch(itemId) ||
        position.isNegative ||
        position.inMicroseconds > _maximumInteger ~/ 10) {
      throw const RemoteControlFailure(RemoteFailureCode.invalidAction);
    }
    return jellyfin.GeneralCommand(
      name: jellyfin.GeneralCommandType.play,
      controllingUserId: userId,
      arguments: {
        ..._metadata(
          userId: userId,
          sessionId: sessionId,
          binding: binding,
          controllerId: controllerId,
          requestId: requestId,
          sequence: sequence,
          now: now,
          ttl: ttl,
        ),
        'JmsOpenItemId': itemId,
        'StartPositionTicks': (position.inMicroseconds * 10).toString(),
      },
    );
  }

  static jellyfin.GeneralCommand encode({
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding binding,
    required RemoteAction action,
    required String controllerId,
    required String requestId,
    required int sequence,
    required DateTime now,
    Duration ttl = const Duration(seconds: 10),
  }) {
    final arguments = _metadata(
      userId: userId,
      sessionId: sessionId,
      binding: binding,
      controllerId: controllerId,
      requestId: requestId,
      sequence: sequence,
      now: now,
      ttl: ttl,
    );
    final jellyfin.GeneralCommandType name;
    switch (action.type) {
      case RemoteActionType.play:
        name = jellyfin.GeneralCommandType.playstate;
        arguments['Command'] = 'Unpause';
      case RemoteActionType.pause:
        name = jellyfin.GeneralCommandType.playstate;
        arguments['Command'] = 'Pause';
      case RemoteActionType.seek:
        final position = action.position;
        if (position == null ||
            position.isNegative ||
            position.inMicroseconds > _maximumInteger ~/ 10) {
          throw ArgumentError('Invalid remote seek position.');
        }
        name = jellyfin.GeneralCommandType.playstate;
        arguments['Command'] = 'Seek';
        arguments['SeekPositionTicks'] = (position.inMicroseconds * 10)
            .toString();
      case RemoteActionType.audio:
        if (action.audioIndex! < 0 || action.audioIndex! > 0x7fffffff) {
          throw ArgumentError('Invalid remote audio index.');
        }
        name = jellyfin.GeneralCommandType.setaudiostreamindex;
        arguments['Index'] = action.audioIndex.toString();
      case RemoteActionType.quality:
        name = jellyfin.GeneralCommandType.setmaxstreamingbitrate;
        arguments['Bitrate'] = action.bitrate!.calculatedBitRate.toString();
      case RemoteActionType.subtitleOffset:
        final offset = action.offset!;
        final index = action.subtitleIndex;
        if (index == null ||
            index < 0 ||
            index > 0x7fffffff ||
            offset.inMicroseconds.remainder(1000) != 0 ||
            offset.inMilliseconds > 60000 ||
            offset.inMilliseconds < -60000) {
          throw ArgumentError('Invalid remote subtitle offset.');
        }
        name = jellyfin.GeneralCommandType.setsubtitlestreamindex;
        arguments['Index'] = index.toString();
        arguments['JmsOffsetMs'] = offset.inMilliseconds.toString();
      case RemoteActionType.subtitle:
        final index = action.subtitleIndex;
        if (index == null || index < -1 || index > _maximumInteger) {
          throw ArgumentError('Invalid remote subtitle index.');
        }
        name = jellyfin.GeneralCommandType.setsubtitlestreamindex;
        arguments['Index'] = index.toString();
    }
    return jellyfin.GeneralCommand(
      name: name,
      controllingUserId: userId,
      arguments: arguments,
    );
  }

  static Bitrate? _bitrate(String? value) => Bitrate.values
      .where((rate) => rate.calculatedBitRate.toString() == value)
      .firstOrNull;

  // Query and response messages are read-only. Keep their sequence window
  // independent from player mutations, so polling never drops a user action.
  static jellyfin.GeneralCommand settingsMessage({
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding binding,
    required String originSessionId,
    required String requestId,
    required int sequence,
    required DateTime now,
    RemoteSettings? response,
  }) => jellyfin.GeneralCommand(
    name: jellyfin.GeneralCommandType.playstate,
    controllingUserId: userId,
    arguments: {
      ..._metadata(
        userId: userId,
        sessionId: sessionId,
        binding: binding,
        controllerId: originSessionId,
        requestId: requestId,
        sequence: sequence,
        now: now,
        ttl: const Duration(seconds: 5),
      ),
      'Command': response == null ? 'JmsQuerySettings' : 'JmsSettings',
      if (response != null)
        'JmsValues': jsonEncode({
          'audio': response.audioIndex,
          'subtitle': response.subtitleIndex,
          'ms': response.offset?.inMilliseconds,
          'audioSupported': response.audioSupported,
          'quality': response.quality?.calculatedBitRate,
          'options': response.options
              .map((rate) => rate.calculatedBitRate)
              .toList(),
        }),
    },
  );

  static RemoteSettingsRequest? parseSettingsRequest(
    Object? message, {
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding binding,
    required DateTime now,
  }) {
    final data = _parseEnvelope(
      message,
      userId: userId,
      sessionId: sessionId,
      binding: binding,
      now: now,
    );
    if (data == null ||
        data.name != 'PlayState' ||
        data.args['Command'] != 'JmsQuerySettings' ||
        !_hasOnlyArguments(data.args, const {'Command'}) ||
        data.controllerId == sessionId) {
      return null;
    }
    return RemoteSettingsRequest(
      data.controllerId,
      data.requestId,
      data.sequence,
      data.expiresAt,
    );
  }

  static RemoteSettings? parseSettings(
    Object? message, {
    required String userId,
    required String sessionId,
    required RemotePlaybackBinding binding,
    required String originSessionId,
    required String requestId,
    required int sequence,
    required DateTime now,
  }) {
    try {
      if (message is String && message.length <= 32768) {
        message = jsonDecode(message);
      }
      final data = _parseEnvelope(
        message,
        userId: userId,
        sessionId: sessionId,
        binding: binding,
        now: now,
      );
      if (data == null ||
          data.name != 'PlayState' ||
          data.args['Command'] != 'JmsSettings' ||
          !_hasOnlyArguments(data.args, const {'Command', 'JmsValues'}) ||
          data.controllerId != originSessionId ||
          data.requestId != requestId ||
          data.sequence != sequence) {
        return null;
      }
      final map = jsonDecode(data.args['JmsValues']!);
      if (map is! Map ||
          map.length != 6 ||
          !map.keys.toSet().containsAll(const {
            'audio',
            'subtitle',
            'ms',
            'quality',
            'options',
            'audioSupported',
          })) {
        return null;
      }
      final audio = map['audio'];
      final subtitle = map['subtitle'];
      final ms = map['ms'];
      final values = map['options'];
      final quality = map['quality'];
      bool validIndex(Object? value) =>
          value == null || (value is int && value >= -1 && value <= 0x7fffffff);
      if (!validIndex(audio) ||
          !validIndex(subtitle) ||
          map['audioSupported'] is! bool ||
          (ms != null &&
              (ms is! int ||
                  ms < -60000 ||
                  ms > 60000 ||
                  subtitle is! int ||
                  subtitle < 0)) ||
          values is! List ||
          values.length > Bitrate.values.length ||
          (quality != null && (quality is! int || !values.contains(quality)))) {
        return null;
      }
      final options = <Bitrate>[];
      for (final value in values) {
        final rate = value is int ? _bitrate(value.toString()) : null;
        if (rate == null || options.contains(rate)) return null;
        options.add(rate);
      }
      return RemoteSettings(
        audioIndex: audio,
        subtitleIndex: subtitle,
        offset: ms == null ? null : Duration(milliseconds: ms),
        audioSupported: map['audioSupported'],
        quality: _bitrate(quality?.toString()),
        options: List.unmodifiable(options),
      );
    } on FormatException {
      return null;
    }
  }

  static bool _validId(String? value, {int maxLength = 1024}) =>
      value != null &&
      value.isNotEmpty &&
      value.length <= maxLength &&
      value.trim() == value;

  static bool _validBinding(RemotePlaybackBinding binding) =>
      binding.isComplete &&
      _validId(binding.itemId) &&
      _validId(binding.mediaSourceId) &&
      _validId(binding.playbackId);

  static bool _hasOnlyArguments(
    Map<String, String> arguments,
    Set<String> actionKeys,
  ) =>
      arguments.length == _metadataKeys.length + actionKeys.length &&
      arguments.keys.every(
        (key) => _metadataKeys.contains(key) || actionKeys.contains(key),
      );

  static int? _nonnegativeInteger(String? value) {
    if (value == null || !_unsignedInteger.hasMatch(value)) return null;
    final parsed = int.tryParse(value);
    return parsed != null &&
            parsed >= 0 &&
            parsed <= _maximumInteger &&
            parsed.toString() == value
        ? parsed
        : null;
  }

  static DateTime? _parseUtc(String? value) {
    if (value == null) return null;
    final match = _utcTimestamp.firstMatch(value);
    if (match == null) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null || !parsed.isUtc) return null;
    // DateTime.parse normalizes out-of-range dates, which are invalid on the wire.
    final components = [
      parsed.year,
      parsed.month,
      parsed.day,
      parsed.hour,
      parsed.minute,
      parsed.second,
    ];
    for (var index = 0; index < components.length; index++) {
      if (components[index] != int.parse(match.group(index + 1)!)) return null;
    }
    return parsed;
  }
}

/// Keeps recent requests and controller sequence numbers within fixed bounds.
class RemoteCommandGuard {
  RemoteCommandGuard({int capacity = 64}) : _capacity = capacity {
    RangeError.checkValueInInterval(capacity, 1, 64, 'capacity');
  }

  final int _capacity;
  final _requests = <(String, String), bool>{};
  final _sequences = <String, int>{};

  bool accept(RemoteSequencedCommand command) {
    if (command.sequence < 1 ||
        command.sequence > RemoteControlProtocol._maximumInteger) {
      return false;
    }
    final requestKey = (command.controllerId, command.requestId);
    if (_requests.remove(requestKey) != null) {
      _requests[requestKey] = true;
      return false;
    }
    final previous = _sequences.remove(command.controllerId);
    if (previous != null) {
      _sequences[command.controllerId] = previous;
      if (command.sequence <= previous) return false;
    }
    _requests[requestKey] = true;
    _sequences[command.controllerId] = command.sequence;
    if (_requests.length > _capacity) _requests.remove(_requests.keys.first);
    if (_sequences.length > _capacity) _sequences.remove(_sequences.keys.first);
    return true;
  }

  void clear() {
    _requests.clear();
    _sequences.clear();
  }
}
