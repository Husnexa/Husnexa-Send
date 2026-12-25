import 'package:flutter/material.dart';

import '../look.dart';
import '../platform.dart';
import '../state.dart';
import '../store.dart';
import '../words.dart';
import 'question.dart';
import 'shell.dart';

class FilesPage extends StatefulWidget {
  const FilesPage({super.key});

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  String _search = '';
  bool? _sent;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final search = _search.toLowerCase();
    final past = state.store.past;
    final list = [
      for (final item in past)
        if ((_sent == null || item.sent == _sent) &&
            (item.name.toLowerCase().contains(search) || item.peer.toLowerCase().contains(search)))
          item,
    ];
    final wide = MediaQuery.sizeOf(context).width >= 720;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 868),
        child: Padding(
          padding: EdgeInsets.fromLTRB(wide ? 24 : 18, wide ? 22 : 14, wide ? 24 : 18, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(say('files'), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  if (past.isNotEmpty)
                    IconButton(
                      tooltip: say('list_clear'),
                      icon: const Icon(Icons.delete_sweep_outlined),
                      onPressed: () => _clear(context, state),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                decoration: InputDecoration(hintText: say('search'), prefixIcon: const Icon(Icons.search_rounded)),
                onChanged: (text) => setState(() => _search = text),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final (key, value) in const [('all', null), ('received', false), ('sent', true)])
                    ChoiceChip(
                      label: Text(say(key)),
                      selected: _sent == value,
                      showCheckmark: false,
                      selectedColor: Soft.of(context).mint,
                      shape: const StadiumBorder(),
                      onSelected: (_) => setState(() => _sent = value),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Text(
                          say(past.isEmpty ? 'no_files' : 'nothing_found'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const Divider(),
                        itemBuilder: (context, index) => _Line(list[index]),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _clear(BuildContext context, AppState state) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(say('list_clear')),
        content: Text(say('list_clear_note')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(say('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(say('list_clear'))),
        ],
      ),
    );
    if (yes ?? false) state.clearPast();
  }
}

class _Line extends StatelessWidget {
  final Past item;

  const _Line(this.item);

  String _when(BuildContext context) {
    final words = MaterialLocalizations.of(context);
    final now = DateTime.now(), t = item.time;
    final today = now.year == t.year && now.month == t.month && now.day == t.day;
    return today ? words.formatTimeOfDay(TimeOfDay.fromDateTime(t)) : words.formatShortDate(t);
  }

  Color _color(Soft soft) => switch (fileIcon(item.name)) {
    _ when item.count > 1 => soft.butter,
    Icons.image_outlined => soft.pink,
    Icons.movie_outlined => soft.lavender,
    Icons.android_rounded => soft.mint,
    _ => soft.sky,
  };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final target = item.path ?? item.uri;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 2),
      onTap: target == null ? null : () => openFile(context, target),
      leading: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(color: _color(Soft.of(context)), borderRadius: BorderRadius.circular(16)),
        child: Icon(item.count > 1 ? Icons.folder_outlined : fileIcon(item.name), color: Soft.of(context).ink),
      ),
      title: Text(shortName(item.name), maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (item.peer.isNotEmpty) say(item.sent ? 'to' : 'from', [item.peer]),
          if (item.count > 1) sayCount(item.count),
          if (item.size > 0) saySize(item.size),
          apart(_when(context)),
        ].join(' · '),
      ),
      trailing: PopupMenuButton<VoidCallback>(
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          if (item.path case final path?)
            PopupMenuItem(
              value: () async {
                if (!await state.native.reveal(path) && context.mounted) tell(context, say('gone'));
              },
              child: Text(say('show_folder')),
            ),
          if (target != null)
            PopupMenuItem(
              value: () {
                state.put([
                  if (item.path case final path?)
                    Pick.ofPath(path)
                  else
                    Pick(uri: item.uri, name: item.name, size: item.size),
                ]);
                // There the device is chosen.
                state.go(0);
              },
              child: Text(say('send_again')),
            ),
          PopupMenuItem(value: () => state.removePast(item), child: Text(say('list_remove'))),
        ],
      ),
    );
  }
}
