import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'platform.dart';
import 'strings.dart';

String roleTitle(OptimaStore store, Role role, {bool short = false}) {
  final title = store.customRoleTitle(role);
  return title.isNotEmpty
      ? title
      : translate(store.language, short ? role.branch ?? role.name : role.name);
}

String directoryLabel(OptimaStore store, RoleDirectoryEntry entry) {
  final role = entry.role;
  return role != null
      ? roleTitle(store, role)
      : entry.name.isNotEmpty
      ? entry.name
      : translate(store.language, entry.labelKey!);
}

class RoleDirectoryTree {
  RoleDirectoryTree(List<RoleDirectoryEntry> entries) {
    for (final entry in entries) {
      _entries[entry.id] = entry;
      (_children[entry.parent] ??= []).add(entry);
    }
  }

  final _entries = <String, RoleDirectoryEntry>{};
  final _children = <String?, List<RoleDirectoryEntry>>{};

  List<RoleDirectoryEntry> childrenOf(String? parent) =>
      _children[parent] ?? const [];

  RoleDirectoryEntry? entry(String? id) => id == null ? null : _entries[id];

  RoleDirectoryEntry? categoryOf(Role role) =>
      entry(_entries[role.name]?.parent);

  Set<Role> rolesIn(String category) => {
    for (final record in ordered)
      if (record.role != null && within(record.id, category)) record.role!,
  };

  Iterable<RoleDirectoryEntry> get ordered sync* {
    final pending = childrenOf(null).reversed.toList();
    while (pending.isNotEmpty) {
      final entry = pending.removeLast();
      yield entry;
      pending.addAll(childrenOf(entry.id).reversed);
    }
  }

  bool within(String id, String? ancestor) {
    for (String? next = id; next != null; next = _entries[next]?.parent) {
      if (next == ancestor) return true;
    }
    return false;
  }

  String path(OptimaStore store, RoleDirectoryEntry entry) {
    final labels = [directoryLabel(store, entry)];
    for (var next = entry.parent; next != null; next = _entries[next]?.parent) {
      labels.add(directoryLabel(store, _entries[next]!));
    }
    return labels.reversed.join(' › ');
  }
}

class UserAvatar extends StatelessWidget {
  const UserAvatar({
    required this.title,
    this.photo,
    this.picked,
    this.radius = 20,
    super.key,
  });
  final String title;
  final String? photo;
  final Uint8List? picked;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bytes = picked ?? (photo == null ? null : base64Decode(photo!));
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.primaryContainer,
      foregroundColor: colors.onPrimaryContainer,
      foregroundImage: bytes == null ? null : MemoryImage(bytes),
      child: bytes == null
          ? Text(
              title.characters.first,
              style: const TextStyle(fontWeight: FontWeight.w700),
            )
          : null,
    );
  }
}

String userDetails(Profile profile, {bool showPhone = false, String? login}) =>
    [
      if (profile.name.isNotEmpty) profile.name,
      if (showPhone && profile.phone.isNotEmpty) profile.phone,
      if (login != null) login,
    ].join('\n');

Future<void> _openWhatsApp(
  BuildContext context,
  OptimaPlatform device,
  String language,
  Uri link,
) async {
  try {
    if (await device.openWhatsApp(link)) return;
  } on PlatformException {
    // Show the same feedback when Android cannot hand off the link.
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(translate(language, 'whatsappUnavailable'))),
    );
  }
}

class UserDirectoryDialog extends StatefulWidget {
  const UserDirectoryDialog({
    required this.store,
    required this.device,
    super.key,
  });
  final OptimaStore store;
  final OptimaPlatform device;

  @override
  State<UserDirectoryDialog> createState() => _UserDirectoryDialogState();
}

