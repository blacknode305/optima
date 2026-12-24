import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart' show FilePicker;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_updates.dart';
import 'chat_task_widgets.dart';
import 'conference.dart';
import 'developer_ai_page.dart';
import 'model.dart';
import 'lobody_report.dart';
import 'platform.dart';
import 'role_directory_page.dart';
import 'strings.dart';
import 'supply_page.dart';
import 'voice_channel.dart';
import 'weekly_report.dart';

enum _ComposerAction {
  file(AttachmentKind.file, 'attachFile'),
  image(AttachmentKind.image, 'attachImage'),
  audio(AttachmentKind.audio, 'attachAudio'),
  voice(AttachmentKind.voice, 'recordVoice'),
  task(null, 'taskAttach');

  const _ComposerAction(this.kind, this.label);
  final AttachmentKind? kind;
  final String label;
}

class OptimaWorkspace extends StatefulWidget {
  const OptimaWorkspace({
    required this.role,
    required this.store,
    required this.device,
    required this.updateAppearance,
    required this.onSignOut,
    super.key,
  });

  final Role role;
  final OptimaStore store;
  final OptimaPlatform device;
  final VoidCallback updateAppearance;
  final Future<void> Function() onSignOut;

  @override
  State<OptimaWorkspace> createState() => _OptimaWorkspaceState();
}

