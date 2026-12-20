import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

part 'accounts.dart';
part 'backup.dart';
part 'chat_tasks.dart';
part 'role_directory.dart';
part 'supply.dart';
part 'supply_catalog.dart';
part 'supply_documents.dart';
part 'supply_orders.dart';

typedef Json = Map<String, dynamic>;

enum Role {
  director,
  production,
  supply,
  logistics,
  development,
  driver,
  loader,
  supplyNurkena,
  supplyGornyak,
  supplyPrishakhtinsk,
  supplySaran,
  driver2,
  loader2,
  loader3,
  loader4,
  loader5,
  loader6,
}

const supplyRoles = [
  Role.supply,
  Role.supplyNurkena,
  Role.supplyGornyak,
  Role.supplyPrishakhtinsk,
  Role.supplySaran,
];
const driverRoles = [Role.driver, Role.driver2];
const loaderRoles = [
  Role.loader,
  Role.loader2,
  Role.loader3,
  Role.loader4,
  Role.loader5,
  Role.loader6,
];
const activeRoles = [
  ...supplyRoles,
  Role.logistics,
  Role.development,
  ...driverRoles,
  ...loaderRoles,
];
const demoPassword = 'optima.demo';

extension RoleAccount on Role {
  bool get isDriver => driverRoles.contains(this);

  String? get branch => switch (this) {
    Role.supply => 'branchLobody',
    Role.supplyNurkena => 'branchNurkena',
    Role.supplyGornyak => 'branchGornyak',
    Role.supplyPrishakhtinsk => 'branchPrishakhtinsk',
    Role.supplySaran => 'branchSaran',
    _ => null,
  };

  String get login => switch (this) {
    Role.driver || Role.driver2 => 'driver${driverRoles.indexOf(this) + 1}',
    Role.supply ||
    Role.supplyNurkena ||
    Role.supplyGornyak ||
    Role.supplyPrishakhtinsk ||
    Role.supplySaran => 'supply${supplyRoles.indexOf(this) + 1}',
    Role.loader ||
    Role.loader2 ||
    Role.loader3 ||
    Role.loader4 ||
    Role.loader5 ||
    Role.loader6 => 'loader${loaderRoles.indexOf(this) + 1}',
    _ => name,
  };
}

Role? parseRole(Object? value) =>
    Role.values.where((role) => role.name == value).firstOrNull;

Role? authenticateDemo(String login, String password, {Role? selected}) {
  final account = activeRoles
      .where((role) => role.login == login.trim().toLowerCase())
      .firstOrNull;
  return account != null && _allowsDemoLogin(account, password, selected)
      ? account
      : null;
}

class OptimaError implements Exception {
  const OptimaError(this.code);
  final String code;
}

class Profile {
  const Profile({
    this.name = '',
    this.phone = '',
    this.whatsapp = '',
    this.photo,
  });
  final String name;
  final String phone;
  final String whatsapp;
  final String? photo;

  Uri? get whatsappPhoneLink => whatsappPhoneUri(phone);
}

class VoiceConnection {
  const VoiceConnection(this.endpoint, this.key);

  static VoiceConnection? parse(String address, String key) {
    final uri = Uri.tryParse(address.trim());
    final token = key.trim();
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !RegExp(r'^[a-zA-Z0-9_-]{24,128}$').hasMatch(token)) {
      return null;
    }
    if (uri.scheme != 'wss' &&
        (uri.scheme != 'ws' || !isLocalAddress(uri.host))) {
      return null;
    }
    return VoiceConnection(
      uri.path.isEmpty || uri.path == '/' ? uri.replace(path: '/voice') : uri,
      token,
    );
  }

  static bool isLocalAddress(String host) {
    if (host == 'localhost' || host == '::1') return true;
    final parts = host.split('.').map(int.tryParse).toList();
    if (parts.length != 4 ||
        parts.any((part) => part == null || part < 0 || part > 255))
      return false;
    return parts[0] == 10 ||
        parts[0] == 127 ||
        (parts[0] == 192 && parts[1] == 168) ||
        (parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31) ||
        (parts[0] == 169 && parts[1] == 254);
  }

  final Uri endpoint;
  final String key;
}

class VoiceLink {
  const VoiceLink(this.id, this.endpoint);

  static VoiceLink? parse(Object? value) {
    if (value is Map && value['id'] is String && value['endpoint'] is String) {
      return VoiceLink(value['id'] as String, value['endpoint'] as String);
    }
    return null;
  }

  Json toJson() => {'id': id, 'endpoint': endpoint};
  final String id;
  final String endpoint;
}

