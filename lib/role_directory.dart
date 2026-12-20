part of 'model.dart';

class RoleDirectoryEntry {
  const RoleDirectoryEntry({
    required this.id,
    this.parent,
    this.name = '',
    this.labelKey,
    this.role,
  });

  factory RoleDirectoryEntry.fromJson(Json data) => RoleDirectoryEntry(
    id: data['id'] as String,
    parent: data['parent'] as String?,
    name: data['name'] as String? ?? '',
    labelKey: data['labelKey'] as String?,
    role: parseRole(data['role']),
  );

  final String id;
  final String? parent;
  final String name;
  final String? labelKey;
  final Role? role;
  bool get isCategory => role == null;
}

List<Json> _defaultRoleDirectory() {
  Json category(String key, [String? parent]) => {
    'id': 'category-$key',
    'parent': parent,
    'labelKey': key,
  };
  Json role(Role account, String categoryKey) => {
    'id': account.name,
    'parent': 'category-$categoryKey',
    'role': account.name,
  };
  return [
    category('management'),
    category('supplyGroup', 'category-management'),
    for (final account in supplyRoles) role(account, 'supplyGroup'),
    role(Role.logistics, 'management'),
    role(Role.development, 'management'),
    category('personnel'),
    category('drivers', 'category-personnel'),
    for (final account in driverRoles) role(account, 'drivers'),
    category('loaders', 'category-personnel'),
    for (final account in loaderRoles) role(account, 'loaders'),
  ];
}

extension OptimaRoleDirectory on OptimaStore {
  List<RoleDirectoryEntry> get roleDirectory =>
      _directoryRecords(_state)
          .map(RoleDirectoryEntry.fromJson)
          .toList(growable: false);

  String customRoleTitle(Role role) =>
      _directoryRecords(_state)
              .where((entry) => entry['id'] == role.name)
              .firstOrNull?['name']
          as String? ??
      '';

  Future<int> openDirectoryChat(
    Role actor,
    Role participant,
    String title,
  ) async {
    _checkRoleAdministration(actor);
    if (participant == actor || !activeRoles.contains(participant)) {
      throw const OptimaError('noAccess');
    }
    final participants = {actor, participant};
    final details = OptimaStore._roomDetails(title, participants);
    late int chatId;
    await _write((draft) {
      final rooms = (draft['rooms'] as List).cast<Json>();
      final existing = rooms.where((record) {
        final room = ChatRoom.fromJson(record);
        return room.conferenceId == null &&
            room.participants.length == 2 &&
            room.participants.containsAll(participants);
      }).lastOrNull;
      if (existing != null) {
        chatId = existing['id'] as int;
        return;
      }
      chatId = OptimaStore._nextId(draft);
      rooms.add({'id': chatId, 'createdBy': actor.name, ...details});
    });
    return chatId;
  }

  Future<void> saveRoleCategory(
    Role actor, {
    String? id,
    required String name,
    required String? parent,
  }) {
    _checkRoleAdministration(actor);
    final label = name.trim();
    if (!_validText(label, 70)) throw const OptimaError('invalidDirectoryName');
    return _write((draft) {
      final entries = _directoryRecords(draft);
      if (id == null) {
        _checkDirectoryParent(entries, parent, null);
        entries.add({
          'id': 'category-${OptimaStore._newConferenceId()}',
          'name': label,
          'parent': parent,
        });
      } else {
        final entry = _directoryEntry(entries, id);
        if (entry['role'] != null)
          throw const OptimaError('invalidDirectoryName');
        _checkDirectoryParent(entries, parent, id);
        entry['name'] = label;
        _changeDirectoryParent(entries, entry, parent);
      }
    });
  }

  Future<void> saveDirectoryRole(
    Role actor,
    Role role, {
    required String title,
    required String name,
    required String phone,
    required String? parent,
    required bool updatePhoto,
    required Uint8List? photo,
    String? login,
    String? password,
    String? whatsapp,
  }) async {
    _checkRoleAdministration(actor);
    if (!activeRoles.contains(role)) throw const OptimaError('noAccess');
    final job = title.trim();
    final person = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    final contact = phone.trim();
    final accountId = login == null ? null : normalizeLoginId(login);
    final contactLink = whatsapp?.trim();
    final whatsappUri = contactLink == null || contactLink.isEmpty
        ? null
        : whatsappContactUri(contactLink);
    if (!_validText(job, 70, allowEmpty: true))
      throw const OptimaError('invalidDirectoryName');
    if (!_validText(person, 70, allowEmpty: true))
      throw const OptimaError('invalidName');
    if (!_validOptionalProfilePhone(contact))
      throw const OptimaError('invalidDirectoryPhone');
    if (login != null && accountId == null)
      throw const OptimaError('invalidAccountLogin');
    if (contactLink != null && contactLink.isNotEmpty && whatsappUri == null)
      throw const OptimaError('invalidWhatsAppLink');
    if (accountId != null &&
        activeRoles.any(
          (other) => other != role && loginFor(other) == accountId,
        )) {
      throw const OptimaError('accountLoginInUse');
    }
    if (updatePhoto &&
        photo != null &&
        (photo.isEmpty || photo.length > 220 * 1024)) {
      throw const OptimaError('invalidPhoto');
    }
    final verifier = password == null || password.isEmpty
        ? null
        : await _PasswordVerifier.create(password);
    await _write((draft) {
      final entries = _directoryRecords(draft);
      final entry = _directoryEntry(entries, role.name);
      _checkDirectoryParent(entries, parent, null);
      entry['name'] = job;
      _changeDirectoryParent(entries, entry, parent);
      final profile = _profileDraft(draft, role);
      profile['name'] = person;
      profile['phone'] = contact;
      if (contactLink != null)
        profile['whatsapp'] = whatsappUri?.toString() ?? '';
      if (updatePhoto)
        profile['photo'] = photo == null ? null : base64Encode(photo);
      _updateAccount(draft, role, accountId, verifier);
    });
  }

