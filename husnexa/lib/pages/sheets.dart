import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../engine.dart';
import '../platform.dart';
import '../state.dart';
import '../words.dart';
import 'home.dart';
import 'shell.dart';

Future<String> clipboardText() async => (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';

/// Asks for one line or a longer text. `check` returns a complaint or null.
class _Ask extends StatefulWidget {
  final String title, action, initial;
  final String? note;
  final bool long, code;
  final int? limit;
  final String? Function(String)? check;

  const _Ask({
    required this.title,
    required this.action,
    this.initial = '',
    this.note,
    this.long = false,
    this.code = false,
    this.limit,
    this.check,
  });

  @override
  State<_Ask> createState() => _AskState();
}

class _AskState extends State<_Ask> {
  late final _text = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final error = widget.check?.call(_text.text);
    if (error != null) return setState(() => _error = error);
    Navigator.pop(context, _text.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.note != null) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(widget.note!)),
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: widget.limit,
            minLines: widget.long ? 4 : 1,
            maxLines: widget.long ? 10 : (widget.code ? 3 : 1),
            textDirection: widget.code ? TextDirection.ltr : null,
            autocorrect: !widget.code,
            enableSuggestions: !widget.code,
            onSubmitted: widget.long ? null : (_) => _done(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              errorText: _error,
              counterText: '',
              errorMaxLines: 3,
              suffixIcon: widget.code
                  ? IconButton(
                      tooltip: say('paste'),
                      icon: const Icon(Icons.content_paste_rounded),
                      onPressed: () async {
                        final text = await clipboardText();
                        if (!mounted || text.isEmpty) return;
                        setState(() {
                          _text.text = text.trim();
                          _error = null;
                        });
                      },
                    )
                  : null,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(say('cancel'))),
      FilledButton(onPressed: _done, child: Text(widget.action)),
    ],
  );
}

Future<String?> askText(BuildContext context, String initial) => showDialog(
  context: context,
  builder: (_) => _Ask(title: say('your_text'), action: say('ok'), initial: initial, long: true),
);

/// Lets the user call another device by a name of their own.
Future<void> showNickname(BuildContext context, Device device) async {
  final state = AppScope.of(context);
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _Ask(
      title: say('nickname', [device.ownName]),
      note: say('nickname_note'),
      action: say('ok'),
      initial: device.name,
      limit: 30,
    ),
  );
  if (name != null) state.nickname(device, name);
}

Future<void> showAddress(BuildContext context) async {
  final state = AppScope.of(context);
  await showDialog<String>(
    context: context,
    builder: (_) => _Ask(
      title: say('by_address'),
      action: say('add'),
      note: say('address_hint'),
      code: true,
      check: (text) {
        try {
          state.engine.run('address', {'address': text});
          return null;
        } on EngineError {
          return say('bad_address');
        }
      },
    ),
  );
}

Future<void> showEnterCode(BuildContext context) async {
  final state = AppScope.of(context);
  // Most people copy the message with the code first.
  final copied = state.findCode(await clipboardText());
  if (!context.mounted) return;
  final text = await showDialog<String>(
    context: context,
    builder: (_) => _Ask(
      title: say('enter_code'),
      action: say('get'),
      initial: copied ?? '',
      code: true,
      check: (text) => state.findCode(text) == null ? say('bad_code') : null,
    ),
  );
  if (text == null || !context.mounted) return;
  await attempt(context, () async {
    if (isPhone) await state.native.askPermissions();
    state.receiveFar(text);
  });
}

/// Lets the user pick something. True when there is something to send.
Future<bool> choose(BuildContext context, String title) async {
  final state = AppScope.of(context);
  final chosen = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            PickTiles(
              onPicked: (picks) {
                state.put(picks);
                Navigator.pop(context, true);
              },
              onText: (text) {
                state.putText(text);
                Navigator.pop(context, true);
              },
            ),
          ],
        ),
      ),
    ),
  );
  return chosen ?? false;
}

// Apps of the phone

Future<List<Pick>> pickApps(BuildContext context) async =>
    await Navigator.push<List<Pick>>(context, MaterialPageRoute(builder: (_) => const _AppsPage())) ?? const [];