class _OptimaWorkspaceState extends State<OptimaWorkspace>
    with WidgetsBindingObserver {
  final _thread = ScrollController();
  final _message = TextEditingController();
  final _draftAttachments = <ChatAttachment>[];
  late int _tab = _hasSupplyOrders ? 2 : 0;
  bool _aiOpened = false;
  int? _room;
  bool _permissions = false;
  bool _busy = false;
  int? _scalePreview;
  bool _notificationsAllowed = false;
  bool _locationAllowed = false;
  bool _notifying = false;
  bool _checkingTasks = false;
  late final Timer _taskTicker;
  final _taskClock = ValueNotifier<DateTime>(DateTime.now());
  DateTime? _lastTaskSweep;
  String? _attachmentDirectory;
  String? _playingAudio;
  final _discovery = ConferenceDiscovery();
  final _discoveredAddresses = <String, ConferenceAddress>{};
  final _nearbyConferences = <String, ActiveConference>{};
  ConferenceHost? _conferenceHost;
  ActiveConference? _activeConference;
  ActiveConference? _guestConference;
  ChatRoom? _hostingOnly;
  int _conferenceEpoch = 0;
  late final _updates = AppUpdates(_device);
  bool _updatesReady = false;
  Future<void> _checkUpdates() async {
    if (!Platform.isAndroid) return;
    try {
      await _updates.load();
      if (!mounted) return;
      setState(() => _updatesReady = true);
      await _updates.check(active: () => mounted && _foreground);
    } catch (_) {
      if (mounted) setState(() => _updatesReady = true);
    }
  }

  bool _foreground = true;
  bool _conferenceFailed = false;
  bool _browseFailed = false;

  Role get _role => widget.role;
  final _reportSession = ReportSession();
  OptimaStore get _store => widget.store;
  OptimaPlatform get _device => widget.device;
  ColorScheme get _colors => Theme.of(context).colorScheme;
  bool get _isDriver => _role.isDriver;
  bool get _hasSupplyOrders =>
      _role == Role.development || supplyRoles.contains(_role);
  bool get _inDetail =>
      _room != null ||
      _guestConference != null ||
      _hostingOnly != null ||
      _permissions;

  String _t(String key, [Map<String, Object> fields = const {}]) =>
      translate(_store.language, key, fields);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_checkUpdates());
    _taskTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_foreground || !mounted) return;
      final now = DateTime.now();
      if (_room != null) _taskClock.value = now;
      final last = _lastTaskSweep;
      if (last == null ||
          now.difference(last).abs() >= const Duration(seconds: 15)) {
        unawaited(_refreshTasks());
      }
    });
    _device.onEvents(
      openChats: _openFromNotification,
      audioFinished: _audioFinished,
    );
    _discovery.listen(
      found: (address) => unawaited(_conferenceFound(address)),
      lost: _conferenceLost,
      failed: _discoveryFailed,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumePendingNotification());
      unawaited(_refreshTasks(refreshNotifications: true));
      unawaited(_loadAttachmentDirectory());
      unawaited(_browseConferences());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _device.onEvents();
    _leaveConference();
    _discovery.detach();
    unawaited(_discovery.stopBrowsing().catchError((Object _) {}));
    _clearDraftAttachments();
    _stopAudio();
    _thread.dispose();
    _message.dispose();
    _taskTicker.cancel();
    _taskClock.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_foreground) {
        _foreground = true;
        unawaited(_browseConferences());
        if (_room case final int id) {
          unawaited(_openConference(_store.roomFor(_role, id)));
        } else if (_hostingOnly case final ChatRoom chat) {
          unawaited(_openConference(chat));
        }
      }
      if (_room != null) setState(() {});
      _taskClock.value = DateTime.now();
      unawaited(_refreshTasks(refreshNotifications: true));
      if (_permissions && _isDriver) unawaited(_refreshLocation());
    }
    if (state == AppLifecycleState.paused && _foreground) {
      unawaited(_discovery.stopBrowsing().catchError((Object _) {}));
      setState(() {
        _foreground = false;
        _leaveConference();
        _discoveredAddresses.clear();
        _nearbyConferences.clear();
        _stopAudio();
      });
    }
  }

  Future<void> _consumePendingNotification() async {
    try {
      final pending = await _device.pendingProfile();
      if (pending != null) _openFromNotification(pending);
    } on PlatformException {
      // Local chat remains available without system notifications.
    }
  }

  void _openFromNotification(String profile) {
    if (!mounted || _busy || profile != _role.name) return;
    _clearOpenChat();
    setState(() => _tab = 0);
  }

  Future<void> _refreshNotifications() async {
    if (!mounted || _notifying) return;
    _notifying = true;
    try {
      final allowed = await _device.notificationsEnabled();
      if (!mounted) return;
      if (_notificationsAllowed != allowed)
        setState(() => _notificationsAllowed = allowed);
      final incoming = _store.incoming(_role);
      final message = incoming.message;
      if (!allowed ||
          message == null ||
          incoming.last <= _store.notified(_role))
        return;
      final author = _store.profile(message.author).name;
      final preview = message.task != null || message.taskEvent != null
          ? chatTaskNoticeText(_store.language, message)
          : message.body.isNotEmpty
          ? message.body
          : message.attachments.isNotEmpty
          ? message.attachments.map(_attachmentName).join(', ')
          : _t('attachmentRemoved');
      final posted = await _device.notify(
        profile: _role.name,
        title: 'Optima · ${incoming.roomName}',
        message:
            '${author.isEmpty ? roleTitle(_store, message.author) : author}: $preview',
        count: incoming.count,
      );
      if (posted && mounted) await _store.markNotified(_role, incoming.last);
    } on PlatformException {
      // The unread badge still works.
    } finally {
      _notifying = false;
    }
  }

  Future<void> _refreshTasks({bool refreshNotifications = false}) async {
    if (!mounted || _checkingTasks) return;
    _checkingTasks = true;
    final now = DateTime.now();
    _lastTaskSweep = now;
    var changed = false;
    try {
      changed = await _store.announceChatTasks(_role, at: now);
    } on FileSystemException {
      // Keep the existing task state until storage is available.
    } on PlatformException {
      // A later sweep can retry the local write.
    } finally {
      _checkingTasks = false;
    }
    if (!mounted) return;
    if (changed) setState(() {});
    if (changed || refreshNotifications) await _refreshNotifications();
  }

  Future<void> _refreshLocation() async {
    if (!_isDriver) return;
    try {
      final allowed = await _device.locationEnabled(_role.name);
      if (mounted && _locationAllowed != allowed)
        setState(() => _locationAllowed = allowed);
    } on PlatformException {
      // The permission action can be retried from the screen.
    }
  }

  void _toast(String key) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(_t(key))));
  }

  Future<void> _loadAttachmentDirectory() async {
    if (!mounted) return;
    try {
      final directory = await _device.attachmentDirectory();
      if (mounted && directory != null)
        setState(() => _attachmentDirectory = directory);
    } on PlatformException {
      // System viewers can still open individual files.
    }
  }

  void _audioFinished(String key) {
    if (mounted && _playingAudio == key) setState(() => _playingAudio = null);
  }

  void _stopAudio() {
    if (_playingAudio == null) return;
    _playingAudio = null;
    unawaited(_device.stopAudio().catchError((Object _) {}));
  }

  void _discard(ChatAttachment attachment) {
    unawaited(_device.discardAttachment(attachment).catchError((Object _) {}));
  }

  void _clearDraftAttachments() {
    for (final attachment in _draftAttachments) {
      _discard(attachment);
    }
    _draftAttachments.clear();
  }

  Future<void> _attach(int roomId, AttachmentKind kind) => _change(() async {
    final attachment = kind == AttachmentKind.voice
        ? await _captureVoice()
        : await _device.pickAttachment(kind);
    if (attachment == null) return;
    if (!mounted || _room != roomId) {
      _discard(attachment);
      return;
    }
    setState(() => _draftAttachments.add(attachment));
  });

  Future<ChatAttachment?> _captureVoice() async {
    setState(_stopAudio);
    await _device.beginVoice();
    if (!mounted) {
      await _device.finishVoice(keep: false);
      return null;
    }
    final keep = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _VoiceCapture(language: _store.language),
    );
    return _device.finishVoice(keep: keep == true && mounted);
  }

  Future<void> _playAudio(ChatAttachment attachment) => _change(() async {
    final key = attachment.storageKey;
    if (_playingAudio == key) {
      setState(() => _playingAudio = null);
      await _device.stopAudio();
      return;
    }
    setState(() => _playingAudio = key);
    try {
      await _device.playAttachment(attachment);
    } on PlatformException {
      _audioFinished(key);
      rethrow;
    }
  });

  Future<void> _sendMessage(int roomId) => _change(() async {
    final attachments = List<ChatAttachment>.of(_draftAttachments);
    _draftAttachments.clear();
    try {
      await _store.send(_role, roomId, _message.text, attachments: attachments);
    } catch (_) {
      if (mounted && _room == roomId) {
        _draftAttachments.addAll(attachments);
      } else {
        for (final attachment in attachments) {
          _discard(attachment);
        }
      }
      rethrow;
    }
    if (mounted) {
      _message.clear();
      _scrollToLatest();
    }
  });

  Future<void> _change(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on OptimaError catch (error) {
      if (mounted) _toast(error.code);
    } on FileSystemException {
      if (mounted) _toast('backupIoFailed');
    } on PlatformException catch (error) {
      if (mounted) {
        _toast(
          const {
                'invalidPhoto',
                'deviceUnavailable',
                'attachmentUnavailable',
                'microphoneDenied',
                'recordingFailed',
                'backupIoFailed',
                'backupTooLarge',
              }.contains(error.code)
              ? error.code
              : 'saveFailed',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _closeDetail() {
    if (_busy) return;
    _clearOpenChat();
  }

  void _clearOpenChat() {
    setState(() {
      _leaveConference();
      _clearDraftAttachments();
      _stopAudio();
      _room = null;
      _guestConference = null;
      _hostingOnly = null;
      _permissions = false;
    });
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_thread.hasClients) _thread.jumpTo(_thread.position.maxScrollExtent);
    });
  }

  Future<void> _openRoom(int id) => _change(() => _enterRoom(id));

  Future<void> _enterRoom(int id) async {
    await _store.open(_role, id);
    if (!mounted) return;
    _clearDraftAttachments();
    _message.clear();
    setState(() => _room = id);
    unawaited(_openConference(_store.roomFor(_role, id)));
    _scrollToLatest();
    if (_store.incoming(_role).count == 0) {
      unawaited(_device.clearNotifications().catchError((Object _) {}));
    }
  }

  Future<void> _editSupplyBranch(SupplyBranch? branch) async {
    final draft = await showDialog<SupplyBranchDraft>(
      context: context,
      builder: (_) => SupplyBranchEditor(store: _store, branch: branch),
    );
    if (draft == null || !mounted) return;
    await _change(
      () => _store.saveSupplyBranch(
        _role,
        branchId: branch?.id,
        name: draft.name,
        address: draft.address,
        city: draft.city,
        contact: draft.contact,
        phone: draft.phone,
        supplier: draft.role,
        chatTitle: _t('branchChatTitle', {'name': draft.name}),
        existingChat: draft.chat,
      ),
    );
  }

  Future<void> _reorderSupplyBranches(List<int> branchIds) =>
      _change(() => _store.reorderSupplyBranches(_role, branchIds));

  Future<void> _openSupplyChat(SupplyBranch branch) => _change(() async {
    final id =
        branch.chatId ??
        await _store.ensureSupplyChat(
          _role,
          branch.id,
          _t('branchChatTitle', {'name': branch.name}),
        );
    if (mounted) await _enterRoom(id);
  });

  Future<void> _showRoomEditor([ChatRoom? room]) async {
    final draft = await showDialog<_ChatDraft>(
      context: context,
      builder: (_) => _ChatEditor(store: _store, room: room),
    );
    if (draft == null || !mounted) return;
    if (draft.delete && room != null) {
      await _confirmDeleteRoom(room);
      return;
    }
    await _change(() async {
      if (room == null) {
        await _store.createRoom(
          _role,
          draft.name,
          draft.participants,
          conference: draft.conference,
          categories: draft.categories,
        );
        return;
      }
      await _store.editRoom(
        _role,
        room.id,
        draft.name,
        draft.participants,
        conference: draft.conference,
        categories: draft.categories,
      );
      if (!mounted || _room != room.id) return;
      setState(() {
        _leaveConference();
        if (!draft.participants.contains(_role)) {
          _clearDraftAttachments();
          _stopAudio();
          _room = null;
        }
      });
      if (_room != null)
        unawaited(_openConference(_store.roomFor(_role, room.id)));
    });
  }

  Future<void> _confirmDeleteRoom(ChatRoom room) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        contentPadding: const EdgeInsets.all(16),
        title: Text(_t('deleteChat')),
        content: Text(_t('deleteChatConfirm', {'chat': room.name})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_t('cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _colors.error,
              foregroundColor: _colors.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_t('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _change(() async {
      final removed = await _store.deleteRoom(_role, room.id);
      if (mounted && _room == room.id) _clearOpenChat();
      for (final file in removed) {
        if (_playingAudio == file.storageKey) _stopAudio();
        _discard(file);
      }
    });
  }

  Future<void> _browseConferences() async {
    try {
      await _discovery.browse();
      if (mounted && _browseFailed) setState(() => _browseFailed = false);
    } on MissingPluginException {
      // Widget tests and non-mobile builds can still use local text chats.
    } on PlatformException {
      if (mounted) setState(() => _browseFailed = true);
    }
  }

  Future<void> _openConference(ChatRoom chat) async {
    if (chat.conferenceId == null || !_foreground) return;
    final epoch = ++_conferenceEpoch;
    ConferenceHost? host;
    try {
      host = await ConferenceHost.open(
        chat,
        _role,
        category: _chatCategoryLabels(chat),
      );
      if (!mounted || epoch != _conferenceEpoch) {
        await host.close();
        return;
      }
      _conferenceHost = host;
      await _discovery.advertise(host);
      if (mounted &&
          epoch == _conferenceEpoch &&
          identical(host, _conferenceHost)) {
        setState(() {
          _activeConference = chat.participants.contains(_role)
              ? host!.conference
              : null;
          _conferenceFailed = false;
        });
      }
    } on Exception {
      await host?.close();
      if (mounted && epoch == _conferenceEpoch) {
        setState(() {
          _conferenceHost = null;
          _conferenceFailed = true;
        });
      }
    }
  }

  void _leaveConference() {
    _conferenceEpoch++;
    _activeConference = null;
    _conferenceFailed = false;
    final host = _conferenceHost;
    _conferenceHost = null;
    if (host != null) {
      unawaited(_discovery.stopAdvertising().catchError((Object _) {}));
      unawaited(host.close());
    }
  }

  Future<void> _conferenceFound(ConferenceAddress address) async {
    if (!_foreground ||
        _discoveredAddresses[address.id]?.endpoint == address.endpoint)
      return;
    _discoveredAddresses[address.id] = address;
    final connection = address.connection(_role);
    try {
      final rooms = await VoiceServerClient(connection).list();
      final room = rooms.where((room) => room.id == address.id).firstOrNull;
      if (!mounted ||
          room == null ||
          !identical(_discoveredAddresses[address.id], address))
        return;
      final conference = ActiveConference(room, connection);
      setState(() {
        _nearbyConferences[address.id] = conference;
        if (_guestConference?.room.id == address.id) {
          _guestConference = conference;
          _activeConference = conference;
          _conferenceFailed = false;
        }
      });
    } on OptimaError {
      // Roles outside the conference are omitted by the host.
    }
  }

  void _conferenceLost(String id) {
    _discoveredAddresses.remove(id);
    if (!mounted) return;
    setState(() {
      _nearbyConferences.remove(id);
      if (_guestConference?.room.id == id) {
        _activeConference = null;
        _conferenceFailed = true;
      }
    });
  }

  void _discoveryFailed(bool advertising) {
    if (!mounted) return;
    setState(() {
      if (advertising && _conferenceHost != null) {
        _leaveConference();
        _conferenceFailed = true;
      } else if (!advertising) {
        _browseFailed = true;
      }
    });
  }

  void _openNearbyConference(ActiveConference conference) {
    setState(() {
      _stopAudio();
      _guestConference = conference;
      _activeConference = conference;
      _conferenceFailed = false;
    });
  }

  void _openHostingOnly(ChatRoom room) {
    setState(() => _hostingOnly = room);
    unawaited(_openConference(room));
  }

  Future<void> _showMessageEditor(int roomId, ChatMessage message) async {
    final edited = await showDialog<_MessageChanges>(
      context: context,
      builder: (_) => _MessageEditor(
        language: _store.language,
        message: message,
        choose: (kind) => kind == AttachmentKind.voice
            ? _captureVoice()
            : _device.pickAttachment(kind),
        discard: _discard,
      ),
    );
    if (edited == null) return;
    if (!mounted || _busy || _room != roomId) {
      edited.added.forEach(_discard);
      return;
    }
    await _change(() async {
      try {
        final removed = await _store.editMessage(
          _role,
          roomId,
          message.id,
          edited.body,
          attachments: edited.files,
        );
        for (final file in removed) {
          if (_playingAudio == file.storageKey) _stopAudio();
          _discard(file);
        }
      } catch (_) {
        edited.added.forEach(_discard);
        rethrow;
      }
    });
  }

  Widget _title(String text) => Text(
    text,
    style: Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontWeight: FontWeight.w800),
  );

  Widget _subtitle(String key) => Text(
    _t(key),
    style: Theme.of(context).textTheme.titleMedium
        ?.copyWith(fontWeight: FontWeight.w700),
  );

  Widget _muted(String text) =>
      Text(text, style: TextStyle(color: _colors.onSurfaceVariant));

  Widget _panel(List<Widget> children, {bool highlighted = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: highlighted ? _colors.primaryContainer : _colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: _colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );

  Widget _avatar(Role role, {double radius = 20}) => UserAvatar(
    title: roleTitle(_store, role),
    photo: _store.profile(role).photo,
    radius: radius,
  );

  Widget _chatList() {
    final rooms = _store.chatListFor(_role);
    final savedConferences = rooms.map((room) => room.conferenceId).toSet();
    final nearby = _nearbyConferences.values.where(
      (entry) => !savedConferences.contains(entry.room.id),
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 490),
        child: ListView(
          key: const Key('chat-list'),
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          children: [
            Row(
              children: [
                Expanded(child: _title(_t('chats'))),
                if (_role == Role.development)
                  FilledButton.icon(
                    onPressed: _busy ? null : _showRoomEditor,
                    icon: const Icon(Icons.add),
                    label: Text(_t('newChat')),
                  ),
              ],
            ),
            if (_role == Role.development)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  icon: const Icon(Icons.people_outline_rounded),
                  label: Text(_t('userDirectory')),
                  onPressed: _busy ? null : _showUserDirectory,
                ),
              ),
            const SizedBox(height: 14),
            if (_browseFailed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_t('conferenceDiscoveryFailed')),
                trailing: IconButton(
                  onPressed: _browseConferences,
                  icon: const Icon(Icons.refresh),
                  tooltip: _t('refresh'),
                ),
              ),
            if (rooms.isEmpty && nearby.isEmpty)
              _panel([_muted(_t('noChats'))]),
            for (final room in rooms) _chatTile(room),
            for (final entry in nearby)
              Card(
                margin: const EdgeInsets.only(bottom: 7),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.graphic_eq_rounded),
                  title: Text(entry.room.name),
                  subtitle: Text(
                    [
                      if (entry.room.category.isNotEmpty) entry.room.category,
                      _t('conferenceLabel'),
                    ].join('\n'),
                  ),
                  onTap: _busy ? null : () => _openNearbyConference(entry),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chatTile(ChatRoom room) {
    final joined = room.participants.contains(_role);
    final canEdit = OptimaStore.canEditRoom(_role, room);
    final unread = joined ? _store.unread(_role, room.id) : 0;
    final categories = _chatCategoryLabels(room);
    return Card(
      margin: const EdgeInsets.only(bottom: 7),
      elevation: 0,
      color: _colors.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: _colors.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListTile(
        dense: true,
        leading: Icon(
          room.conferenceId != null
              ? Icons.graphic_eq_rounded
              : Icons.forum_outlined,
        ),
        title: Text(
          room.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: _muted(
          [
            if (categories.isNotEmpty) categories,
            room.conferenceId != null
                ? _t('conferenceLabel')
                : _t('count', {'count': room.participants.length}),
          ].join('\n'),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (unread > 0) Badge(label: Text('$unread')),
            if (canEdit)
              _chatEditButton(room)
            else if (unread == 0)
              const Icon(Icons.chevron_right),
          ],
        ),
        onTap: _busy
            ? null
            : () {
                if (joined) {
                  _openRoom(room.id);
                } else if (canEdit && room.conferenceId != null) {
                  _openHostingOnly(room);
                } else if (canEdit) {
                  _showRoomEditor(room);
                }
              },
      ),
    );
  }

  String _chatCategoryLabels(ChatRoom room) {
    final tree = RoleDirectoryTree(_store.roleDirectory);
    final categories = room.categories
        .map(tree.entry)
        .whereType<RoleDirectoryEntry>()
        .toList();
    if (categories.isEmpty &&
        room.participants.length == 2 &&
        room.participants.contains(_role)) {
      final peer = room.participants.firstWhere((role) => role != _role);
      final category = tree.categoryOf(peer);
      if (category != null) categories.add(category);
    }
    return categories
        .map((category) => tree.path(_store, category))
        .join(' · ');
  }

  Future<void> _showUserDirectory() async {
    if (_role != Role.development) return;
    final role = await showDialog<Role>(
      context: context,
      builder: (_) => UserDirectoryDialog(store: _store, device: _device),
    );
    if (role == null || !mounted) return;
    await _change(() async {
      final chatId = await _store.openDirectoryChat(
        _role,
        role,
        roleTitle(_store, role),
      );
      if (mounted) await _enterRoom(chatId);
    });
  }

  Widget _chatEditButton(ChatRoom room) => IconButton(
    tooltip: _t('editChat'),
    onPressed: _busy ? null : () => _showRoomEditor(room),
    icon: const Icon(Icons.edit_outlined),
  );

  Future<void> _showParticipants(ChatRoom room) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      contentPadding: const EdgeInsets.all(16),
      title: Text(_t('chatParticipants')),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final role in Role.values)
            if (room.participants.contains(role))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: _avatar(role),
                title: Text(roleTitle(_store, role)),
                subtitle: _participantDetails(role),
              ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(_t('close')),
        ),
      ],
    ),
  );

  Widget? _participantDetails(Role role) {
    final details = userDetails(
      _store.profile(role),
      showPhone: _role == Role.development,
    );
    return details.isEmpty ? null : Text(details);
  }

  Widget _dateHeader(DateTime date, DateTime today, DateTime yesterday) {
    final label = DateUtils.isSameDay(date, today)
        ? _t('today')
        : DateUtils.isSameDay(date, yesterday)
        ? _t('yesterday')
        : [
            date.day.toString().padLeft(2, '0'),
            date.month.toString().padLeft(2, '0'),
            date.year.toString().padLeft(4, '0'),
          ].join('.');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Semantics(
          header: true,
          child: Text(
            label,
            style: TextStyle(
              color: _colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  String _attachmentName(ChatAttachment attachment) =>
      attachment.kind == AttachmentKind.voice
      ? _t('voiceMessage')
      : attachment.name;

  Future<void> _attachTask(int roomId) async {
    if (_busy || !_store.canAssignChatTasks(_role)) return;
    final room = _store.roomFor(_role, roomId);
    final task = await showDialog<ChatTaskDraft>(
      context: context,
      builder: (_) => ChatTaskEditor(store: _store, actor: _role, room: room),
    );
    if (task == null || !mounted || _room != roomId) return;
    await _change(() async {
      await _store.sendChatTask(_role, roomId, task);
      if (mounted) _scrollToLatest();
    });
  }

  Widget _taskCard(int roomId, ChatMessage message) => ChatTaskCard(
    task: message.task!,
    store: _store,
    clock: _taskClock,
    viewer: _role,
    onComplete: _busy
        ? null
        : (occurrence) {
            unawaited(
              _change(() async {
                await _store.completeChatTask(
                  _role,
                  roomId,
                  message.id,
                  occurrence,
                );
                if (mounted) {
                  _taskClock.value = DateTime.now();
                  _scrollToLatest();
                }
              }),
            );
          },
    onRemind: _busy || message.author != _role
        ? null
        : () {
            unawaited(
              _change(() async {
                await _store.remindChatTask(_role, roomId, message.id);
                if (mounted) {
                  _toast('taskReminderSent');
                  _scrollToLatest();
                }
              }),
            );
          },
  );

  Future<void> _showPinnedTasks(int roomId, List<ChatMessage> pinned) =>
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_t('taskPinnedTitle')),
          scrollable: true,
          contentPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          content: SizedBox(
            width: 480,
            child: ValueListenableBuilder<DateTime>(
              valueListenable: _taskClock,
              builder: (_, _, _) {
                if (!mounted || _room != roomId) return const SizedBox.shrink();
                final current = {
                  for (final message in _store.messages(_role, roomId))
                    if (message.task != null) message.id: message,
                };
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final pinnedMessage in pinned)
                      if (current[pinnedMessage.id] case final message?)
                        _panel([_taskCard(roomId, message)]),
                  ],
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_t('close')),
            ),
          ],
        ),
      );

  IconData _attachmentIcon(AttachmentKind kind) => switch (kind) {
    AttachmentKind.file => Icons.insert_drive_file_outlined,
    AttachmentKind.image => Icons.image_outlined,
    AttachmentKind.audio => Icons.audio_file_outlined,
    AttachmentKind.voice => Icons.mic_outlined,
  };

  Widget _attachmentMenu(int roomId) => PopupMenuButton<_ComposerAction>(
    tooltip: _t('attach'),
    enabled: !_busy,
    icon: const Icon(Icons.attach_file_rounded),
    onSelected: (action) {
      if (action.kind case final kind?) {
        unawaited(_attach(roomId, kind));
      } else {
        unawaited(_attachTask(roomId));
      }
    },
    itemBuilder: (_) => [
      for (final option in _ComposerAction.values)
        if (option.kind != null || _store.canAssignChatTasks(_role))
          PopupMenuItem(
            value: option,
            child: Row(
              children: [
                Icon(
                  option.kind == null
                      ? Icons.task_alt_rounded
                      : _attachmentIcon(option.kind!),
                ),
                const SizedBox(width: 12),
                Text(_t(option.label)),
              ],
            ),
          ),
    ],
  );

  Widget _attachmentDrafts() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        for (final attachment in _draftAttachments)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: InputChip(
                avatar: Icon(_attachmentIcon(attachment.kind), size: 18),
                label: Text(
                  _attachmentName(attachment),
                  overflow: TextOverflow.ellipsis,
                ),
                deleteButtonTooltipMessage: _t('removeAttachment'),
                onDeleted: _busy
                    ? null
                    : () {
                        _discard(attachment);
                        setState(() => _draftAttachments.remove(attachment));
                      },
              ),
            ),
          ),
      ],
    ),
  );

  Widget _chatAttachment(ChatAttachment attachment) {
    final directory = _attachmentDirectory;
    final name = _attachmentName(attachment);
    if (attachment.kind == AttachmentKind.image && directory != null) {
      final file = File(
        [directory, attachment.storageKey].join(Platform.pathSeparator),
      );
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _showPhoto(file, name),
          child: Image.file(
            file,
            cacheWidth: 800,
            height: 160,
            fit: BoxFit.contain,
            semanticLabel: name,
            errorBuilder: (_, _, _) => _muted(name),
          ),
        ),
      );
    }
    final audio =
        attachment.kind == AttachmentKind.voice ||
        attachment.kind == AttachmentKind.audio;
    final playing = _playingAudio == attachment.storageKey;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(_attachmentIcon(attachment.kind)),
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: audio
          ? IconButton(
              tooltip: _t(playing ? 'stopAudio' : 'playAudio'),
              icon: Icon(
                playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
              ),
              onPressed: _busy ? null : () => _playAudio(attachment),
            )
          : const Icon(Icons.open_in_new_rounded),
      onTap: _busy
          ? null
          : () {
              if (audio) {
                unawaited(_playAudio(attachment));
              } else {
                unawaited(_change(() => _device.openAttachment(attachment)));
              }
            },
    );
  }

  Future<void> _showPhoto(File file, String title) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      contentPadding: const EdgeInsets.all(16),
      title: Text(title),
      content: InteractiveViewer(
        child: Image.file(
          file,
          cacheWidth: 1600,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => _muted(_t('attachmentUnavailable')),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(_t('close')),
        ),
      ],
    ),
  );

  Widget _chatMessage(int roomId, ChatMessage message) {
    final person = _store.profile(message.author);
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(message.sentAt),
      alwaysUse24HourFormat: _store.language != 'en',
    );
    final own = message.author == _role;
    return Align(
      alignment: own
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: 0.86,
        child: _panel([
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _avatar(message.author, radius: 16),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      roleTitle(_store, message.author),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (person.name.isNotEmpty) _muted(person.name),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _muted(time),
                  if (message.editedAt != null) _muted(_t('edited')),
                ],
              ),
              if (message.author == _role &&
                  message.task == null &&
                  message.taskEvent == null)
                IconButton(
                  tooltip: _t('editMessage'),
                  onPressed: _busy
                      ? null
                      : () => _showMessageEditor(roomId, message),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
            ],
          ),
          if (message.task != null)
            _taskCard(roomId, message)
          else if (message.taskEvent != null) ...[
            const SizedBox(height: 7),
            Text(chatTaskNoticeText(_store.language, message)),
          ] else if (message.body.isNotEmpty) ...[
            const SizedBox(height: 7),
            SelectableText(message.body),
          ],
          for (final attachment in message.attachments)
            _chatAttachment(attachment),
          if (message.body.isEmpty &&
              message.attachments.isEmpty &&
              message.task == null &&
              message.taskEvent == null)
            _muted(_t('attachmentRemoved')),
        ], highlighted: own),
      ),
    );
  }

  Widget _chat(int id) {
    final room = _store.roomFor(_role, id);
    final categories = _chatCategoryLabels(room);
    final messages = _store.messages(_role, id);
    final today = DateTime.now();
    final pinned = messages
        .where((message) {
          final task = message.task;
          return task != null &&
              task.info.repeat != TaskRepeat.once &&
              task.info.endsAt?.isBefore(today) != true;
        })
        .toList()
        .reversed
        .toList();
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _title(room.name)),
              if (OptimaStore.canEditRoom(_role, room)) _chatEditButton(room),
            ],
          ),
          if (categories.isNotEmpty) _muted(categories),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.people_outline_rounded, size: 18),
                onPressed: _busy ? null : () => _showParticipants(room),
                label: Text(_t('count', {'count': room.participants.length})),
              ),
              if (pinned.isNotEmpty)
                TextButton.icon(
                  icon: const Icon(Icons.push_pin_outlined, size: 17),
                  onPressed: _busy ? null : () => _showPinnedTasks(id, pinned),
                  label: Text(_t('taskPinned', {'count': pinned.length})),
                ),
            ],
          ),
          if (room.conferenceId != null)
            _conferencePanel(retry: () => _openConference(room)),
          const SizedBox(height: 12),
          Expanded(
            child: ListView(
              controller: _thread,
              children: [
                if (messages.isEmpty) _muted(_t('noMessages')),
                for (var index = 0; index < messages.length; index++) ...[
                  if (index == 0 ||
                      !DateUtils.isSameDay(
                        messages[index - 1].sentAt,
                        messages[index].sentAt,
                      ))
                    _dateHeader(messages[index].sentAt, today, yesterday),
                  _chatMessage(id, messages[index]),
                ],
              ],
            ),
          ),
          if (_draftAttachments.isNotEmpty) _attachmentDrafts(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _attachmentMenu(id),
              Expanded(
                child: TextField(
                  key: const Key('message'),
                  controller: _message,
                  textCapitalization: TextCapitalization.sentences,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 2000,
                  decoration: InputDecoration(
                    labelText: _t('message'),
                    counterText: '',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: _t('send'),
                icon: const Icon(Icons.send_rounded),
                onPressed: _busy ? null : () => _sendMessage(id),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _conferencePanel({VoidCallback? retry}) {
    final active = _activeConference;
    if (active != null) {
      return ConferenceAudio(
        key: ValueKey(active.connection.endpoint),
        room: active.room,
        connection: active.connection,
        store: _store,
        role: _role,
      );
    }
    if (_hostingOnly != null && _conferenceHost != null && !_conferenceFailed) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.graphic_eq_rounded),
        title: Text(_t('conferenceHosting')),
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.graphic_eq_rounded),
      title: Text(
        _t(
          _conferenceFailed ? 'conferenceUnavailable' : 'conferenceConnecting',
        ),
      ),
      trailing: _conferenceFailed && retry != null
          ? IconButton(
              onPressed: retry,
              icon: const Icon(Icons.refresh),
              tooltip: _t('refresh'),
            )
          : null,
    );
  }

  Widget _conferenceDetail(
    String title, {
    String category = '',
    VoidCallback? retry,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(title),
        if (category.isNotEmpty) _muted(category),
        const SizedBox(height: 12),
        _conferencePanel(retry: retry),
      ],
    ),
  );

  Widget _choice(String key, String value, List<(String, String)> items) =>
      DropdownButtonFormField<String>(
        key: ValueKey('$key-$value'),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: _t(key)),
        items: [
          for (final (id, label) in items)
            DropdownMenuItem(
              value: id,
              child: Text(label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _busy
            ? null
            : (selected) {
                if (selected == null) return;
                _change(() async {
                  await _store.preference(key, selected);
                  if (mounted) widget.updateAppearance();
                });
              },
      );

  Widget _interfaceScale() {
    final labels = [
      _t('interfaceScaleCompact'),
      _t('interfaceScaleSmall'),
      _t('interfaceScaleNormal'),
      _t('interfaceScaleLarge'),
    ];
    final selected =
        _scalePreview ??
        OptimaStore.interfaceScales.indexOf(_store.interfaceScale);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_t('interfaceScale')),
        Slider(
          key: const ValueKey('interface-scale'),
          value: selected.toDouble(),
          max: (labels.length - 1).toDouble(),
          divisions: labels.length - 1,
          label: labels[selected],
          semanticFormatterCallback: (value) => labels[value.round()],
          onChanged: _busy
              ? null
              : (value) => setState(() => _scalePreview = value.round()),
          onChangeEnd: _busy
              ? null
              : (value) => _change(() async {
                  try {
                    await _store.preference(
                      'interfaceScale',
                      OptimaStore.interfaceScales[value.round()],
                    );
                    if (mounted) widget.updateAppearance();
                  } finally {
                    if (mounted) setState(() => _scalePreview = null);
                  }
                }),
        ),
        Row(
          children: [
            for (final label in labels)
              Expanded(child: Text(label, textAlign: TextAlign.center)),
          ],
        ),
      ],
    );
  }

  Widget _settings() {
    final profile = _store.profile(_role);
    return ListView(
      key: const Key('settings'),
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
      children: [
        _title(_t('settings')),
        const SizedBox(height: 14),
        _panel([
          _subtitle('profile'),
          const SizedBox(height: 12),
          Row(
            children: [
              _avatar(_role, radius: 24),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  roleTitle(_store, _role),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _change(() async {
                        final photo = await _device.photo();
                        if (!mounted || photo == null) return;
                        await _store.setPhoto(_role, photo);
                        if (mounted) _toast('profileSaved');
                      }),
                child: Text(
                  _t(profile.photo == null ? 'addPhoto' : 'changePhoto'),
                ),
              ),
            ],
          ),
        ]),
        _panel([
          _subtitle('appearance'),
          const SizedBox(height: 12),
          _choice('theme', _store.theme, [
            for (final id in OptimaStore.themes) (id, _t(id)),
          ]),
          const SizedBox(height: 10),
          _choice('language', _store.language, const [
            ('ru', 'Русский'),
            ('kk', 'Қазақша'),
            ('en', 'English'),
          ]),
          const SizedBox(height: 12),
          _interfaceScale(),
        ]),
        _panel([
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.security_outlined),
            title: Text(_t('permissions')),
            trailing: const Icon(Icons.chevron_right),
            onTap: _busy
                ? null
                : () {
                    setState(() => _permissions = true);
                    unawaited(_refreshNotifications());
                    if (_isDriver) unawaited(_refreshLocation());
                  },
          ),
        ]),
        if (_role == Role.development)
          _panel([
            _subtitle('database'),
            if (Platform.isAndroid)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.system_update),
                title: const Text('Обновления Optima'),
                subtitle: Text(
                  _updates.enabled
                      ? 'Автообновление включено'
                      : 'Автообновление выключено',
                ),
                onTap: !_updatesReady
                    ? null
                    : () async {
                        await showDialog<void>(
                          context: context,
                          builder: (_) => UpdateSettings(_updates),
                        );
                        if (mounted) setState(() {});
                      },
              ),
            ListTile(
              leading: const Icon(Icons.cloud_upload_outlined),
              title: const Text('Обновить файл'),
              subtitle: const Text('Google Таблицы · Лободы · Тара'),
              contentPadding: EdgeInsets.zero,
              onTap: _busy
                  ? null
                  : () => showDialog<void>(
                      context: context,
                      builder: (_) => LobodyReport(
                        store: _store,
                        actor: _role,
                        session: _reportSession,
                      ),
                    ),
            ),
            ListTile(
              leading: const Icon(Icons.code_rounded),
              title: Text(_t('editDatabase')),
              contentPadding: EdgeInsets.zero,
              onTap: _busy ? null : _editDatabase,
            ),
            ListTile(
              leading: const Icon(Icons.upgrade_rounded),
              title: Text(_t('databaseUpgrade')),
              contentPadding: EdgeInsets.zero,
              onTap: _busy ? null : _upgradeDatabase,
            ),
            ListTile(
              leading: const Icon(Icons.archive_outlined),
              title: Text(_t('weeklyZip')),
              subtitle: Text(_t('weeklyZipHint')),
              contentPadding: EdgeInsets.zero,
              onTap: _busy ? null : _saveWeeklyZip,
            ),
            ListTile(
              leading: const Icon(Icons.file_upload_outlined),
              title: Text(_t('exportDatabase')),
              contentPadding: EdgeInsets.zero,
              onTap: _busy ? null : _exportDatabase,
            ),
            ListTile(
              leading: const Icon(Icons.file_download_outlined),
              title: Text(_t('importDatabase')),
              contentPadding: EdgeInsets.zero,
              onTap: _busy ? null : _importDatabase,
            ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: _colors.error),
              textColor: _colors.error,
              title: Text(_t('clearDatabase')),
              contentPadding: EdgeInsets.zero,
              onTap: _busy ? null : _clearDatabase,
            ),
          ]),
        OutlinedButton.icon(
          onPressed: _busy
              ? null
              : () => _change(() async {
                  unawaited(
                    _device.clearNotifications().catchError((Object _) {}),
                  );
                  await widget.onSignOut();
                }),
          icon: const Icon(Icons.logout),
          label: Text(_t('signOut')),
        ),
      ],
    );
  }

  Future<Directory> _mediaDirectory() async {
    final path = _attachmentDirectory ?? await _device.attachmentDirectory();
    if (path == null) throw const OptimaError('backupIoFailed');
    return Directory(path);
  }

  Future<void> _editDatabase() => _change(() async {
    final source = await _store.databaseEditorJson(_role);
    if (!mounted) return;
    final edited = await showDialog<String>(
      context: context,
      builder: (_) =>
          _DatabaseJsonEditor(source: source, language: _store.language),
    );
    if (edited == null || !mounted) return;
    final apply = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_t('databaseEditorApply')),
        content: Text(_t('databaseEditorPrompt')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_t('apply')),
          ),
        ],
      ),
    );
    if (apply != true || !mounted) return;
    await _store.applyDatabaseEditorJson(_role, edited);
    await _databaseChanged('databaseEdited');
  });

  Future<void> _saveWeeklyZip() => _change(() async {
    final actor = _role;
    if (actor != Role.development) throw const OptimaError('noAccess');
    _toast('reportPreparing');
    try {
      final bytes = await weeklyReport(_store, actor);
      if (!mounted || _role != actor) return;
      final date = DateTime.now().toIso8601String().split('T').first;
      final path = await FilePicker.platform.saveFile(
        dialogTitle: _t('weeklyZip'),
        fileName: 'Optima-$date.zip',
        bytes: bytes,
      );
      if (path != null && mounted) _toast('reportSaved');
    } on OptimaError {
      rethrow;
    } catch (_) {
      if (mounted) _toast('reportFailed');
    }
  });

  Future<void> _exportDatabase() => _change(() async {
    final directory = await _device.backupDirectory();
    if (directory == null) throw const OptimaError('backupIoFailed');
    final file = await _store.exportDatabase(
      _role,
      Directory(directory),
      await _mediaDirectory(),
    );
    try {
      if (mounted && await _device.saveBackup(file.path) && mounted)
        _toast('databaseExported');
    } finally {
      await file.delete().catchError((Object _) => file);
      await file.parent.delete().catchError((Object _) => file.parent);
    }
  });

  Future<void> _upgradeDatabase() => _change(() async {
    final path = await _device.pickBackup();
    if (path == null) return;
    final file = File(path);
    try {
      final preview = await _store.inspectDatabaseUpgrade(
        _role,
        await file.readAsString(),
      );
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          contentPadding: const EdgeInsets.all(16),
          title: Text(_t('databaseUpgrade')),
          content: Text(
            _t('databaseUpgradePrompt', {
              'suppliers': preview.suppliers.length,
              'products': preview.products.length,
              'groups': preview.storageGroups.length,
              'stock': preview.stockRows.length,
              'matched': preview.matchedSchedules,
              'pending': preview.pendingSchedules,
            }),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_t('apply')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await _store.applyDatabaseUpgrade(_role, preview);
      if (mounted) {
        _toast(
          _t('databaseUpgradeApplied', {
            'suppliers': result.suppliers,
            'products': result.products,
            'groups': result.storageGroups,
            'stock': result.stockRows,
            'pending': result.pendingSchedules,
          }),
        );
      }
    } finally {
      await file.delete().catchError((Object _) => file);
    }
  });

  Future<void> _importDatabase() => _change(() async {
    final path = await _device.pickBackup();
    if (path == null) return;
    final file = File(path);
    try {
      final backup = await _store.inspectDatabase(_role, file);
      if (!mounted ||
          !await _confirmDatabaseChange(
            'importDatabase',
            _t('importDatabasePrompt', {
              'rooms': backup.rooms,
              'messages': backup.messages,
            }),
            'restore',
          ))
        return;
      final cleaned = await _store.importDatabase(
        _role,
        backup,
        await _mediaDirectory(),
      );
      await _databaseChanged(
        cleaned ? 'databaseImported' : 'databaseCleanupFailed',
      );
    } finally {
      await file.delete().catchError((Object _) => file);
    }
  });

  Future<void> _clearDatabase() => _change(() async {
    if (!await _confirmDatabaseChange(
      'clearDatabase',
      _t('clearDatabasePrompt'),
      'erase',
    ))
      return;
    final cleaned = await _store.clearDatabase(_role, await _mediaDirectory());
    await _databaseChanged(
      cleaned ? 'databaseCleared' : 'databaseCleanupFailed',
    );
  });

  Future<bool> _confirmDatabaseChange(
    String title,
    String message,
    String action,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          contentPadding: const EdgeInsets.all(16),
          title: Text(_t(title)),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_t('cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _colors.error,
                foregroundColor: _colors.onError,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_t(action)),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _databaseChanged(String status) async {
    await _device.clearNotifications().catchError((Object _) {});
    if (!mounted) return;
    _toast(status);
  }

  Widget _permissionItem(
    String name,
    bool active,
    Future<void> Function() request,
  ) => _panel([
    _subtitle(name),
    const SizedBox(height: 5),
    _muted(_t(active ? 'allowed' : 'notAllowed')),
    const SizedBox(height: 9),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton(
        onPressed: _busy ? null : () => _change(request),
        child: Text(_t(active ? 'permissionSettings' : 'allow')),
      ),
    ),
  ]);

  Widget _permissionPage() => ListView(
    key: const Key('permissions'),
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
    children: [
      _title(_t('permissions')),
      const SizedBox(height: 14),
      _permissionItem('notifications', _notificationsAllowed, () async {
        final allowed = await _device.requestNotifications();
        if (mounted) setState(() => _notificationsAllowed = allowed);
        unawaited(_refreshNotifications());
      }),
      if (_isDriver)
        _permissionItem('location', _locationAllowed, () async {
          final allowed = await _device.requestLocation(_role.name);
          if (mounted) setState(() => _locationAllowed = allowed);
        }),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final id = _room;
    final guest = _guestConference;
    final host = _hostingOnly;
    final unread = _store.incoming(_role).count;
    final tabs = [
      if (_hasSupplyOrders) 2,
      0,
      if (_role == Role.development) 3,
      if (_role == Role.development) 4,
      1,
    ];
    final screen = id != null
        ? _chat(id)
        : guest != null
        ? _conferenceDetail(guest.room.name, category: guest.room.category)
        : host != null
        ? _conferenceDetail(
            host.name,
            category: _chatCategoryLabels(host),
            retry: () => _openConference(host),
          )
        : _permissions
        ? _permissionPage()
        : _tab == 0
        ? _chatList()
        : _tab == 2 && _role == Role.development
        ? SupplyPage(
            store: _store,
            device: _device,
            branches: _store.supplyBranches(_role),
            edit: _busy ? null : _editSupplyBranch,
            openChat: _busy ? null : _openSupplyChat,
            reorderBranches: _busy ? null : _reorderSupplyBranches,
          )
        : _tab == 2
        ? SupplyOperatorPage(store: _store, device: _device, actor: _role)
        : _tab == 3
        ? RoleDirectoryPage(
            store: _store,
            device: _device,
            actor: _role,
            onChanged: () => setState(() {}),
          )
        : _tab == 4 && _role == Role.development
        ? const SizedBox.shrink()
        : _settings();
    return PopScope(
      canPop: !_inDetail,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _inDetail) _closeDetail();
      },
      child: Scaffold(
        appBar: _inDetail
            ? AppBar(
                leading: IconButton(
                  tooltip: _t('back'),
                  onPressed: _busy ? null : _closeDetail,
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              )
            : null,
        body: SafeArea(
          top: !_inDetail,
          bottom: _inDetail,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: _aiOpened && _role == Role.development
                  ? IndexedStack(
                      index: _tab == 4 && !_inDetail ? 1 : 0,
                      children: [
                        screen,
                        DeveloperAiPage(language: _store.language),
                      ],
                    )
                  : screen,
            ),
          ),
        ),
        bottomNavigationBar: _inDetail
            ? null
            : NavigationBar(
                selectedIndex: tabs.indexOf(_tab),
                onDestinationSelected: _busy
                    ? null
                    : (value) => setState(() {
                        _tab = tabs[value];
                        if (_tab == 4) _aiOpened = true;
                      }),
                destinations: [
                  if (_hasSupplyOrders)
                    NavigationDestination(
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: _t('supplyGroup'),
                    ),
                  NavigationDestination(
                    icon: Badge(
                      isLabelVisible: unread > 0,
                      label: Text(unread > 99 ? '99+' : '$unread'),
                      child: const Icon(Icons.chat_bubble_outline_rounded),
                    ),
                    label: _t('chats'),
                  ),
                  if (_role == Role.development)
                    NavigationDestination(
                      icon: const Icon(Icons.badge_outlined),
                      label: _t('rolesTab'),
                    ),
                  if (_role == Role.development)
                    NavigationDestination(
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: _t('aiTab'),
                    ),
                  NavigationDestination(
                    icon: const Icon(Icons.settings_outlined),
                    label: _t('settings'),
                  ),
                ],
              ),
      ),
    );
  }
}

