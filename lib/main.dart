import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'model.dart';
import 'platform.dart';
import 'role_directory_page.dart';
import 'strings.dart';
import 'workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const device = OptimaPlatform();
  final store = OptimaStore(device.save);
  var loadFailed = false;
  try {
    store.load(await device.read());
    if (await store.finishLegacyChatReset(device.attachmentDirectory)) {
      await device.clearNotifications();
    }
  } on PlatformException {
    loadFailed = true;
  } on FileSystemException {
    loadFailed = true;
  } on OptimaError {
    loadFailed = true;
  }
  runApp(OptimaApp(store: store, device: device, loadFailed: loadFailed));
}

class OptimaApp extends StatefulWidget {
  const OptimaApp({
    required this.store,
    required this.device,
    this.loadFailed = false,
    super.key,
  });

  final OptimaStore store;
  final OptimaPlatform device;
  final bool loadFailed;

  @override
  State<OptimaApp> createState() => _OptimaAppState();
}

class _OptimaAppState extends State<OptimaApp> {
  late Role? _role = widget.store.remembered;
  late StreamSubscription<void> _stockUpdates;
  (String, String)? _stockReminder;

  @override
  void initState() {
    super.initState();
    _watchStock();
  }

  @override
  void didUpdateWidget(covariant OptimaApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store || oldWidget.device != widget.device) {
      unawaited(_stockUpdates.cancel());
      _stockReminder = null;
      _watchStock();
    }
  }

  void _watchStock() {
    _stockUpdates = widget.store.changes.listen(
      (_) => unawaited(_syncStockReminder()),
    );
    unawaited(_syncStockReminder());
  }

  Future<void> _syncStockReminder() async {
    final role = _role;
    final store = widget.store;
    final shortages = role == null
        ? <SupplyStockShortage>[]
        : store.lowSupplyStock(role);
    final language = store.language;
    final title = shortages.isEmpty ? '' : translate(language, 'stockLowTitle');
    final message = [
      for (final item in shortages.take(8))
        '${role == Role.development ? '${item.branchName} · ' : ''}${item.productName} · ${item.quantity.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '').replaceFirst('.', language == 'en' ? '.' : ',')} ${item.unit}',
      if (shortages.length > 8)
        translate(language, 'stockLowMore', {'count': shortages.length - 8}),
    ].join('\n');
    final state = (title, message);
    if (_stockReminder == state) return;
    _stockReminder = state;
    try {
      await widget.device.syncStockReminder(title: title, message: message);
    } on MissingPluginException {
      // The list is also available on platforms without native reminders.
    } on PlatformException {
      if (_stockReminder == state) _stockReminder = null;
    }
  }

  @override
  void dispose() {
    unawaited(_stockUpdates.cancel());
    super.dispose();
  }

  Future<void> _signIn(Role role, bool remember) async {
    await widget.store.remember(remember ? role : null);
    if (mounted) {
      setState(() => _role = role);
      await _syncStockReminder();
    }
  }

  Future<void> _signOut() async {
    await widget.store.remember(null);
    if (mounted) {
      setState(() => _role = null);
      await _syncStockReminder();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final role = _role;
    final scale = switch (store.interfaceScale) {
      'compact' => 0.88,
      'small' => 0.94,
      'large' => 1.06,
      _ => 1.0,
    };
    return MaterialApp(
      onGenerateTitle: (_) => translate(store.language, 'brand'),
      debugShowCheckedModeBanner: false,
      locale: Locale(store.language),
      supportedLocales: const [Locale('ru'), Locale('kk'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _theme(Brightness.light, scale),
      darkTheme: _theme(Brightness.dark, scale),
      builder: (context, child) {
        if (scale == 1) return child!;
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: OptimaTextScaler(media.textScaler, scale),
          ),
          child: child!,
        );
      },
      themeMode: switch (store.theme) {
        'dark' => ThemeMode.dark,
        'light' => ThemeMode.light,
        _ => ThemeMode.system,
      },
      home: role == null
          ? _SignIn(
              store: store,
              onSignIn: _signIn,
              loadFailed: widget.loadFailed,
            )
          : OptimaWorkspace(
              key: ValueKey(role),
              role: role,
              store: store,
              device: widget.device,
              updateAppearance: () => setState(() {}),
              onSignOut: _signOut,
            ),
    );
  }
}