class _AppsPage extends StatefulWidget {
  const _AppsPage();

  @override
  State<_AppsPage> createState() => _AppsPageState();
}

class _AppsPageState extends State<_AppsPage> {
  List<InstalledApp>? _apps;
  final _chosen = <String>{};
  final _icons = <String, Future<Uint8List?>>{};
  String _search = '';
  bool _packing = false;
  Object? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_apps != null) return;
    AppScope.of(context).native.apps().then(
      (apps) {
        if (mounted) setState(() => _apps = apps);
      },
      onError: (Object error) {
        if (mounted) setState(() => _error = error);
      },
    );
  }

  Future<void> _done() async {
    final native = AppScope.of(context).native;
    setState(() => _packing = true);
    await attempt(context, () async {
      final picks = [for (final id in _chosen) await native.packApp(id)];
      if (mounted) Navigator.pop(context, picks);
    });
    if (mounted) setState(() => _packing = false);
  }

  @override
  Widget build(BuildContext context) {
    final native = AppScope.of(context).native;
    final search = _search.toLowerCase();
    final apps = _apps?.where((a) => a.title.toLowerCase().contains(search)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(say('apps_title'))),
      floatingActionButton: _chosen.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _packing ? null : _done,
              icon: _packing
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : const Icon(Icons.add_rounded),
              label: Text('${say('add')} (${_chosen.length})'),
            ),
      body: apps == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(say('error_other', ['$_error']), textAlign: TextAlign.center),
                    ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: say('apps_search'),
                      prefixIcon: const Icon(Icons.search_rounded),
                    ),
                    onChanged: (text) => setState(() => _search = text),
                  ),
                ),
                if (apps.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(say('no_app'))),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.only(bottom: 100),
                    itemCount: apps.length,
                    itemBuilder: (context, index) {
                      final app = apps[index];
                      return CheckboxListTile(
                        key: ValueKey(app.id),
                        value: _chosen.contains(app.id),
                        onChanged: (yes) => setState(() => yes! ? _chosen.add(app.id) : _chosen.remove(app.id)),
                        secondary: SizedBox(
                          width: 42,
                          height: 42,
                          child: FutureBuilder(
                            future: _icons[app.id] ??= native.appIcon(app.id),
                            builder: (_, icon) => icon.data == null
                                ? const Icon(Icons.android_rounded, size: 34)
                                : Image.memory(icon.data!, gaplessPlayback: true),
                          ),
                        ),
                        title: Text(app.title),
                        subtitle: Text(saySize(app.size)),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

// The page for devices without the app

Future<void> showWeb(BuildContext context) async {
  final state = AppScope.of(context);
  final count = state.basket.length;
  var copied = false;
  await attempt(context, () async {
    final links = await state.startWeb();
    if (!context.mounted) return state.stopWeb();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(say('web')),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(say('web_scan')),
                const SizedBox(height: 18),
                QrPicture(links.first),
                const SizedBox(height: 14),
                for (final link in links.take(3))
                  SelectableText(
                    link,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                const SizedBox(height: 14),
                Text(count > 0 ? say('web_what', [sayCount(count)]) : say('web_only_get')),
                const SizedBox(height: 10),
                Text(
                  say('web_safe'),
                  style: TextStyle(fontSize: 13.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
        actions: [
          StatefulBuilder(
            builder: (context, change) => TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: links.first));
                change(() => copied = true);
              },
              child: Text(say(copied ? 'copied' : 'copy')),
            ),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(say('close'))),
        ],
      ),
    );
    state.stopWeb();
  });
}

/// Always dark on white, because many cameras cannot read it the other way round.
class QrPicture extends StatelessWidget {
  final String text;

  const QrPicture(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: 'QR',
    child: Container(
      width: 220,
      height: 220,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
      child: CustomPaint(
        painter: _QrPainter(QrImage(QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M))),
      ),
    ),
  );
}

class _QrPainter extends CustomPainter {
  final QrImage image;

  _QrPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / image.moduleCount;
    final paint = Paint()
      ..color = const Color(0xFF14221F)
      ..isAntiAlias = false;
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + .3, cell + .3), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
