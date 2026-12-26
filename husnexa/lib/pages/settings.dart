import 'package:flutter/material.dart';

import '../look.dart';
import '../names.dart';
import '../state.dart';
import '../update.dart';
import '../words.dart';
import 'guide.dart';
import 'question.dart';
import 'shell.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final addresses = state.addresses;
    return PageColumn(
      children: [
        Semantics(
          header: true,
          child: Text(say('settings'), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
        ),
        Heading(say('device_name')),
        _Group([
          ListTile(
            leading: MarkIcon(state.mark, size: 34, color: Theme.of(context).colorScheme.primary),
            title: Text(state.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(state.places['model'] ?? ''),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => showRename(context),
          ),
        ]),
        Heading(say('look')),
        _Choice<ThemeMode>(
          values: const [(ThemeMode.system, 'system'), (ThemeMode.light, 'light'), (ThemeMode.dark, 'dark')],
          selected: state.theme,
          onSelected: (value) => state.theme = value,
        ),
        Heading(say('language')),
        _Group([
          ListTile(
            leading: const Icon(Icons.language),
            title: Text(state.lang.title),
            trailing: const Icon(Icons.expand_more),
            onTap: () => _chooseLanguage(context),
          ),
        ]),
        Heading(say('allowed')),
        const _Allowed(),
        Heading(say('saving')),
        _Group([
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(say('save_to')),
            subtitle: Text(_shown(state.saveFolder), textDirection: TextDirection.ltr),
            trailing: TextButton(
              onPressed: () async {
                final folder = await (isPhone ? _chooseFolder(context) : state.native.chooseFolder());
                if (folder != null) state.saveFolder = folder;
              },
              child: Text(say('change')),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.category_outlined),
            title: Text(say('sort')),
            subtitle: Text(say(isPhone ? 'sort_note_phone' : 'sort_note_pc')),
            value: state.sort,
            onChanged: (value) => state.sort = value,
          ),
        ]),
        Heading(say('network')),
        _Group([
          SwitchListTile(
            secondary: const Icon(Icons.visibility_outlined),
            title: Text(say('visible')),
            value: state.visible,
            onChanged: (value) => state.visible = value,
          ),
          ListTile(
            leading: const Icon(Icons.lan_outlined),
            title: Text(say('address')),
            subtitle: SelectableText(
              addresses.isEmpty ? say('no_network') : addresses.take(3).join('\n'),
              textDirection: TextDirection.ltr,
            ),
          ),
        ]),
        Heading(say(isPhone ? 'background' : 'window')),
        _Group([
          SwitchListTile(
            secondary: Icon(isPhone ? Icons.notifications_active_outlined : Icons.web_asset_rounded),
            title: Text(say(isPhone ? 'stay_phone' : 'stay')),
            value: state.stay,
            onChanged: (value) => state.stay = value,
          ),
          if (!isPhone) const _Autostart(),
        ]),
        Heading(say('about')),
        _Group([
          ListTile(
            leading: const Icon(Icons.help_outline_rounded),
            title: Text(say('guide')),
            onTap: () => showGuide(context),
          ),
          const _Update(),
          SwitchListTile(
            secondary: const Icon(Icons.autorenew_rounded),
            title: Text(say('update_auto')),
            value: state.autoUpdate,
            onChanged: (value) => state.autoUpdate = value,
          ),
        ]),
        const SizedBox(height: 28),
        const Credit(),
      ],
    );
  }
}

/// Who may send without a yes. All others have to be accepted each time.
class _Allowed extends StatelessWidget {
  const _Allowed();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final allowed = state.allowed;
    final all = [
      ...state.devices,
      for (final device in allowed)
        if (!state.devices.any((d) => d.id == device.id)) device,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return _Group([
      ListTile(leading: const Icon(Icons.front_hand_outlined), title: Text(say('allowed_note'))),
      for (final device in all)
        SwitchListTile(
          key: ValueKey(device.id),
          secondary: DevicePicture(device, size: 40),
          title: Text(device.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: device.about.isEmpty ? null : Text(device.about, maxLines: 2, overflow: TextOverflow.ellipsis),
          value: allowed.any((d) => d.id == device.id),
          onChanged: (value) => state.allow(device, value),
        ),
    ]);
  }
}

/// People know the folders of a phone without the place of its storage.
String _shown(String folder) => folder.replaceFirst(RegExp(r'^/storage/emulated/\d+/'), '');

/// Android lets an app write only in these folders without asking for all files.
Future<String?> _chooseFolder(BuildContext context) {
  final state = AppScope.of(context);
  return showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(say('save_to')),
      children: [
        for (final place in [state.places['downloads'], state.places['documents']])
          if (place != null)
            ListTile(
              leading: Icon(
                state.saveFolder.startsWith('$place/') ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              ),
              title: Text(_shown('$place/Husnexa Send'), textDirection: TextDirection.ltr),
              onTap: () => Navigator.pop(context, '$place/Husnexa Send'),
            ),
      ],
    ),
  );
}

class _Group extends StatelessWidget {
  final List<Widget> children;

  const _Group(this.children);

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(24),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Column(
      children: [
        for (final (index, child) in children.indexed) ...[if (index > 0) const Divider(), child],
      ],
    ),
  );
}