  Future<void> moveDirectoryEntry(Role actor, String id, int offset) {
    _checkRoleAdministration(actor);
    return _write((draft) {
      final entries = _directoryRecords(draft);
      final entry = _directoryEntry(entries, id);
      final siblings = entries
          .where((record) => record['parent'] == entry['parent'])
          .toList();
      final original = siblings.indexOf(entry);
      final target = original + offset;
      if ((offset != -1 && offset != 1) ||
          target < 0 ||
          target >= siblings.length)
        return;
      final originIndex = entries.indexOf(entry);
      final destinationIndex = entries.indexOf(siblings[target]);
      entries[originIndex] = siblings[target];
      entries[destinationIndex] = entry;
    });
  }

  Future<void> deleteRoleCategory(Role actor, String id) {
    _checkRoleAdministration(actor);
    return _write((draft) {
      final entries = _directoryRecords(draft);
      final entry = _directoryEntry(entries, id);
      if (entry['role'] != null ||
          entries.any((child) => child['parent'] == id)) {
        throw const OptimaError('categoryNotEmpty');
      }
      entries.remove(entry);
      for (final room in (draft['rooms'] as List).cast<Json>()) {
        final categories = room['categories'];
        if (categories is List) categories.remove(id);
      }
    });
  }
}

List<Json> _directoryRecords(Json data) =>
    (data['roleDirectory'] as List).cast<Json>();

List<String> _chatCategoryIds(Json data, Set<String> categories) => [
  for (final record in _directoryRecords(data))
    if (record['role'] == null && categories.contains(record['id']))
      record['id'] as String,
];

bool _validChatCategories(Json data, Object? value) {
  if (value == null) return true;
  if (value is! List || value.any((item) => item is! String)) return false;
  return _chatCategoryIds(data, value.cast<String>().toSet()).length ==
      value.length;
}

void _checkRoleAdministration(Role actor) {
  if (actor != Role.development) throw const OptimaError('noAccess');
}

Json _directoryEntry(List<Json> entries, String id) =>
    entries.where((entry) => entry['id'] == id).firstOrNull ??
    (throw const OptimaError('invalidDirectoryParent'));

void _changeDirectoryParent(List<Json> entries, Json entry, String? parent) {
  if (entry['parent'] == parent) return;
  entry['parent'] = parent;
  entries.remove(entry);
  entries.add(entry);
}

void _checkDirectoryParent(
  List<Json> entries,
  String? parent,
  String? current,
) {
  final byId = {for (final entry in entries) entry['id'] as String: entry};
  while (parent != null) {
    final item = byId[parent];
    if (item == null || item['role'] != null || parent == current) {
      throw const OptimaError('invalidDirectoryParent');
    }
    parent = item['parent'] as String?;
  }
}

bool _validRoleDirectory(Object? value) {
  if (value is! List) return false;
  final entries = <Json>[];
  final ids = <String>{};
  final accounts = <Role>{};
  for (final entry in value) {
    if (entry is! Json) return false;
    final id = entry['id'];
    final name = entry['name'];
    final role = entry['role'];
    if (id is! String ||
        !ids.add(id) ||
        (entry['parent'] != null && entry['parent'] is! String) ||
        (name != null && !_validText(name, 70, allowEmpty: role != null)))
      return false;
    if (role == null) {
      const keys = [
        'management',
        'supplyGroup',
        'personnel',
        'drivers',
        'loaders',
      ];
      if (!RegExp(r'^category-[a-zA-Z0-9-]+$').hasMatch(id) ||
          (entry['labelKey'] != null && !keys.contains(entry['labelKey'])) ||
          (name == null && !keys.contains(entry['labelKey'])))
        return false;
    } else {
      final account = parseRole(role);
      if (account == null ||
          !activeRoles.contains(account) ||
          id != account.name ||
          entry['labelKey'] != null ||
          !accounts.add(account))
        return false;
    }
    entries.add(entry);
  }
  if (accounts.length != activeRoles.length) return false;
  final byId = {for (final entry in entries) entry['id'] as String: entry};
  final checked = <String>{};
  for (final entry in entries) {
    final path = <String>{entry['id'] as String};
    var parent = entry['parent'] as String?;
    while (parent != null && !checked.contains(parent)) {
      final category = byId[parent];
      if (category == null || category['role'] != null || !path.add(parent))
        return false;
      parent = category['parent'] as String?;
    }
    if (parent != null && byId[parent]?['role'] != null) return false;
    checked.addAll(path);
  }
  return true;
}

bool _validOptionalProfilePhone(Object? value) =>
    value is String &&
    value.length <= 32 &&
    (value.isEmpty ||
        (RegExp(r'^[+0-9(). -]+$').hasMatch(value) &&
            RegExp(r'[0-9]').hasMatch(value)));