class ChatRoom {
  const ChatRoom({
    required this.id,
    required this.name,
    required this.createdBy,
    required this.participants,
    this.voice,
    this.conferenceId,
    this.categories = const {},
  });

  factory ChatRoom.fromJson(Json json) => ChatRoom(
    id: json['id'] as int,
    name: json['name'] as String,
    createdBy: parseRole(json['createdBy'])!,
    participants: (json['participants'] as List)
        .map(parseRole)
        .whereType<Role>()
        .toSet(),
    voice: VoiceLink.parse(json['voice']),
    conferenceId: json['conferenceId'] as String?,
    categories: (json['categories'] as List? ?? const [])
        .whereType<String>()
        .toSet(),
  );

  final int id;
  final String name;
  final Role createdBy;
  final Set<Role> participants;
  final VoiceLink? voice;
  final String? conferenceId;
  final Set<String> categories;
}

enum AttachmentKind { file, image, audio, voice }

class ChatAttachment {
  const ChatAttachment(
    this.storageKey,
    this.name,
    this.kind,
    this.mimeType,
    this.bytes,
  );

  static ChatAttachment? parse(Object? data) {
    if (data is! Map) return null;
    final storageKey = data['storageKey'];
    final name = data['name'];
    final mimeType = data['mimeType'];
    final bytes = data['bytes'];
    final kind = AttachmentKind.values
        .where((value) => value.name == data['kind'])
        .firstOrNull;
    if (storageKey is! String ||
        !RegExp(r'^[a-f0-9-]{36}(?:\.[a-z0-9]{1,12})?$').hasMatch(storageKey) ||
        name is! String ||
        name.isEmpty ||
        mimeType is! String ||
        mimeType.isEmpty ||
        bytes is! int ||
        bytes < 0 ||
        kind == null) {
      return null;
    }
    return ChatAttachment(storageKey, name, kind, mimeType, bytes);
  }

  Json toJson() => {
    'storageKey': storageKey,
    'name': name,
    'kind': kind.name,
    'mimeType': mimeType,
    'bytes': bytes,
  };

  final String storageKey;
  final String name;
  final AttachmentKind kind;
  final String mimeType;
  final int bytes;
}

class ChatMessage {
  const ChatMessage(
    this.id,
    this.author,
    this.body,
    this.sentAt, {
    this.editedAt,
    this.attachments = const [],
    this.task,
    this.taskEvent,
  });
  factory ChatMessage.fromJson(Json json) => ChatMessage(
    json['id'] as int,
    parseRole(json['by'])!,
    json['body'] as String,
    DateTime.fromMillisecondsSinceEpoch(json['sentAt'] as int),
    editedAt: switch (json['editedAt']) {
      int timestamp => DateTime.fromMillisecondsSinceEpoch(timestamp),
      _ => null,
    },
    attachments: (json['attachments'] as List? ?? const [])
        .map(ChatAttachment.parse)
        .whereType<ChatAttachment>()
        .toList(growable: false),
    task: ChatTask.parse(json['task']),
    taskEvent: ChatTaskEvent.parse(json['taskEvent']),
  );

  final int id;
  final Role author;
  final String body;
  final DateTime sentAt;
  final DateTime? editedAt;
  final List<ChatAttachment> attachments;
  final ChatTask? task;
  final ChatTaskEvent? taskEvent;
}

class OptimaStore {
  OptimaStore(this._save);

  final Future<void> Function(String) _save;
  final _changes = StreamController<void>.broadcast(sync: true);
  Stream<void> get changes => _changes.stream;
  Future<void> _queue = Future.value();
  Json _state = _defaults();
  bool _legacyChatResetRequired = false;

  static Json _defaults() => {
    'schema': 3,
    'language': 'ru',
    'theme': 'system',
    'interfaceScale': 'normal',
    'remembered': null,
    'seq': 0,
    'profiles': <String, dynamic>{},
    'accounts': <String, dynamic>{},
    'roleDirectory': _defaultRoleDirectory(),
    'rooms': <dynamic>[],
    'branches': <dynamic>[],
    'supplyCatalog': _initialSupplyCatalog(),
    'messages': <String, dynamic>{},
    'read': <String, dynamic>{},
    'notified': <String, dynamic>{},
    'voiceEndpoint': '',
    'voiceKeys': <String, dynamic>{},
  };

  static const languages = ['ru', 'kk', 'en'];
  static const themes = ['system', 'light', 'dark'];
  static const interfaceScales = ['compact', 'small', 'normal', 'large'];