class _DatabaseJsonEditor extends StatefulWidget {
  const _DatabaseJsonEditor({required this.source, required this.language});

  final String source;
  final String language;

  @override
  State<_DatabaseJsonEditor> createState() => _DatabaseJsonEditorState();
}

class _DatabaseJsonEditorState extends State<_DatabaseJsonEditor> {
  late final controller = TextEditingController(text: widget.source);

  String t(String key) => translate(widget.language, key);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return Dialog(
      child: SizedBox(
        width: screen.width > 900 ? 820 : screen.width - 40,
        height: screen.height * 0.82,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t('editDatabase'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                t('databaseEditorHint'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: TextField(
                  key: const Key('database-json-editor'),
                  controller: controller,
                  expands: true,
                  minLines: null,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    height: 1.45,
                  ),
                  textAlignVertical: TextAlignVertical.top,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.all(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(t('cancel')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, controller.text),
                    child: Text(t('save')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VoiceCapture extends StatefulWidget {
  const _VoiceCapture({required this.language});
  final String language;

  @override
  State<_VoiceCapture> createState() => _VoiceCaptureState();
}

class _VoiceCaptureState extends State<_VoiceCapture> {
  final _elapsed = Stopwatch()..start();
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  String _t(String key) => translate(widget.language, key);

  @override
  Widget build(BuildContext context) {
    final seconds = _elapsed.elapsed.inSeconds;
    return AlertDialog(
      contentPadding: const EdgeInsets.all(16),
      title: Text(_t('recordingVoice')),
      content: Row(
        children: [
          Icon(Icons.mic, color: Theme.of(context).colorScheme.error),
          const SizedBox(width: 10),
          Text(
            [
              (seconds ~/ 60).toString().padLeft(2, '0'),
              (seconds % 60).toString().padLeft(2, '0'),
            ].join(':'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(_t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(_t('finishRecording')),
        ),
      ],
    );
  }
}

class _ChatDraft {
  const _ChatDraft(
    this.name,
    this.participants, {
    this.conference = false,
    this.categories = const {},
    this.delete = false,
  });
  final String name;
  final Set<Role> participants;
  final bool conference;
  final Set<String> categories;
  final bool delete;
}

class _ChatEditor extends StatefulWidget {
  const _ChatEditor({required this.store, this.room});
  final OptimaStore store;
  final ChatRoom? room;

  @override
  State<_ChatEditor> createState() => _ChatEditorState();
}

class _ChatEditorState extends State<_ChatEditor> {
  late final _title = TextEditingController(text: widget.room?.name);
  late final _participants = <Role>{
    ...(widget.room?.participants.where(activeRoles.contains) ??
        {Role.development}),
  };
  late final _categories = <String>{...?widget.room?.categories};
  String? _error;
  late bool _conference = widget.room?.conferenceId != null;

  String _t(String key) => translate(widget.store.language, key);

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _title.text.trim();
    if (title.isEmpty || _participants.isEmpty) {
      setState(
        () => _error = title.isEmpty ? 'invalidTitle' : 'chooseParticipants',
      );
      return;
    }
    Navigator.pop(
      context,
      _ChatDraft(
        title,
        {..._participants},
        conference: _conference,
        categories: {..._categories},
      ),
    );
  }

  void _setParticipantSelection(
    RoleDirectoryTree tree,
    Role role,
    bool selected,
  ) {
    setState(() {
      if (selected) {
        _participants.add(role);
      } else {
        _participants.remove(role);
        _categories.removeWhere((id) => tree.rolesIn(id).contains(role));
      }
      _error = null;
    });
  }

  void _setCategorySelection(
    RoleDirectoryTree tree,
    RoleDirectoryEntry entry,
    Set<Role> members,
    bool selected,
  ) {
    setState(() {
      if (selected) {
        _participants.addAll(members);
        _categories.add(entry.id);
        if (_title.text.trim().isEmpty)
          _title.text = directoryLabel(widget.store, entry);
      } else {
        _participants.removeAll(members);
        _categories.removeWhere((id) => tree.rolesIn(id).any(members.contains));
      }
      _error = null;
    });
  }

  List<Widget> _participantRows(
    RoleDirectoryTree tree,
    String? parent,
    int depth,
  ) {
    final store = widget.store;
    final indent = 10.0 * depth.clamp(0, 4);
    return [
      for (final entry in tree.childrenOf(parent))
        if (entry.role case final Role role)
          CheckboxListTile(
            key: ValueKey('participant-${role.name}'),
            contentPadding: EdgeInsetsDirectional.only(start: indent),
            controlAffinity: ListTileControlAffinity.leading,
            visualDensity: VisualDensity.compact,
            title: Text(roleTitle(store, role)),
            secondary: UserAvatar(
              title: roleTitle(store, role),
              photo: store.profile(role).photo,
              radius: 16,
            ),
            subtitle: userDetails(store.profile(role), showPhone: true).isEmpty
                ? null
                : Text(userDetails(store.profile(role), showPhone: true)),
            value: _participants.contains(role),
            onChanged: (selected) =>
                _setParticipantSelection(tree, role, selected == true),
          )
        else
          _categoryRow(tree, entry, indent, depth),
    ];
  }

  Widget _categoryRow(
    RoleDirectoryTree tree,
    RoleDirectoryEntry entry,
    double indent,
    int depth,
  ) {
    final roles = tree.rolesIn(entry.id);
    final all = roles.isNotEmpty && _participants.containsAll(roles);
    final any = roles.any(_participants.contains);
    final label = directoryLabel(widget.store, entry);
    return ExpansionTile(
      key: PageStorageKey('chat-category-${entry.id}'),
      initiallyExpanded: true,
      tilePadding: EdgeInsetsDirectional.only(start: indent),
      visualDensity: VisualDensity.compact,
      leading: Tooltip(
        message: _t('selectChatCategory'),
        child: Checkbox(
          key: ValueKey('participant-category-${entry.id}'),
          semanticLabel: label,
          tristate: true,
          value: all
              ? true
              : any
              ? null
              : false,
          onChanged: roles.isEmpty
              ? null
              : (_) => _setCategorySelection(tree, entry, roles, !all),
        ),
      ),
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      children: _participantRows(tree, entry.id, depth + 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final store = widget.store;
    final tree = RoleDirectoryTree(store.roleDirectory);
    return AlertDialog(
      title: Text(_t(widget.room == null ? 'newChat' : 'editChat')),
      scrollable: true,
      contentPadding: const EdgeInsets.all(16),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('chat-title'),
            controller: _title,
            maxLength: 70,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: _t('chatTitle'),
              counterText: '',
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          SwitchListTile(
            key: const Key('conference-switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(_t('conferenceLabel')),
            value: _conference,
            onChanged: (value) => setState(() => _conference = value),
          ),
          const SizedBox(height: 14),
          Text(
            _t('participants'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          ..._participantRows(tree, null, 0),
          if (error != null)
            Text(
              _t(error),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        if (widget.room != null)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () =>
                Navigator.pop(context, const _ChatDraft('', {}, delete: true)),
            child: Text(_t('deleteChat')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t('cancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(_t(widget.room == null ? 'create' : 'save')),
        ),
      ],
    );
  }
}

const _attachmentOptions = [
  (AttachmentKind.file, 'attachFile'),
  (AttachmentKind.image, 'attachImage'),
  (AttachmentKind.audio, 'attachAudio'),
  (AttachmentKind.voice, 'recordVoice'),
];

class _MessageChanges {
  const _MessageChanges(this.body, this.files, this.added);
  final String body;
  final List<ChatAttachment> files;
  final List<ChatAttachment> added;
}

class _MessageEditor extends StatefulWidget {
  const _MessageEditor({
    required this.language,
    required this.message,
    required this.choose,
    required this.discard,
  });
  final String language;
  final ChatMessage message;
  final Future<ChatAttachment?> Function(AttachmentKind) choose;
  final void Function(ChatAttachment) discard;

  @override
  State<_MessageEditor> createState() => _MessageEditorState();
}

class _MessageEditorState extends State<_MessageEditor> {
  late String _body = widget.message.body;
  late final _files = List<ChatAttachment>.of(widget.message.attachments);
  final _newFiles = <String, ChatAttachment>{};
  bool _submitted = false;
  bool _picking = false;
  String? _error;

  String _t(String key) => translate(widget.language, key);

  @override
  void dispose() {
    if (!_submitted) _newFiles.values.forEach(widget.discard);
    super.dispose();
  }

  void _removeNew(ChatAttachment file) {
    final staged = _newFiles.remove(file.storageKey);
    if (staged != null) widget.discard(staged);
  }

  Future<void> _pick(AttachmentKind kind, [int? index]) async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await widget.choose(kind);
      if (file == null) return;
      if (!mounted) {
        widget.discard(file);
        return;
      }
      setState(() {
        if (index == null) {
          _files.add(file);
        } else {
          _removeNew(_files[index]);
          _files[index] = file;
        }
        _newFiles[file.storageKey] = file;
      });
    } on PlatformException catch (error) {
      if (mounted)
        setState(
          () => _error =
              const {
                'recordingFailed',
                'microphoneDenied',
                'attachmentUnavailable',
              }.contains(error.code)
              ? error.code
              : 'attachmentUnavailable',
        );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _submit() {
    final text = _body.trim();
    if (text.length > 2000 ||
        (text.isEmpty &&
            _files.isEmpty &&
            widget.message.attachments.isEmpty &&
            widget.message.body.isNotEmpty)) {
      setState(() => _error = 'invalidMessage');
      return;
    }
    _submitted = true;
    Navigator.pop(
      context,
      _MessageChanges(text, List.of(_files), _newFiles.values.toList()),
    );
  }

  Widget _choose({int? index}) => PopupMenuButton<AttachmentKind>(
    tooltip: _t(index == null ? 'attach' : 'replaceAttachment'),
    enabled: !_picking,
    icon: Icon(
      index == null ? Icons.attach_file_rounded : Icons.swap_horiz_rounded,
    ),
    onSelected: (kind) => _pick(kind, index),
    itemBuilder: (_) => [
      for (final option in _attachmentOptions)
        PopupMenuItem(value: option.$1, child: Text(_t(option.$2))),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_t('editMessage')),
      scrollable: true,
      contentPadding: const EdgeInsets.all(16),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            key: const Key('edit-message'),
            initialValue: _body,
            minLines: 2,
            maxLines: 5,
            maxLength: 2000,
            decoration: InputDecoration(labelText: _t('message')),
            onChanged: (value) {
              _body = value;
              if (_error != null) setState(() => _error = null);
            },
          ),
          for (var index = 0; index < _files.length; index++)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _files[index].kind == AttachmentKind.voice
                        ? _t('voiceMessage')
                        : _files[index].name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                _choose(index: index),
                IconButton(
                  tooltip: _t('removeAttachment'),
                  icon: const Icon(Icons.close),
                  onPressed: _picking
                      ? null
                      : () => setState(() {
                          _removeNew(_files.removeAt(index));
                          _error = null;
                        }),
                ),
              ],
            ),
          Align(alignment: AlignmentDirectional.centerStart, child: _choose()),
          if (_error case final String error)
            Text(
              _t(error),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _picking ? null : () => Navigator.pop(context),
          child: Text(_t('cancel')),
        ),
        FilledButton(
          onPressed: _picking ? null : _submit,
          child: Text(_t('save')),
        ),
      ],
    );
  }
}
