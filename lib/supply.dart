part of 'model.dart';

class SupplyBranch {
  const SupplyBranch({
    required this.id,
    required this.name,
    required this.address,
    required this.city,
    required this.contact,
    required this.phone,
    required this.role,
    this.chatId,
  });

  factory SupplyBranch.fromJson(Json data) => SupplyBranch(
    id: data['id'] as int,
    name: data['name'] as String,
    address: data['address'] as String,
    city: data['city'] as String,
    contact: data['contact'] as String,
    phone: data['phone'] as String,
    role: parseRole(data['role'])!,
    chatId: data['chatId'] as int?,
  );

  final int id;
  final String name;
  final String address;
  final String city;
  final String contact;
  final String phone;
  final Role role;
  final int? chatId;
}

extension OptimaSupply on OptimaStore {
  List<SupplyBranch> supplyBranches(Role actor) =>
      _supplyBranchRows(_state, actor).map(SupplyBranch.fromJson).toList();

  List<ChatRoom> supplyChats(Role actor, Role supplier) {
    if (actor != Role.development || !supplyRoles.contains(supplier)) return [];
    return _rooms
        .where((room) => _isSupplyChat(room.participants, supplier))
        .toList();
  }

  Future<void> saveSupplyBranch(
    Role actor, {
    int? branchId,
    required String name,
    required String address,
    required String city,
    required String contact,
    required String phone,
    required Role supplier,
    required String chatTitle,
    int? existingChat,
  }) {
    if (actor != Role.development) throw const OptimaError('noAccess');
    final values = {
      'name': name.trim(),
      'address': address.trim(),
      'city': city.trim(),
      'contact': contact.trim(),
      'phone': phone.trim(),
      'role': supplier.name,
    };
    if (!_validSupplyBranch(values)) throw const OptimaError('invalidBranch');
    return _write((draft) {
      final branches = (draft['branches'] as List).cast<Json>();
      final branch = branchId == null
          ? null
          : branches.where((item) => item['id'] == branchId).firstOrNull;
      if (branchId != null && branch == null)
        throw const OptimaError('invalidBranch');
      final chatId =
          existingChat ?? _createSupplyChat(draft, supplier, chatTitle);
      if (!_supplyChatMatches(draft, chatId, supplier))
        throw const OptimaError('chatUnavailable');
      late final int savedBranchId;
      if (branch == null) {
        savedBranchId = OptimaStore._nextId(draft);
        branches.add({'id': savedBranchId, ...values, 'chatId': chatId});
      } else {
        savedBranchId = branchId!;
        branch.addAll({...values, 'chatId': chatId});
      }
      _attachPendingSupplySchedules(
        draft,
        savedBranchId,
        values['name'] as String,
      );
    });
  }

  Future<void> reorderSupplyBranches(Role actor, List<int> branchIds) {
    if (actor != Role.development) throw const OptimaError('noAccess');
    return _write((draft) {
      final branches = (draft['branches'] as List).cast<Json>();
      final byId = {for (final branch in branches) branch['id'] as int: branch};
      final selected = branchIds.toSet();
      if (branchIds.length != branches.length ||
          selected.length != branchIds.length ||
          !selected.containsAll(byId.keys)) {
        throw const OptimaError('invalidBranch');
      }
      draft['branches'] = [for (final id in branchIds.reversed) byId[id]!];
    });
  }

  Future<int> ensureSupplyChat(Role actor, int branchId, String title) async {
    if (actor != Role.development) throw const OptimaError('noAccess');
    late int result;
    await _write((draft) {
      final branch = (draft['branches'] as List)
          .cast<Json>()
          .where((item) => item['id'] == branchId)
          .firstOrNull;
      if (branch == null) throw const OptimaError('invalidBranch');
      final supplier = parseRole(branch['role'])!;
      final current = branch['chatId'];
      result = current is int && _supplyChatMatches(draft, current, supplier)
          ? current
          : _createSupplyChat(draft, supplier, title);
      branch['chatId'] = result;
    });
    return result;
  }
}

Iterable<Json> _supplyBranchRows(Json state, Role actor) {
  final branches = (state['branches'] as List).reversed.cast<Json>();
  if (actor == Role.development) return branches;
  if (!supplyRoles.contains(actor)) return const <Json>[];
  return branches.where((row) => row['role'] == actor.name).take(1);
}

void _checkSupplyWorkspaceAccess(Role actor) {
  if (actor != Role.development && !supplyRoles.contains(actor)) {
    throw const OptimaError('noAccess');
  }
}

void _checkSupplyBranchAccess(Json state, Role actor, int? branchId) {
  _checkSupplyWorkspaceAccess(actor);
  if (actor != Role.development &&
      !_supplyBranchRows(state, actor).any((row) => row['id'] == branchId)) {
    throw const OptimaError('noAccess');
  }
}

bool _validSupplyBranch(Json branch) =>
    _validText(branch['name'], 50) &&
    _validText(branch['address'], 160) &&
    _validText(branch['city'], 70) &&
    _validText(branch['contact'], 70) &&
    _validText(branch['phone'], 32) &&
    RegExp(r'^[+0-9(). -]+$').hasMatch(branch['phone'] as String) &&
    RegExp(r'[0-9]').hasMatch(branch['phone'] as String) &&
    supplyRoles.contains(parseRole(branch['role']));

bool _isSupplyChat(Set<Role> participants, Role supplier) =>
    participants.length == 2 &&
    participants.contains(Role.development) &&
    participants.contains(supplier);

bool _supplyChatMatches(Json draft, int chatId, Role supplier) =>
    (draft['rooms'] as List).cast<Json>().any(
      (room) =>
          room['id'] == chatId &&
          _isSupplyChat(ChatRoom.fromJson(room).participants, supplier),
    );

int _createSupplyChat(Json draft, Role supplier, String title) {
  final id = OptimaStore._nextId(draft);
  (draft['rooms'] as List).add({
    'id': id,
    'createdBy': Role.development.name,
    ...OptimaStore._roomDetails(title, {Role.development, supplier}),
  });
  return id;
}

void _unlinkSupplyChats(Json draft, int chatId, Set<Role> participants) {
  for (final branch in (draft['branches'] as List).cast<Json>()) {
    if (branch['chatId'] == chatId &&
        !_isSupplyChat(participants, parseRole(branch['role'])!)) {
      branch['chatId'] = null;
    }
  }
}