class _UserDirectoryDialogState extends State<UserDirectoryDialog> {
  final _search = TextEditingController();
  OptimaStore get store => widget.store;
  String _t(String key) => translate(store.language, key);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tree = RoleDirectoryTree(store.roleDirectory);
    final query = _search.text.trim().toLowerCase();
    final visibleRoles = {
      for (final entry in tree.ordered)
        if (entry.role case final Role role)
          if (roleTitle(store, role).toLowerCase().contains(query) ||
              store.profile(role).name.toLowerCase().contains(query))
            role,
    };
    return AlertDialog(
      contentPadding: const EdgeInsets.all(16),
      title: Text(_t('userDirectory')),
      content: SizedBox(
        width: 400,
        height: MediaQuery.sizeOf(context).height * 0.55,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('chat-user-search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: _t('userDirectorySearch'),
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () => setState(_search.clear),
                        tooltip: _t('clearFilter'),
                        icon: const Icon(Icons.close_rounded, size: 19),
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  if (visibleRoles.isEmpty) Text(_t('userDirectoryNoResults')),
                  for (final entry in tree.ordered)
                    if (visibleRoles.contains(entry.role))
                      _contactTile(context, entry.role!)
                    else if (entry.isCategory &&
                        tree.rolesIn(entry.id).any(visibleRoles.contains))
                      Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 4),
                        child: Text(
                          tree.path(store, entry),
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t('close')),
        ),
      ],
    );
  }

  Widget _contactTile(BuildContext context, Role role) {
    final profile = store.profile(role);
    final title = roleTitle(store, role);
    final details = userDetails(profile, showPhone: true);
    return ListTile(
      key: ValueKey('contact-${role.name}'),
      contentPadding: EdgeInsets.zero,
      leading: UserAvatar(title: title, photo: profile.photo),
      title: Text(title),
      subtitle: details.isEmpty ? null : Text(details),
      trailing: _contactActions(context, role),
      onTap: role == Role.development
          ? null
          : () => Navigator.pop(context, role),
    );
  }

  Widget? _contactActions(BuildContext context, Role role) {
    final whatsapp = store.profile(role).whatsappPhoneLink;
    if (whatsapp == null) {
      return role == Role.development ? null : const Icon(Icons.chevron_right);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: ValueKey('whatsapp-${role.name}'),
          icon: const Icon(Icons.open_in_new),
          tooltip: translate(store.language, 'openWhatsApp'),
          onPressed: () =>
              _openWhatsApp(context, widget.device, store.language, whatsapp),
        ),
        if (role != Role.development) const Icon(Icons.chevron_right),
      ],
    );
  }
}

class RoleDirectoryPage extends StatefulWidget {
  const RoleDirectoryPage({
    required this.store,
    required this.device,
    required this.actor,
    required this.onChanged,
    super.key,
  });
  final OptimaStore store;
  final OptimaPlatform device;
  final Role actor;
  final VoidCallback onChanged;

  @override
  State<RoleDirectoryPage> createState() => _RoleDirectoryPageState();
}

enum _DirectoryAction { edit, whatsApp, up, down, delete }

class _RoleDirectoryPageState extends State<RoleDirectoryPage> {
  bool _busy = false;
  OptimaStore get _store => widget.store;
  String _t(String key) => translate(_store.language, key);

