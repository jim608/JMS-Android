import 'package:jms/util/brand.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:jms/models/notification_model.dart';
import 'package:jms/util/jms_test_profile_policy.dart';
import 'package:jms/util/notification_helpers.dart';

class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static const String _channelId = 'fladder_updates';
  static const String _channelName = 'Update notifications';
  static const String _channelDesc = 'Notifications for newly added items';

  static final StreamController<String?> _selectNotificationController =
      StreamController<String?>.broadcast();
  static Stream<String?> get notificationTapStream =>
      _selectNotificationController.stream;

  @pragma('vm:entry-point')
  static void _backgroundNotificationHandler(NotificationResponse resp) {
    if (JmsTestProfilePolicy.enabled) return;
    _selectNotificationController.add(resp.payload);
  }

  static Future<void> init() async {
    if (kIsWeb || JmsTestProfilePolicy.enabled) return;

    const android = AndroidInitializationSettings('ic_notification');
    final darwin = const DarwinInitializationSettings();
    final linux = const LinuxInitializationSettings(
        defaultActionName: 'Open notification');
    final windows = const WindowsInitializationSettings(
      appName: Brand.name,
      appUserModelId: Brand.applicationId,
      guid: 'd49b0314-ee7a-4626-bf79-97cdb8a991bb',
    );

    await _plugin.initialize(
      settings: InitializationSettings(
        android: android,
        iOS: darwin,
        macOS: darwin,
        linux: linux,
        windows: windows,
      ),
      onDidReceiveNotificationResponse: (NotificationResponse resp) {
        _selectNotificationController.add(resp.payload);
      },
      onDidReceiveBackgroundNotificationResponse:
          _notificationBackgroundEntryPoint,
    );

    if (!kIsWeb && Platform.isAndroid) {
      final channel = const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDesc,
        importance: Importance.defaultImportance,
      );
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);
    }
  }

  static Future<String?> getInitialNotificationPayload() async {
    // Linux delivers notification actions only while the process is running.
    if (JmsTestProfilePolicy.enabled ||
        kIsWeb ||
        defaultTargetPlatform == TargetPlatform.linux) {
      return null;
    }
    final details = await _plugin.getNotificationAppLaunchDetails();
    return details?.notificationResponse?.payload;
  }

  static Future<bool> requestPermission() async {
    if (kIsWeb || JmsTestProfilePolicy.enabled) return false;

    if (Platform.isAndroid) {
      final status = await Permission.notification.status;
      if (status.isGranted) return true;
      final res = await Permission.notification.request();
      return res.isGranted;
    }

    if (Platform.isIOS || Platform.isMacOS) {
      final iosImpl = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      final result = await iosImpl?.requestPermissions(
          alert: true, badge: true, sound: true);
      return result ?? true;
    }

    if (Platform.isLinux || Platform.isWindows) {
      return true;
    }

    return false;
  }

  static Future<void> showNewItemsNotification(
      String title, String body) async {
    if (JmsTestProfilePolicy.enabled) return;
    final androidDetails = const AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    );
    const iosDetails = DarwinNotificationDetails();
    final linuxDetails =
        const LinuxNotificationDetails(defaultActionName: 'Open notification');
    final windowsDetails = const WindowsNotificationDetails();

    await _plugin.show(
      id: DateTime.now().millisecondsSinceEpoch.remainder(100000),
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
        linux: linuxDetails,
        windows: windowsDetails,
      ),
    );
  }

  static Future<void> showGroupedNotifications(
    String groupId,
    String groupTitle,
    List<NotificationModel> notifications,
    String? summaryText, {
    void Function(NotificationModel)? onShown,
  }) async {
    if (JmsTestProfilePolicy.enabled || notifications.isEmpty) return;

    // Stable, positive 31-bit IDs outside the range used by foreground alerts.
    int id(String? key) {
      final digest = NotificationHelpers.digest([groupId, key]);
      return 0x40000000 | (int.parse(digest.substring(0, 8), radix: 16) & 0x3fffffff);
    }
    final groupKey = 'fladder_group_$groupId';

    if (notifications.length == 1) {
      final single = notifications.first;

      final androidSummary = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        styleInformation: InboxStyleInformation(
          [single.subtitle ?? single.title],
          contentTitle: single.title,
          summaryText: summaryText ?? '${notifications.length} new item',
        ),
        subText: (summaryText?.isNotEmpty == true) ? summaryText : groupTitle,
        groupKey: groupKey,
        setAsGroupSummary: true,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        groupAlertBehavior: GroupAlertBehavior.summary,
      );

      final iosSummary = DarwinNotificationDetails(threadIdentifier: groupKey);
      final linuxSummary = const LinuxNotificationDetails(
          defaultActionName: 'Open notification');
      final windowsSummary = const WindowsNotificationDetails();

      await _plugin.show(
        id: id(single.key),
        title: single.title,
        body: (summaryText?.isNotEmpty == true)
            ? ((single.subtitle?.isNotEmpty == true)
                ? '${single.subtitle}'
                : summaryText!)
            : (single.subtitle ?? ''),
        payload: single.payLoad,
        notificationDetails: NotificationDetails(
          android: androidSummary,
          iOS: iosSummary,
          linux: linuxSummary,
          windows: windowsSummary,
        ),
      );

      onShown?.call(single);
      return;
    }

    final futures = <Future<void>>[];
    for (final notification in notifications) {
      final androidChild = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        groupKey: groupKey,
        groupAlertBehavior: GroupAlertBehavior.summary,
      );
      final iosChild = DarwinNotificationDetails(threadIdentifier: groupKey);
      final linuxChild = const LinuxNotificationDetails(
          defaultActionName: 'Open notification');
      final windowsChild = const WindowsNotificationDetails();
      futures.add(_plugin.show(
        id: id(notification.key),
        title: notification.title,
        body: notification.subtitle,
        payload: notification.payLoad,
        notificationDetails: NotificationDetails(
          android: androidChild,
          iOS: iosChild,
          linux: linuxChild,
          windows: windowsChild,
        ),
      ).then((_) => onShown?.call(notification)));
    }

    // Keep successful receipts even if another child or the summary fails.
    await Future.wait(futures);

    final androidSummary = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      styleInformation: InboxStyleInformation(
        notifications.map((n) => n.title).toList(),
        contentTitle: groupTitle,
        summaryText: summaryText ?? '${notifications.length} new items',
      ),
      groupKey: groupKey,
      setAsGroupSummary: true,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      groupAlertBehavior: GroupAlertBehavior.summary,
    );

    final iosSummary = DarwinNotificationDetails(threadIdentifier: groupKey);
    final linuxSummary =
        const LinuxNotificationDetails(defaultActionName: 'Open notification');
    final windowsSummary = const WindowsNotificationDetails();

    await _plugin.show(
      id: id(null),
      title: groupTitle,
      body: summaryText ?? '${notifications.length} new item(s)',
      notificationDetails: NotificationDetails(
        android: androidSummary,
        iOS: iosSummary,
        linux: linuxSummary,
        windows: windowsSummary,
      ),
    );
  }
}

@pragma('vm:entry-point')
void _notificationBackgroundEntryPoint(NotificationResponse response) {
  NotificationService._backgroundNotificationHandler(response);
}
