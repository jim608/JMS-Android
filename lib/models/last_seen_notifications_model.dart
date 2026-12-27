import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:jms/models/notification_model.dart';

part 'last_seen_notifications_model.freezed.dart';
part 'last_seen_notifications_model.g.dart';

@Freezed(copyWith: true)
abstract class LastSeenNotificationsModel with _$LastSeenNotificationsModel {
  const LastSeenNotificationsModel._();

  const factory LastSeenNotificationsModel({
    @Default([]) List<LastSeenModel> lastSeen,
    DateTime? updatedAt,
  }) = _LastSeenNotificationsModel;

  factory LastSeenNotificationsModel.fromJson(Map<String, dynamic> json) => _$LastSeenNotificationsModelFromJson(json);
}

@Freezed(copyWith: true)
abstract class LastSeenModel with _$LastSeenModel {
  const LastSeenModel._();

  const factory LastSeenModel({
    required String userId,
    @Default(<NotificationModel>[]) List<NotificationModel> lastNotifications,
  }) = _LastSeenModel;

  // Old rows did not have a server field. Only attribute a row when
  // every notification explicitly names the same owner and server.
  String? get serverId {
    String? server;
    try {
      for (final notification in lastNotifications) {
        final uri = Uri.tryParse(notification.payLoad);
        if (uri == null || uri.scheme != 'jms') return null;
        final query = uri.queryParametersAll;
        final owners = query['userId'];
        final sources = query['serverId'];
        if (owners == null ||
            owners.length != 1 ||
            owners.single != userId ||
            sources == null ||
            sources.length != 1 ||
            sources.single.isEmpty) {
          return null;
        }
        if (server != null && server != sources.single) return null;
        server = sources.single;
      }
    } on FormatException {
      return null;
    }
    return server;
  }

  factory LastSeenModel.fromJson(Map<String, dynamic> json) => _$LastSeenModelFromJson(json);
}