  Future<void> _save(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) widget.onChanged();
    } on OptimaError catch (error) {
      if (mounted) _notice(error.code);
    } on PlatformException {
      if (mounted) _notice('saveFailed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notice(String key) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_t(key))));

  Future<void> _edit(RoleDirectoryEntry? entry) async {
    final draft = await showDialog<_DirectoryDraft>(
      context: context,
      builder: (_) =>
          _DirectoryEditor(store: _store, device: widget.device, entry: entry),
    );
    if (draft == null || !mounted) return;
    final role = entry?.role;
    await _save(
      () => role == null
          ? _store.saveRoleCategory(
              widget.actor,
              id: entry?.id,
              name: draft.title,
              parent: draft.parent,
            )
          : _store.saveDirectoryRole(
              widget.actor,
              role,
              title: draft.title,
              name: draft.name,
              phone: draft.phone,
              parent: draft.parent,
              updatePhoto: draft.updatePhoto,
              photo: draft.photo,
              login: draft.login,
              password: draft.password,
            ),
    );
  }

  Future<void> _delete(RoleDirectoryEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        contentPadding: const EdgeInsets.all(16),
        title: Text(_t('deleteRoleCategory')),
        content: Text(
          translate(_store.language, 'deleteRoleCategoryPrompt', {
            'name': directoryLabel(_store, entry),
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t('delete')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted)
      await _save(() => _store.deleteRoleCategory(widget.actor, entry.id));
  }

  Widget _actions(
    RoleDirectoryTree tree,
    RoleDirectoryEntry entry,
    int index,
    int total,
  ) {
    final role = entry.role;
    final whatsapp = role == null
        ? null
        : _store.profile(role).whatsappPhoneLink;
    return PopupMenuButton<_DirectoryAction>(
      key: ValueKey('directory-actions-${entry.id}'),
      tooltip: _t('directoryActions'),
      enabled: !_busy,
      onSelected: (action) {
        switch (action) {
          case _DirectoryAction.edit:
            _edit(entry);
          case _DirectoryAction.whatsApp:
            if (whatsapp != null) {
              _openWhatsApp(context, widget.device, _store.language, whatsapp);
            }
          case _DirectoryAction.up:
            _save(() => _store.moveDirectoryEntry(widget.actor, entry.id, -1));
          case _DirectoryAction.down:
            _save(() => _store.moveDirectoryEntry(widget.actor, entry.id, 1));
          case _DirectoryAction.delete:
            _delete(entry);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: _DirectoryAction.edit,
          child: Text(
            _t(entry.isCategory ? 'editRoleCategory' : 'editDirectoryRole'),
          ),
        ),
        if (whatsapp != null)
          PopupMenuItem(
            value: _DirectoryAction.whatsApp,
            child: Text(_t('openWhatsApp')),
          ),
        PopupMenuItem(
          value: _DirectoryAction.up,
          enabled: index > 0,
          child: Text(_t('directoryMoveUp')),
        ),
        PopupMenuItem(
          value: _DirectoryAction.down,
          enabled: index + 1 < total,
          child: Text(_t('directoryMoveDown')),
        ),
        if (entry.isCategory && tree.childrenOf(entry.id).isEmpty)
          PopupMenuItem(
            value: _DirectoryAction.delete,
            child: Text(_t('deleteRoleCategory')),
          ),
      ],
    );
  }

  List<Widget> _rows(RoleDirectoryTree tree, String? parent, int depth) {
    final children = tree.childrenOf(parent);
    final indent = 10.0 + 12 * depth.clamp(0, 5);
    return [
      for (final (index, entry) in children.indexed)
        if (entry.role case final Role role)
          ListTile(
            key: ValueKey('directory-role-${role.name}'),
            contentPadding: EdgeInsetsDirectional.only(start: indent, end: 3),
            leading: UserAvatar(
              title: roleTitle(_store, role),
              photo: _store.profile(role).photo,
              radius: 16,
            ),
            title: Text(roleTitle(_store, role)),
            subtitle: Text(
              userDetails(
                _store.profile(role),
                showPhone: true,
                login: _store.loginFor(role),
              ),
            ),
            trailing: _actions(tree, entry, index, children.length),
            onTap: _busy ? null : () => _edit(entry),
          )
        else
          ExpansionTile(
            key: PageStorageKey('directory-${entry.id}'),
            initiallyExpanded: depth == 0,
            tilePadding: EdgeInsetsDirectional.only(start: indent, end: 3),
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              directoryLabel(_store, entry),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            trailing: _actions(tree, entry, index, children.length),
            children: _rows(tree, entry.id, depth + 1),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tree = RoleDirectoryTree(_store.roleDirectory);
    return ListView(
      key: const Key('roles-page'),
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          runSpacing: 8,
          spacing: 12,
          children: [
            Text(
              _t('rolesTab'),
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            FilledButton.icon(
              onPressed: _busy ? null : () => _edit(null),
              icon: const Icon(Icons.create_new_folder_outlined),
              label: Text(_t('newRoleCategory')),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ..._rows(tree, null, 0),
      ],
    );
  }
}

class _DirectoryDraft {
  const _DirectoryDraft(
    this.title,
    this.name,
    this.phone,
    this.parent,
    this.updatePhoto,
    this.photo,
    this.login,
    this.password,
  );
  final String title, name, phone;
  final String? parent;
  final bool updatePhoto;
  final Uint8List? photo;
  final String? login, password;
}

class _DirectoryEditor extends StatefulWidget {
  const _DirectoryEditor({
    required this.store,
    required this.device,
    this.entry,
  });
  final OptimaStore store;
  final OptimaPlatform device;
  final RoleDirectoryEntry? entry;

  @override
  State<_DirectoryEditor> createState() => _DirectoryEditorState();
}

class _DirectoryEditorState extends State<_DirectoryEditor> {
  Role? get _role => widget.entry?.role;
  OptimaStore get _store => widget.store;
  late final _profile = _role == null
      ? const Profile()
      : _store.profile(_role!);
  late final _title = TextEditingController(
    text: _role != null
        ? widget.entry?.name
        : widget.entry == null
        ? ''
        : directoryLabel(_store, widget.entry!),
  );
  late final _name = TextEditingController(text: _profile.name);
  late final _phone = TextEditingController(text: _profile.phone);
  late final _login = TextEditingController(
    text: _role == null ? '' : _store.loginFor(_role!),
  );
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  late String? _parent = widget.entry?.parent;
  bool _photoChanged = false;
  bool _picking = false;
  Uint8List? _photo;
  String? _error;

  String _t(String key) => translate(_store.language, key);

  @override
  void dispose() {
    _title.dispose();
    _name.dispose();
    _phone.dispose();
    _login.dispose();
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    setState(() => _picking = true);
    try {
      final photo = await widget.device.photo();
      if (mounted && photo != null)
        setState(() {
          _photo = photo;
          _photoChanged = true;
          _error = null;
        });
    } on PlatformException {
      if (mounted) setState(() => _error = 'invalidPhoto');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _submit() {
    final title = _title.text.trim();
    final phone = _phone.text.trim();
    final role = _role;
    final login = normalizeLoginId(_login.text);
    final password = _password.text;
    String? error;
    if (role == null && title.isEmpty) {
      error = 'invalidDirectoryName';
    } else if (role != null && login == null) {
      error = 'invalidAccountLogin';
    } else if (role != null &&
        activeRoles.any(
          (other) => other != role && _store.loginFor(other) == login,
        )) {
      error = 'accountLoginInUse';
    } else if (phone.isNotEmpty &&
        (!RegExp(r'^[+0-9(). -]+$').hasMatch(phone) ||
            !RegExp(r'[0-9]').hasMatch(phone))) {
      error = 'invalidDirectoryPhone';
    } else if (password.isNotEmpty && password.trim().isEmpty) {
      error = 'invalidAccountPassword';
    } else if (password.isNotEmpty && password != _confirmation.text) {
      error = 'passwordMismatch';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(
      context,
      _DirectoryDraft(
        title,
        _name.text,
        phone,
        _parent,
        _photoChanged,
        _photo,
        login,
        password.isEmpty ? null : password,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tree = RoleDirectoryTree(_store.roleDirectory);
    final role = _role;
    return AlertDialog(
      contentPadding: const EdgeInsets.all(16),
      title: Text(
        _t(
          role != null
              ? 'editDirectoryRole'
              : widget.entry == null
              ? 'newRoleCategory'
              : 'editRoleCategory',
        ),
      ),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (role != null) ...[
              TextField(
                key: const Key('directory-login'),
                controller: _login,
                maxLength: 64,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: _t('accountLoginId'),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              key: const Key('directory-title'),
              controller: _title,
              maxLength: 70,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: _t(
                  role == null ? 'roleCategoryName' : 'directoryRoleName',
                ),
                hintText: role == null ? null : _t(role.name),
                counterText: '',
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: const Key('directory-parent'),
              initialValue: _parent ?? '',
              isExpanded: true,
              decoration: InputDecoration(
                labelText: _t(
                  role == null ? 'parentRoleCategory' : 'roleCategory',
                ),
              ),
              items: [
                DropdownMenuItem(value: '', child: Text(_t('directoryRoot'))),
                for (final entry in tree.ordered)
                  if (entry.isCategory &&
                      !tree.within(
                        entry.id,
                        role == null ? widget.entry?.id : null,
                      ))
                    DropdownMenuItem(
                      value: entry.id,
                      child: Text(
                        tree.path(_store, entry),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
              ],
              onChanged: (value) => _parent = value == '' ? null : value,
            ),
            if (role != null) ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('directory-person'),
                controller: _name,
                maxLength: 70,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: _t('directoryUserName'),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('directory-phone'),
                controller: _phone,
                maxLength: 32,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: _t('branchPhone'),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('directory-password'),
                controller: _password,
                maxLength: 128,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) => setState(() => _error = null),
                decoration: InputDecoration(
                  labelText: _t('accountNewPassword'),
                  helperText: _t(
                    _store.hasIndividualPassword(role)
                        ? 'accountPasswordSet'
                        : 'accountDemoPassword',
                  ),
                  counterText: '',
                ),
              ),
              if (_password.text.isNotEmpty) ...[
                const SizedBox(height: 10),
                TextField(
                  key: const Key('directory-password-confirm'),
                  controller: _confirmation,
                  maxLength: 128,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: _t('accountConfirmPassword'),
                    counterText: '',
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    UserAvatar(
                      title: roleTitle(_store, role),
                      photo: _photoChanged ? null : _profile.photo,
                      picked: _photo,
                    ),
                    TextButton(
                      onPressed: _picking ? null : _pickPhoto,
                      child: Text(_t('changePhoto')),
                    ),
                    if (_photo != null ||
                        (!_photoChanged && _profile.photo != null))
                      IconButton(
                        tooltip: _t('removePhoto'),
                        onPressed: _picking
                            ? null
                            : () => setState(() {
                                _photo = null;
                                _photoChanged = true;
                              }),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
              ),
            ],
            if (_error case final String error)
              Text(
                _t(error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t('cancel')),
        ),
        FilledButton(
          onPressed: _picking ? null : _submit,
          child: Text(_t(widget.entry == null ? 'create' : 'save')),
        ),
      ],
    );
  }
}