Future<void> _chooseLanguage(BuildContext context) async {
  final state = AppScope.of(context);
  final chosen = await showDialog<Lang>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(say('language')),
      children: [
        for (final lang in Lang.values)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            title: Text(lang.title, locale: lang.locale),
            trailing: lang == state.lang ? const Icon(Icons.check) : null,
            selected: lang == state.lang,
            onTap: () => Navigator.pop(context, lang),
          ),
      ],
    ),
  );
  if (chosen != null) state.lang = chosen;
}

class _Choice<T> extends StatelessWidget {
  final List<(T, String)> values;
  final T selected;
  final ValueChanged<T> onSelected;

  const _Choice({required this.values, required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (value, key) in values)
        ChoiceChip(
          label: Text(say(key)),
          selected: value == selected,
          showCheckmark: false,
          selectedColor: Soft.of(context).mint,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          onSelected: (_) => onSelected(value),
        ),
    ],
  );
}

class _Autostart extends StatefulWidget {
  const _Autostart();

  @override
  State<_Autostart> createState() => _AutostartState();
}

class _AutostartState extends State<_Autostart> {
  bool? _on;

  Future<void> _ask([bool? set]) async {
    final on = await AppScope.of(context).native.autostart(set);
    if (mounted) setState(() => _on = on);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_on == null) _ask();
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    secondary: const Icon(Icons.power_settings_new_rounded),
    title: Text(say('autostart')),
    value: _on ?? false,
    onChanged: _on == null ? null : _ask,
  );
}

class _Update extends StatefulWidget {
  const _Update();

  @override
  State<_Update> createState() => _UpdateState();
}

class _UpdateState extends State<_Update> {
  String? _note;
  bool _busy = false;

  Future<void> _check(AppState state) async {
    setState(() {
      _busy = true;
      _note = say('checking');
    });
    String? note;
    try {
      if (!await state.lookForUpdate()) note = say('latest');
    } on Object {
      note = say('no_update_info');
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _note = note;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final update = state.update;
    final note = update == null ? _note : state.updateNote ?? (state.isBusy ? say('update_stops') : null);
    final button = update == null
        ? TextButton(onPressed: _busy ? null : () => _check(state), child: Text(say('check_update')))
        : FilledButton(
            onPressed: state.updateProgress == null ? state.installUpdate : null,
            child: Text(say('update_now')),
          );
    // On a phone the button needs a line of its own.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final below = [
      if (state.updateProgress != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: LinearProgressIndicator(value: state.updateProgress),
        )
      else if (note != null)
        Text(note),
      if (narrow) button,
    ];
    return ListTile(
      leading: const Icon(Icons.system_update_alt_rounded),
      title: Text(update == null ? say('version', [appVersion]) : say('update_ready', [update.version])),
      subtitle: below.isEmpty ? null : Column(crossAxisAlignment: CrossAxisAlignment.start, children: below),
      trailing: narrow ? null : button,
    );
  }
}

/// Who made the app.
class Credit extends StatelessWidget {
  const Credit({super.key});

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text.rich(
        TextSpan(
          text: 'Crafted by ',
          children: const [
            TextSpan(
              text: 'M. Husnan',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        textDirection: TextDirection.ltr,
        style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 8),
      Image.asset('assets/hx.png', height: 44, filterQuality: FilterQuality.medium, semanticLabel: 'HX'),
    ],
  );
}

Future<void> showRename(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _Rename());

class _Rename extends StatefulWidget {
  const _Rename();

  @override
  State<_Rename> createState() => _RenameState();
}

class _RenameState extends State<_Rename> {
  TextEditingController? _name;
  late Mark _mark;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_name != null) return;
    final state = AppScope.of(context);
    _name = TextEditingController(text: state.name);
    _mark = state.mark;
  }

  @override
  void dispose() {
    _name!.dispose();
    super.dispose();
  }

  void _pick(Mark mark) => setState(() {
    // A name the user typed stays; one of ours changes with the picture.
    final text = _name!.text.trim();
    if (text.isEmpty || Mark.values.any((m) => m.isCalled(text))) {
      _name!.text = mark.title;
    }
    _mark = mark;
  });

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final soft = Soft.of(context);
    void save() {
      state.rename(_name!.text, _mark);
      Navigator.pop(context);
    }

    return AlertDialog(
      title: Text(say('device_name')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                maxLength: 30,
                onSubmitted: (_) => save(),
                decoration: const InputDecoration(counterText: ''),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final mark in Mark.values)
                    Semantics(
                      button: true,
                      selected: mark == _mark,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => _pick(mark),
                        child: Container(
                          width: 80,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: mark.color(soft),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              width: 2.5,
                              color: mark == _mark ? Theme.of(context).colorScheme.primary : Colors.transparent,
                            ),
                          ),
                          child: Column(
                            children: [
                              MarkIcon(mark, size: 32),
                              const SizedBox(height: 5),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 5),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(mark.title, style: TextStyle(fontSize: 13, color: soft.ink)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(say('cancel'))),
        FilledButton(onPressed: save, child: Text(say('ok'))),
      ],
    );
  }
}