  String get language => _state['language'] as String;
  String get theme => _state['theme'] as String;
  String get interfaceScale => _state['interfaceScale'] as String;
  Role? get remembered {
    final role = parseRole(_state['remembered']);
    return activeRoles.contains(role) ? role : null;
  }

  String get voiceEndpoint => _state['voiceEndpoint'] as String;
  String voiceKey(Role role) => _state['voiceKeys'][role.name] as String? ?? '';
  VoiceConnection? voiceConnection(Role role) =>
      VoiceConnection.parse(voiceEndpoint, voiceKey(role));

  Future<void> saveVoiceConnection(Role role, String address, String secret) {
    final connection = VoiceConnection.parse(address, secret);
    if (connection == null &&
        (secret.trim().isNotEmpty ||
            (address.trim().isNotEmpty && address.trim() != voiceEndpoint))) {
      throw const OptimaError('voiceInvalidConnection');
    }
    return _write((draft) {
      if (connection == null) {
        draft['voiceKeys'].remove(role.name);
      } else {
        draft['voiceEndpoint'] = connection.endpoint.toString();
        draft['voiceKeys'][role.name] = connection.key;
      }
    });
  }

  void load(String? text) {
    _legacyChatResetRequired = false;
    if (text == null) return;
    try {
      final saved = jsonDecode(text);
      if (saved is! Json) return;
      final current = _defaults();
      if (saved['schema'] == 3) {
        current.addAll(saved);
        current['supplyCatalog'] ??= _initialSupplyCatalog();
        _ensureSupplyCatalog(current);
        _syncUnassignedBranchProducts(current);
      } else {
        _legacyChatResetRequired = saved['schema'] == 2;
        final olderProfiles = saved['profiles'];
        if (olderProfiles is Json) {
          current['profiles'] = {
            for (final role in activeRoles)
              if (olderProfiles[role.name] is Json)
                role.name: olderProfiles[role.name],
          };
        }
      }
      current['language'] = languages.contains(saved['language'])
          ? saved['language']
          : 'ru';
      current['theme'] = themes.contains(saved['theme'])
          ? saved['theme']
          : 'system';
      current['interfaceScale'] =
          interfaceScales.contains(saved['interfaceScale'])
          ? saved['interfaceScale']
          : 'normal';
      if (!_validRoleDirectory(current['roleDirectory'])) {
        current['roleDirectory'] = _defaultRoleDirectory();
      }
      _state = current;
    } on FormatException {
      _state = _defaults();
    }
  }

  Future<bool> finishLegacyChatReset(
    Future<String?> Function() attachmentDirectory,
  ) async {
    if (!_legacyChatResetRequired) return false;
    final path = await attachmentDirectory();
    if (path == null) throw const OptimaError('saveFailed');
    final media = Directory(path);
    if (await media.exists()) {
      await for (final entry in media.list(followLinks: false)) {
        if (entry is File) await entry.delete();
      }
    }
    await _write((_) {});
    _legacyChatResetRequired = false;
    return true;
  }

  Future<void> _write(void Function(Json) change) {
    final operation = _queue.then((_) async {
      final draft = jsonDecode(jsonEncode(_state)) as Json;
      change(draft);
      await _save(jsonEncode(draft));
      _state = draft;
      _changes.add(null);
    });
    _queue = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  Future<void> remember(Role? role) =>
      _write((draft) => draft['remembered'] = role?.name);

  Profile profile(Role role) {
    final values = _state['profiles'][role.name] as Json? ?? const {};
    return Profile(
      name: values['name'] as String? ?? '',
      phone: values['phone'] as String? ?? '',
      whatsapp: values['whatsapp'] as String? ?? '',
      photo: values['photo'] as String?,
    );
  }

  Json _profileDraft(Json draft, Role role) =>
      (draft['profiles'][role.name] ??= <String, dynamic>{}) as Json;

  Future<void> rename(Role role, String value) async {
    final name = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.length > 70) throw const OptimaError('invalidName');
    if (name == profile(role).name) return;
    await _write((draft) => _profileDraft(draft, role)['name'] = name);
  }

  Future<void> setPhoto(Role role, Uint8List? bytes) {
    if (bytes != null && (bytes.isEmpty || bytes.length > 220 * 1024)) {
      throw const OptimaError('invalidPhoto');
    }
    return _write((draft) {
      _profileDraft(draft, role)['photo'] = bytes == null
          ? null
          : base64Encode(bytes);
    });
  }

  Future<void> preference(String field, String value) async {
    final options = switch (field) {
      'language' => languages,
      'theme' => themes,
      'interfaceScale' => interfaceScales,
      _ => <String>[],
    };
    if (options.contains(value) && _state[field] != value) {
      await _write((draft) => draft[field] = value);
    }
  }

