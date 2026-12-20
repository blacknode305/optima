import 'package:flutter/services.dart';

import 'model.dart';

class OptimaPlatform {
  const OptimaPlatform();

  static const channel = MethodChannel('com.blacknode.optima/device');

  Future<String?> read() => channel.invokeMethod<String>('readState');

  Future<void> save(String json) =>
      channel.invokeMethod<void>('writeState', json);

  Future<Uint8List?> photo() => channel.invokeMethod<Uint8List>('pickPhoto');
  Future<bool> openWhatsApp(Uri link) async =>
      await channel.invokeMethod<bool>('openWhatsApp', link.toString()) ??
      false;

  Future<String?> attachmentDirectory() =>
      channel.invokeMethod<String>('attachmentDirectory');
  Future<String?> backupDirectory() =>
      channel.invokeMethod<String>('backupDirectory');
  Future<String?> pickBackup() => channel.invokeMethod<String>('pickBackup');
  Future<bool> saveBackup(String path) async =>
      await channel.invokeMethod<bool>('saveBackup', path) ?? false;

  Future<ChatAttachment?> pickAttachment(AttachmentKind kind) async =>
      _readAttachment(
        await channel.invokeMapMethod<String, Object?>(
          'pickAttachment',
          kind.name,
        ),
      );

  Future<void> discardAttachment(ChatAttachment attachment) =>
      channel.invokeMethod<void>('discardAttachment', attachment.storageKey);

  Future<void> openAttachment(ChatAttachment attachment) =>
      channel.invokeMethod<void>('openAttachment', attachment.toJson());

  Future<void> playAttachment(ChatAttachment attachment) =>
      channel.invokeMethod<void>('playAttachment', attachment.storageKey);

  Future<void> stopAudio() => channel.invokeMethod<void>('stopAudio');

  Future<void> beginVoice() => channel.invokeMethod<void>('beginVoice');

  Future<ChatAttachment?> finishVoice({required bool keep}) async =>
      _readAttachment(
        await channel.invokeMapMethod<String, Object?>('finishVoice', keep),
      );

  ChatAttachment? _readAttachment(Map<String, Object?>? result) {
    if (result == null) return null;
    return ChatAttachment.parse(result) ??
        (throw PlatformException(code: 'attachmentUnavailable'));
  }

  Future<bool> notificationsEnabled() async =>
      await channel.invokeMethod<bool>('notificationsEnabled') ?? false;

  Future<bool> requestNotifications() async =>
      await channel.invokeMethod<bool>('requestNotifications') ?? false;

  Future<bool> locationEnabled(String role) async =>
      await channel.invokeMethod<bool>('locationEnabled', role) ?? false;

  Future<bool> requestLocation(String role) async =>
      await channel.invokeMethod<bool>('requestLocation', role) ?? false;

  Future<void> clearNotifications() =>
      channel.invokeMethod<void>('clearNotifications');

  Future<void> syncStockReminder({
    required String title,
    required String message,
  }) => channel.invokeMethod<void>('syncStockReminder', {
    'title': title,
    'message': message,
  });

  Future<bool> notify({
    required String profile,
    required String title,
    required String message,
    required int count,
  }) async =>
      await channel.invokeMethod<bool>('notifyMessages', {
        'profile': profile,
        'title': title,
        'message': message,
        'count': count,
      }) ??
      false;

  Future<String?> pendingProfile() =>
      channel.invokeMethod<String>('pendingProfile');

  void onEvents({
    void Function(String)? openChats,
    void Function(String)? audioFinished,
  }) {
    channel.setMethodCallHandler(
      openChats == null && audioFinished == null
          ? null
          : (call) async {
              final data = call.arguments;
              if (data is! String) return;
              if (call.method == 'openChats') openChats?.call(data);
              if (call.method == 'audioFinished') audioFinished?.call(data);
            },
    );
  }
}