ThemeData _theme(Brightness brightness, double scale) {
  final layout = OptimaLayout(scale);
  final dark = brightness == Brightness.dark;
  final accent = dark ? const Color(0xff74e7ca) : const Color(0xff007557);
  final surface = dark ? const Color(0xff121c29) : Colors.white;
  final raised = dark ? const Color(0xff182535) : const Color(0xfff2f7fb);
  final text = dark ? const Color(0xffeaf2fb) : const Color(0xff192838);
  final muted = dark ? const Color(0xffa1b4c9) : const Color(0xff53687c);
  final line = dark ? const Color(0xff27374b) : const Color(0xffcedae5);
  final chrome = dark ? const Color(0xff102c2e) : const Color(0xffd9f0e7);
  final overlay = dark ? const Color(0xff192535) : const Color(0xfff7f9fb);
  final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: brightness)
      .copyWith(
        primary: accent,
        onPrimary: dark ? const Color(0xff0d281f) : Colors.white,
        primaryContainer: dark
            ? const Color(0xff194339)
            : const Color(0xffc4f3e3),
        onPrimaryContainer: dark ? accent : const Color(0xff004c38),
        surface: surface,
        onSurface: text,
        onSurfaceVariant: muted,
        surfaceContainer: overlay,
        surfaceContainerHighest: raised,
        outlineVariant: line,
      );
  return ThemeData(
    colorScheme: scheme,
    extensions: [layout],
    visualDensity: VisualDensity(
      horizontal: -2,
      vertical: -2.5 + (scale - 1) * 8,
    ),
    scaffoldBackgroundColor: dark
        ? const Color(0xff0b1018)
        : const Color(0xffedf3f7),
    dividerColor: line,
    appBarTheme: AppBarTheme(
      toolbarHeight: layout.size(52),
      backgroundColor: surface,
      foregroundColor: text,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: text,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: chrome,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      height: layout.size(62),
      iconTheme: WidgetStatePropertyAll(IconThemeData(size: layout.size(22))),
      elevation: 0,
    ),
    drawerTheme: const DrawerThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadiusDirectional.only(
          topEnd: Radius.circular(22),
          bottomEnd: Radius.circular(22),
        ),
      ),
    ).copyWith(backgroundColor: chrome, surfaceTintColor: Colors.transparent),
    dialogTheme: DialogThemeData(
      backgroundColor: overlay,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
      constraints: const BoxConstraints(minWidth: 480, maxWidth: 560),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: line, width: 0.7),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: overlay,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: line, width: 0.7),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: overlay,
      modalBackgroundColor: overlay,
      surfaceTintColor: Colors.transparent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: raised,
      isDense: true,
      visualDensity: VisualDensity.standard,
      constraints: BoxConstraints(minHeight: layout.inputHeight),
      contentPadding: layout.inputPadding(),
      prefixIconConstraints: layout.inputIconConstraints,
      suffixIconConstraints: layout.inputIconConstraints,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: line),
      ),
    ),
  );
}

class _SignIn extends StatefulWidget {
  const _SignIn({
    required this.store,
    required this.onSignIn,
    required this.loadFailed,
  });

  final OptimaStore store;
  final bool loadFailed;
  final Future<void> Function(Role, bool) onSignIn;

  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _login = TextEditingController();
  final _password = TextEditingController();
  Role? _selected;
  bool _remember = false;
  bool _busy = false;
  String? _error;

  String _t(String key) => translate(widget.store.language, key);

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final login = _login.text;
    final password = _password.text;
    final selected = _selected;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final role = await widget.store.authenticate(
        login,
        password,
        selected: selected,
      );
      if (!mounted) return;
      if (role == null) {
        setState(() => _error = 'invalidLogin');
        return;
      }
      FocusScope.of(context).unfocus();
      TextInput.finishAutofillContext(shouldSave: false);
      await widget.onSignIn(role, _remember);
    } on PlatformException {
      if (mounted) setState(() => _error = 'saveFailed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select(Role role) {
    _login.text = widget.store.loginFor(role);
    _password.clear();
    setState(() {
      _selected = role;
      _error = null;
    });
    _scaffold.currentState?.closeDrawer();
  }

  Widget _roleOption(Role role, {double indent = 46}) => ListTile(
    key: ValueKey('demo-${role.name}'),
    contentPadding: EdgeInsetsDirectional.only(start: indent, end: 14),
    title: Text(roleTitle(widget.store, role, short: true)),
    selected: _selected == role,
    onTap: _busy ? null : () => _select(role),
  );

  List<Widget> _drawerEntries(
    RoleDirectoryTree tree,
    String? parent,
    int depth,
  ) {
    final indent = 16.0 + 14 * depth.clamp(0, 5);
    return [
      for (final entry in tree.childrenOf(parent))
        if (entry.role case final Role role)
          _roleOption(role, indent: indent)
        else
          ExpansionTile(
            key: PageStorageKey(entry.id),
            tilePadding: EdgeInsetsDirectional.only(start: indent, end: 14),
            title: Text(directoryLabel(widget.store, entry)),
            children: _drawerEntries(tree, entry.id, depth + 1),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _error ?? (widget.loadFailed ? 'saveFailed' : null);
    return Scaffold(
      key: _scaffold,
      appBar: AppBar(
        leading: IconButton(
          tooltip: _t('chooseRole'),
          onPressed: _busy ? null : () => _scaffold.currentState?.openDrawer(),
          icon: const Icon(Icons.menu_rounded),
        ),
      ),
      drawer: Drawer(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
                child: Text(
                  _t('chooseRole'),
                  style: theme.textTheme.titleLarge,
                ),
              ),
              ..._drawerEntries(
                RoleDirectoryTree(widget.store.roleDirectory),
                null,
                0,
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 44),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 392),
              child: AutofillGroup(
                onDisposeAction: AutofillContextAction.cancel,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _t('loginBrand'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 26),
                    TextField(
                      key: const Key('login'),
                      controller: _login,
                      enabled: !_busy,
                      autofillHints: const [AutofillHints.username],
                      autocorrect: false,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(labelText: _t('login')),
                      onChanged: (_) {
                        if (_selected != null || _error != null) {
                          setState(() {
                            _selected = null;
                            _error = null;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('password'),
                      controller: _password,
                      enabled: !_busy,
                      obscureText: true,
                      autofillHints: const [AutofillHints.password],
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(labelText: _t('password')),
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      onSubmitted: (_) => _submit(),
                    ),
                    CheckboxListTile(
                      title: Text(_t('remember')),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _remember,
                      onChanged: _busy
                          ? null
                          : (value) =>
                                setState(() => _remember = value ?? false),
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 11),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _t(error),
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ),
                      ),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: Text(_t('signIn')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