  Iterable<ChatRoom> get _rooms =>
      (_state['rooms'] as List).reversed.cast<Json>().map(ChatRoom.fromJson);

  List<ChatRoom> roomsFor(Role role) =>
      _rooms.where((room) => room.participants.contains(role)).toList();

  static bool canEditRoom(Role actor, ChatRoom room) =>
      actor == Role.development && actor == room.createdBy;

  List<ChatRoom> chatListFor(Role role) => _rooms
      .where(
        (room) => room.participants.contains(role) || canEditRoom(role, room),
      )
      .toList();

  ChatRoom roomFor(Role role, int roomId) {
    final room = _rooms.where((room) => room.id == roomId).firstOrNull;
    if (room == null || !room.participants.contains(role)) {
      throw const OptimaError('chatUnavailable');
    }
    return room;
  }

  Future<void> createRoom(
    Role actor,
    String name,
    Set<Role> participants, {
    VoiceLink? voice,
    bool conference = false,
    Set<String> categories = const {},
  }) {
    if (actor != Role.development) throw const OptimaError('noAccess');
    final details = _roomDetails(name, participants);
    return _write((draft) {
      final id = _nextId(draft);
      (draft['rooms'] as List).add({
        'id': id,
        'createdBy': actor.name,
        ...details,
        if (categories.isNotEmpty)
          'categories': _chatCategoryIds(draft, categories),
        if (voice != null) 'voice': voice.toJson(),
        if (conference) 'conferenceId': _newConferenceId(),
      });
    });
  }

  Future<void> editRoom(
    Role actor,
    int roomId,
    String name,
    Set<Role> participants, {
    VoiceLink? voice,
    bool updateVoice = false,
    bool? conference,
    Set<String>? categories,
  }) {
    if (actor != Role.development) throw const OptimaError('noAccess');
    final details = _roomDetails(name, participants);
    return _write((draft) {
      final room = _editableRoom(draft, actor, roomId);
      room.addAll(details);
      if (categories != null)
        room['categories'] = _chatCategoryIds(draft, categories);
      _unlinkSupplyChats(draft, roomId, participants);
      if (updateVoice) room['voice'] = voice?.toJson();
      if (conference == true) room['conferenceId'] ??= _newConferenceId();
      if (conference == false) room.remove('conferenceId');
    });
  }

