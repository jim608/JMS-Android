import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/models/syncing/download_stream.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/jelly_id.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/jms_test_profile_policy.dart';

part 'background_download_provider.g.dart';

final itemDownloadGroup = "ITEM_DOWNLOAD_GROUP";

@Riverpod(keepAlive: true)
class BackgroundDownloader extends _$BackgroundDownloader {
  late StreamSubscription<TaskUpdate> updateListener;

  @override
  FileDownloader build() {
    ref.onDispose(
      () => updateListener.cancel(),
    );

    final maxDownloads = ref.read(
        clientSettingsProvider.select((value) => value.maxConcurrentDownloads));
    final downloader = FileDownloader()
      ..configure(
        globalConfig: globalConfig(maxDownloads),
        androidConfig: (Config.runInForeground, Config.always),
      )
      ..trackTasks();
    updateListener = downloader.updates.listen(updateTask);
    return downloader;
  }

  String get _ownerPrefix {
    final account = ref.read(userProvider);
    final owner = jsonEncode([account?.id, buildServerUrl(ref)]);
    return 'jms.1.${sha256.convert(utf8.encode(owner))}.';
  }

  String newTaskMetadata() => '$_ownerPrefix$jellyId';

  bool _owns(DownloadTask task) {
    final account = ref.read(userProvider);
    final base = buildServerUrl(ref);
    if (account == null || base.isEmpty) return false;
    if (task.metaData.startsWith('jms.1.')) return task.metaData.startsWith(_ownerPrefix);
    // Older releases stored only an attempt ID. Client version can change across an upgrade.
    final token = account.credentials.token;
    final prefix = base.endsWith('/') ? base : '$base/';
    return token.isNotEmpty &&
        task.url.startsWith(prefix) &&
        task.headers['authorization']?.startsWith('MediaBrowser Token="$token",') == true;
  }

  /// Null permits a new download. A live task at another destination or account owns this native ID.
  Future<bool?> existingDownload(String id, String directory) async {
    bool matches(DownloadTask task) =>
        task.baseDirectory == BaseDirectory.root && task.directory == directory && _owns(task);
    bool? fromStream(DownloadStream stream) =>
        stream.hasDownload && stream.task != null ? matches(stream.task!) : null;
    final cached = ref.read(downloadTasksProvider(id));
    if (cached.id == id) return fromStream(cached);
    final native = await state.taskForId(id);
    final record = native is DownloadTask && matches(native) ? await state.database.recordForId(id) : null;
    // A live callback may arrive while reading the native queue or its persisted status.
    final latest = ref.read(downloadTasksProvider(id));
    if (latest.id == id) return fromStream(latest);
    if (native == null) return null;
    if (native is! DownloadTask || !matches(native)) return false;
    final saved = record?.task.metaData == native.metaData ? record : null;
    if (saved?.status.isFinalState == true) return null;
    updateTask(TaskStatusUpdate(native, saved?.status ?? TaskStatus.enqueued));
    if (saved != null && saved.progress > 0) updateTask(TaskProgressUpdate(native, saved.progress));
    return true;
  }

  Future<bool> enqueueDownload(DownloadTask task) async {
    ref.read(activeDownloadTasksProvider.notifier).update((tasks) => [
          ...tasks.where((other) => other.taskId != task.taskId),
          task,
        ]);
    ref.read(downloadTasksProvider(task.taskId).notifier).state =
        DownloadStream(
            id: task.taskId, task: task, status: TaskStatus.enqueued);
    var accepted = false;
    try {
      accepted = await state.enqueue(task);
      return accepted;
    } finally {
      if (!accepted) updateTask(TaskStatusUpdate(task, TaskStatus.failed));
    }
  }

  void updateTask(TaskUpdate update) {
    final details =
        ref.read(downloadTasksProvider(update.task.taskId).notifier);
    final current = details.state;
    if (current.id == update.task.taskId && current.status.isFinalState) return;
    final tracked = current.task;
    // An item can be enqueued again before its old native callbacks arrive.
    if (tracked != null && tracked.metaData != update.task.metaData) return;
    if (tracked == null) {
      final task = update.task;
      if (task is! DownloadTask || !_owns(task)) return;
      if (update case TaskProgressUpdate(:final progress) when progress < 0 || progress >= 1) return;
      details.state = DownloadStream(id: task.taskId, task: task, status: TaskStatus.running);
      if (update is! TaskStatusUpdate || update.status.isNotFinalState) {
        ref.read(activeDownloadTasksProvider.notifier).update((tasks) => [
              ...tasks.where((other) => other.taskId != task.taskId),
              task,
            ]);
      }
    }
    switch (update) {
      case TaskStatusUpdate():
        final status = update.status;
        details.state =
            status == TaskStatus.complete || status == TaskStatus.canceled
                ? DownloadStream.empty(id: update.task.taskId)
                : details.state.copyWith(status: status);
        final task = update.task;
        if (status == TaskStatus.complete && task is DownloadTask && task.metaData.endsWith('.smart') && _owns(task)) {
          unawaited(ref.read(syncProvider.notifier).smartDownloadCompleted(task));
        }
        if (status.isFinalState) {
          ref.read(activeDownloadTasksProvider.notifier).update((state) => state
              .where((element) => element.taskId != update.task.taskId)
              .toList());
        }
      case TaskProgressUpdate():
        final progress = update.progress;
        details.update(
          (state) => state.copyWith(
            progress: progress > 0 && progress < 1 ? progress : null,
            downloadSpeed: update.networkSpeedAsString,
          ),
        );
    }
  }

  void setMaxConcurrent(int value) {
    state.configure(
      globalConfig: globalConfig(value),
      androidConfig: (Config.runInForeground, Config.always),
    );
  }

  void updateTranslations(BuildContext context) async {
    if (kIsWeb || JmsTestProfilePolicy.enabled) return;
    state.configureNotification(
      running: TaskNotification(
          context.localized.notificationDownloadingDownloading,
          '{filename}\n{networkSpeed}'),
      complete: TaskNotification(
          context.localized.notificationDownloadingFinished, '{filename}'),
      paused: TaskNotification(
          context.localized.notificationDownloadingPaused, '{filename}'),
      error: TaskNotification(
          context.localized.notificationDownloadingError, '{filename}'),
      progressBar: true,
    );
  }

  (String, dynamic) globalConfig(int value) => value == 0
      ? (
          Config.holdingQueue,
          (
            null,
            null,
            null,
          )
        )
      : (
          Config.holdingQueue,
          (
            //maxConcurrent
            value,
            //maxConcurrentByHost
            value,
            //maxConcurrentByGroup
            value,
          ),
        );
}
