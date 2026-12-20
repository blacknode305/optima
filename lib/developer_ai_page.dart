import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'local_forge.dart';
import 'strings.dart';

class DeveloperAiPage extends StatefulWidget {
  const DeveloperAiPage({required this.language, super.key});

  final String language;

  @override
  State<DeveloperAiPage> createState() => _DeveloperAiPageState();
}

class _DeveloperAiPageState extends State<DeveloperAiPage> {
  final _prompt = TextEditingController();
  final _messages = <LocalForgeMessage>[];
  LocalForgeConnection? _connection;
  LocalForgeClient? _connecting;
  LocalForgeClient? _generation;
  List<String> _models = const [];
  String? _model;
  String? _error;
  final _partial = StringBuffer();

  String t(String key) => translate(widget.language, key);

  @override
  void dispose() {
    _connecting?.close();
    _generation?.close();
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _configure() async {
    if (_connecting != null || _generation != null) return;
    var address = _connection?.address.toString() ?? '';
    var key = _connection?.apiKey ?? '';
    String? invalid;
    final connection = await showDialog<LocalForgeConnection>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(t('aiConnection')),
          scrollable: true,
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('aiConnectionHint')),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: address,
                  onChanged: (value) => address = value,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: t('aiAddress'),
                    hintText: 'http://192.168.1.10:11434',
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: key,
                  onChanged: (value) => key = value,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(labelText: t('aiKey')),
                ),
                if (invalid case final code?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      t(code),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('cancel')),
            ),
            FilledButton(
              onPressed: () {
                try {
                  Navigator.pop(
                    dialogContext,
                    LocalForgeConnection.parse(address, key),
                  );
                } on LocalForgeError catch (error) {
                  update(() => invalid = error.code);
                }
              },
              child: Text(t('aiConnect')),
            ),
          ],
        ),
      ),
    );
    if (connection == null || !mounted) return;
    await _connect(connection);
  }

  Future<void> _connect(LocalForgeConnection connection) async {
    final client = LocalForgeClient(connection);
    final changed =
        connection.address != _connection?.address ||
        connection.apiKey != _connection?.apiKey;
    setState(() {
      _connection = connection;
      _connecting = client;
      _error = null;
    });
    try {
      final models = await client.models();
      if (!mounted) return;
      setState(() {
        final next = models.contains(_model) ? _model : models.first;
        if (changed || next != _model) _messages.clear();
        _models = models;
        _model = next;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _models = const [];
        _model = null;
        _error = error is LocalForgeError ? error.code : 'aiUnavailable';
      });
    } finally {
      client.close();
      if (mounted) setState(() => _connecting = null);
    }
  }

  Future<void> _send() async {
    final connection = _connection;
    final model = _model;
    final text = _prompt.text.trim();
    if (connection == null ||
        model == null ||
        text.isEmpty ||
        _generation != null ||
        _connecting != null)
      return;
    final client = LocalForgeClient(connection);
    setState(() {
      _messages.add((role: 'user', content: text));
      _prompt.clear();
      _error = null;
      _generation = client;
    });
    final contextMessages = <LocalForgeMessage>[];
    final start = _messages.length > 11 ? _messages.length - 11 : 0;
    for (final message in _messages.skip(start)) {
      if (contextMessages.isEmpty && message.role == 'assistant') continue;
      if (contextMessages.lastOrNull?.role == message.role) {
        final previous = contextMessages.removeLast();
        contextMessages.add((
          role: message.role,
          content: '${previous.content}\n\n${message.content}',
        ));
      } else {
        contextMessages.add(message);
      }
    }
    try {
      await for (final text in client.reply(model, contextMessages)) {
        if (!mounted || _generation != client) break;
        setState(() => _partial.write(text));
      }
      if (_partial.isEmpty && mounted && _generation == client) {
        setState(() => _error = 'aiEmptyReply');
      }
    } catch (error) {
      if (mounted && _generation == client) {
        setState(
          () =>
              _error = error is LocalForgeError ? error.code : 'aiUnavailable',
        );
      }
    } finally {
      client.close();
      if (mounted && _generation == client) _finishReply();
    }
  }

  void _finishReply() {
    setState(() {
      if (_partial.isNotEmpty)
        _messages.add((role: 'assistant', content: _partial.toString()));
      _partial.clear();
      _generation = null;
    });
  }

  void _stop() {
    _generation?.close();
    _finishReply();
  }

  Future<void> _newChat() async {
    final reset = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('aiNewChat')),
        content: Text(t('aiNewChatConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('aiNewChat')),
          ),
        ],
      ),
    );
    if (reset == true && mounted)
      setState(() {
        _messages.clear();
        _error = null;
      });
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t('aiCopied'))));
    }
  }

  List<Widget> _answer(String text) {
    final parts = <Widget>[];
    final blocks = RegExp(
      r'^```[^\r\n]*\r?\n([\s\S]*?)^```[ \t]*\r?$',
      multiLine: true,
    );
    var offset = 0;
    for (final block in blocks.allMatches(text)) {
      final before = text.substring(offset, block.start).trim();
      if (before.isNotEmpty) parts.add(SelectableText(before));
      final code = block.group(1)!.replaceFirst(RegExp(r'\r?\n$'), '');
      parts.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      tooltip: t('aiCopyCode'),
                      onPressed: () => _copy(code),
                      icon: const Icon(Icons.content_copy_rounded, size: 17),
                    ),
                  ),
                  SelectableText(
                    code,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      offset = block.end;
    }
    final rest = text.substring(offset).trim();
    if (rest.isNotEmpty || parts.isEmpty) parts.add(SelectableText(rest));
    return parts;
  }

  Widget _bubble(LocalForgeMessage message, {bool partial = false}) {
    final colors = Theme.of(context).colorScheme;
    final assistant = message.role == 'assistant';
    return Align(
      alignment: assistant ? Alignment.centerLeft : Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: .88,
        child: Card(
          color: assistant ? colors.surfaceContainer : colors.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (assistant)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _model ?? 'LocalForge',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!partial)
                        IconButton(
                          tooltip: t('aiCopyReply'),
                          onPressed: () => _copy(message.content),
                          icon: const Icon(
                            Icons.content_copy_rounded,
                            size: 17,
                          ),
                        ),
                    ],
                  ),
                if (assistant && !partial)
                  ..._answer(message.content)
                else
                  SelectableText(message.content),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = _generation != null;
    final connecting = _connecting != null;
    final ready = _model != null && !connecting;
    final messageCount = _messages.length + (pending ? 1 : 0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _models.length > 1
                    ? DropdownButton<String>(
                        value: _model,
                        isExpanded: true,
                        items: [
                          for (final model in _models)
                            DropdownMenuItem(
                              value: model,
                              child: Text(
                                model,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: pending || connecting
                            ? null
                            : (value) {
                                if (value == _model) return;
                                setState(() {
                                  _model = value;
                                  _messages.clear();
                                  _error = null;
                                });
                              },
                      )
                    : Text(
                        _model ?? 'LocalForge',
                        style: Theme.of(context).textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
              IconButton(
                tooltip: t('aiConnection'),
                onPressed: pending || connecting ? null : _configure,
                icon: const Icon(Icons.settings_outlined),
              ),
              IconButton(
                tooltip: t('aiNewChat'),
                onPressed: pending || connecting || _messages.isEmpty
                    ? null
                    : _newChat,
                icon: const Icon(Icons.add_comment_outlined),
              ),
            ],
          ),
          if (connecting) const LinearProgressIndicator(),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                t(error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: messageCount == 0
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          t(ready ? 'aiEmpty' : 'aiConnectionHint'),
                          textAlign: TextAlign.center,
                        ),
                        if (!ready && !connecting)
                          TextButton(
                            onPressed: _configure,
                            child: Text(t('aiConnect')),
                          ),
                      ],
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: messageCount,
                    itemBuilder: (context, index) {
                      if (pending && index == 0) {
                        return _bubble((
                          role: 'assistant',
                          content: _partial.isEmpty
                              ? t('aiWaiting')
                              : _partial.toString(),
                        ), partial: true);
                      }
                      return _bubble(_messages[messageCount - index - 1]);
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _prompt,
                    enabled: ready,
                    maxLength: 6000,
                    minLines: 1,
                    maxLines: 4,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: t('aiPrompt'),
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: pending ? t('aiStop') : t('send'),
                  onPressed: pending
                      ? _stop
                      : ready && _prompt.text.trim().isNotEmpty
                      ? _send
                      : null,
                  icon: Icon(pending ? Icons.stop_rounded : Icons.send_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