  static String _newConferenceId() {
    final random = Random.secure();
    return List<String>.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<List<ChatAttachment>> deleteRoom(Role actor, int roomId) async {
    var removed = <ChatAttachment>[];
    await _write((draft) {
      final room = _editableRoom(draft, actor, roomId);
      (draft['rooms'] as List).remove(room);
      _unlinkSupplyChats(draft, roomId, const {});
      final history =
          (draft['messages'] as Json).remove('$roomId') as List? ?? const [];
      for (final cursors in (draft['read'] as Json).values.whereType<Json>()) {
        cursors.remove('$roomId');
      }
      removed = _unreferenced(draft, history.cast<Json>().expand(_attachments));
    });
    return removed;
  }

  static Json _editableRoom(Json draft, Role actor, int roomId) {
    if (actor != Role.development) throw const OptimaError('noAccess');
    final room = (draft['rooms'] as List)
        .cast<Json>()
        .where((entry) => entry['id'] == roomId)
        .firstOrNull;
    if (room == null) throw const OptimaError('chatUnavailable');
    if (room['createdBy'] != actor.name) throw const OptimaError('noAccess');
    return room;
  }

  static Json _roomDetails(String name, Set<Role> participants) {
    final title = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (title.isEmpty || title.length > 70) {
      throw const OptimaError('invalidTitle');
    }
    if (!activeRoles.any(participants.contains)) {
      throw const OptimaError('chooseParticipants');
    }
    return {
      'name': title,
      'participants': [
        for (final role in activeRoles)
          if (participants.contains(role)) role.name,
      ],
    };
  }

  static int _nextId(Json draft) {
    final next = (draft['seq'] as int) + 1;
    draft['seq'] = next;
    return next;
  }

  List<ChatMessage> messages(Role role, int roomId) {
    roomFor(role, roomId);
    final entries = _state['messages']['$roomId'] as List? ?? const [];
    return entries
        .cast<Json>()
        .map(ChatMessage.fromJson)
        .where(
          (message) =>
              message.taskEvent?.visibleTo(role, message.author) != false,
        )
        .toList();
  }

  Future<void> send(
    Role actor,
    int roomId,
    String text, {
    List<ChatAttachment> attachments = const [],
  }) {
    final body = _messageBody(text, allowEmpty: attachments.isNotEmpty);
    final files = attachments.map((attachment) => attachment.toJson()).toList();
    return _write((draft) {
      roomFor(actor, roomId);
      final list = (draft['messages']['$roomId'] ??= <dynamic>[]) as List;
      list.add({
        'id': _nextId(draft),
        'by': actor.name,
        'body': body,
        'sentAt': DateTime.now().millisecondsSinceEpoch,
        if (files.isNotEmpty) 'attachments': files,
      });
    });
  }

  Future<List<ChatAttachment>> editMessage(
    Role actor,
    int roomId,
    int messageId,
    String text, {
    List<ChatAttachment>? attachments,
  }) async {
    final files = attachments
        ?.map((attachment) => attachment.toJson())
        .toList();
    var removed = <ChatAttachment>[];
    await _write((draft) {
      roomFor(actor, roomId);
      final entries = draft['messages']['$roomId'] as List? ?? const [];
      final message = entries
          .cast<Json>()
          .where((entry) => entry['id'] == messageId)
          .firstOrNull;
      if (message == null ||
          message['by'] != actor.name ||
          message['task'] != null ||
          message['taskEvent'] != null) {
        throw const OptimaError('noAccess');
      }
      final oldFiles = _attachments(message).toList();
      final body = _messageBody(
        text,
        allowEmpty:
            oldFiles.isNotEmpty ||
            (files?.isNotEmpty ?? false) ||
            message['body'] == '',
      );
      final changedFiles =
          files != null &&
          jsonEncode(files) != jsonEncode(message['attachments'] ?? const []);
      if (message['body'] == body && !changedFiles) return;
      message['body'] = body;
      message['editedAt'] = DateTime.now().millisecondsSinceEpoch;
      if (changedFiles) {
        message['attachments'] = files;
        removed = _unreferenced(draft, oldFiles);
      }
    });
    return removed;
  }

  static Iterable<ChatAttachment> _attachments(Json message) =>
      ((message['attachments'] as List?) ?? const [])
          .map(ChatAttachment.parse)
          .whereType<ChatAttachment>();

  static List<ChatAttachment> _unreferenced(
    Json draft,
    Iterable<ChatAttachment> candidates,
  ) {
    final byKey = {for (final item in candidates) item.storageKey: item};
    if (byKey.isEmpty) return [];
    for (final file in _databaseAttachmentRecords(draft)) {
      byKey.remove(file['storageKey']);
    }
    return byKey.values.toList();
  }

  static String _messageBody(String text, {required bool allowEmpty}) {
    final body = text.trim();
    if ((!allowEmpty && body.isEmpty) || body.length > 2000) {
      throw const OptimaError('invalidMessage');
    }
    return body;
  }

  int _cursor(Role role, int roomId) =>
      _state['read'][role.name]?['$roomId'] as int? ?? 0;

  Iterable<ChatMessage> _unread(Role role, int roomId) =>
      messages(role, roomId).where(
        (message) =>
            (message.author != role ||
                message.taskEvent?.recipients?.contains(role) == true) &&
            message.id > _cursor(role, roomId),
      );

  int unread(Role role, int roomId) => _unread(role, roomId).length;

  ({int count, int last, String? roomName, ChatMessage? message}) incoming(
    Role role,
  ) {
    var count = 0;
    ChatMessage? newest;
    String? roomName;
    for (final room in roomsFor(role)) {
      for (final message in _unread(role, room.id)) {
        count++;
        if (newest == null || message.id > newest.id) {
          newest = message;
          roomName = room.name;
        }
      }
    }
    return (
      count: count,
      last: newest?.id ?? 0,
      roomName: roomName,
      message: newest,
    );
  }

  Future<void> open(Role role, int roomId) async {
    final latest = messages(role, roomId).lastOrNull?.id ?? 0;
    if (latest <= _cursor(role, roomId)) return;
    await _write((draft) {
      final read = (draft['read'][role.name] ??= <String, dynamic>{}) as Json;
      final current = read['$roomId'] as int? ?? 0;
      if (latest > current) read['$roomId'] = latest;
    });
  }

  int notified(Role role) => _state['notified'][role.name] as int? ?? 0;

  Future<void> markNotified(Role role, int id) => _write((draft) {
    if (id <= (draft['seq'] as int) &&
        id > (draft['notified'][role.name] as int? ?? 0)) {
      draft['notified'][role.name] = id;
    }
  });
}
