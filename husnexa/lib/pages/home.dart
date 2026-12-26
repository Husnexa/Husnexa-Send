import 'dart:async';

import 'package:flutter/material.dart';

import '../engine.dart';
import '../look.dart';
import '../names.dart';
import '../platform.dart';
import '../state.dart';
import '../words.dart';
import 'guide.dart';
import 'job_card.dart';
import 'question.dart';
import 'settings.dart';
import 'sheets.dart';
import 'shell.dart';
import 'update_card.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final jobs = state.jobs.where((j) => j.phase != 'decide').toList();
    return PageColumn(
      children: [
        if (!wide)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Logo(size: 34),
                SizedBox(width: 10),
                Expanded(
                  child: Text('Husnexa Send', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                ),
                ThemeButton(),
              ],
            ),
          ),
        const _ThisDevice(),
        if (state.update != null) const UpdateCard(),
        if (!state.guideSeen) const GuideHint(),
        for (final job in jobs)
          Padding(
            key: ValueKey(job.id),
            padding: const EdgeInsets.only(top: 12),
            child: job.canGo ? _GoesAway(job: job) : JobCard(job: job),
          ),
        if (!state.basketIsEmpty) const Padding(padding: EdgeInsets.only(top: 12), child: _Basket()),
        Heading(
          say(state.basketIsEmpty ? 'nearby' : 'basket_to'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: say('look_again'),
                icon: const Icon(Icons.radar_rounded),
                onPressed: () => state.engine.run('look'),
              ),
              IconButton(
                tooltip: say('by_address'),
                icon: const Icon(Icons.add_rounded),
                onPressed: () => showAddress(context),
              ),
            ],
          ),
        ),
        const _Devices(),
        Heading(say('choose')),
        PickTiles(onPicked: state.put, onText: state.putText),
        const SizedBox(height: 24),
        const _FarCards(),
        const SizedBox(height: 26),
        const Credit(),
      ],
    );
  }
}

/// A finished transfer leaves the page after the user could see it for a minute. The files stay where they are, and
/// "My files" still lists them.
class _GoesAway extends StatefulWidget {
  final Job job;

  const _GoesAway({required this.job});

  @override
  State<_GoesAway> createState() => _GoesAwayState();
}

class _GoesAwayState extends State<_GoesAway> {
  late final Timer _clock;
  int _seen = 0;
  bool _onPage = true;
  late AppState _state;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      final app = WidgetsBinding.instance.lifecycleState;
      final visible = app == null || app == AppLifecycleState.resumed || app == AppLifecycleState.inactive;
      if (_onPage && visible && _state.question == null && ++_seen >= 60) {
        _clock.cancel();
        _state.forget(widget.job);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = AppScope.of(context);
    _onPage = TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => JobCard(job: widget.job);
}

class _ThisDevice extends StatelessWidget {
  const _ThisDevice();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final soft = Soft.of(context);
    final small = MediaQuery.sizeOf(context).width < 720;
    return Tooltip(
      message: say('device_name'),
      child: SoftCard(
        color: soft.mint,
        radius: 30,
        padding: EdgeInsets.zero,
        onTap: () => showRename(context),
        child: CustomPaint(
          painter: _Hills(soft, mirrored: Directionality.of(context) == TextDirection.rtl),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: small ? 20 : 28, vertical: small ? 22 : 28),
            child: Row(
              children: [
                Container(
                  width: small ? 64 : 82,
                  height: small ? 64 : 82,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface.withValues(alpha: .75),
                    borderRadius: BorderRadius.circular(small ? 23 : 29),
                  ),
                  child: MarkIcon(state.mark, size: small ? 38 : 48),
                ),
                SizedBox(width: small ? 16 : 22),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(say('this_device'), style: const TextStyle(fontSize: 14)),
                      Text(
                        state.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: small ? 26 : 34, height: 1.25, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(state.visible ? Icons.wifi_tethering_rounded : Icons.visibility_off_outlined, size: 18),
                          const SizedBox(width: 6),
                          Flexible(child: Text(say(state.visible ? 'ready' : 'hidden'))),
                        ],
                      ),
                    ],
                  ),
                ),
                SizedBox(width: small ? 0 : 150),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The sun and the hill in the corner of the card.
class _Hills extends CustomPainter {
  final Soft soft;

  /// For languages from right to left, so that the name stays on the calm side.
  final bool mirrored;

  const _Hills(this.soft, {required this.mirrored});

  @override
  void paint(Canvas canvas, Size size) {
    if (mirrored) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final small = size.width < 560;
    final sun = small ? size.height * .42 : size.height * .82;
    canvas.drawCircle(Offset(size.width - sun * .45, sun * .25), sun, Paint()..color = soft.butter);
    if (small) return;
    canvas.drawCircle(
      Offset(size.width - sun * 1.7, size.height + 8),
      size.height * .42,
      Paint()..color = soft.lavender,
    );
  }

  @override
  bool shouldRepaint(_Hills old) => old.soft != soft || old.mirrored != mirrored;
}

class _Basket extends StatelessWidget {
  const _Basket();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final colors = Theme.of(context).colorScheme;
    // Nobody knows yet how large a folder is.
    final known = state.basket.any((p) => p.size == null) ? 0 : state.basket.fold<int>(0, (sum, p) => sum + p.size!);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 10, 14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.primary, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${say('basket')}${known > 0 ? ' · ${saySize(known)}' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                ),
              ),
              TextButton(onPressed: state.emptyBasket, child: Text(say('empty_it'))),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (state.basketText case final text?)
                InputChip(
                  avatar: const Icon(Icons.notes_rounded),
                  label: Text(text.split('\n').first, overflow: TextOverflow.ellipsis),
                  onPressed: () async {
                    final changed = await askText(context, text);
                    if (changed != null) state.putText(changed);
                  },
                  onDeleted: () => state.putText(''),
                  deleteButtonTooltipMessage: say('remove'),
                ),
              for (final pick in state.basket.take(30))
                InputChip(
                  avatar: Icon(pick.isFolder ? Icons.folder_outlined : fileIcon(pick.name)),
                  label: Text(pick.name, overflow: TextOverflow.ellipsis),
                  onDeleted: () => state.takeOut(pick),
                  deleteButtonTooltipMessage: say('remove'),
                ),
              if (state.basket.length > 30) Chip(label: Text('+${state.basket.length - 30}')),
            ],
          ),
        ],
      ),
    );
  }
}

class _Devices extends StatelessWidget {
  const _Devices();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.devices.isEmpty) {
      return Row(
        children: [
          // Still: the app may be open all day, and a turning ring would cost battery all day.
          Icon(Icons.wifi_find_outlined, size: 28, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 16),
          Expanded(
            child: Text(say('nobody'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
        ],
      );
    }
    return Wrap(
      spacing: 14,
      runSpacing: 14,
      children: [for (final device in state.devices) _DeviceTile(device, key: ValueKey(device.id))],
    );
  }
}

class _DeviceTile extends StatelessWidget {
  final Device device;

  const _DeviceTile(this.device, {super.key});

  Future<void> _send(BuildContext context, AppState state) async {
    if (state.basketIsEmpty && !await choose(context, say('send_to', [device.name]))) return;
    if (!context.mounted) return;
    await attempt(context, () => state.send(device));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final soft = Soft.of(context);
    final star = state.hasStar(device.id);
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 112,
      child: Stack(
        children: [
          MergeSemantics(
            child: Semantics(
              button: true,
              hint: say('send'),
              child: InkWell(
                borderRadius: BorderRadius.circular(28),
                onTap: () => _send(context, state),
                onLongPress: () => showNickname(context, device),
                onSecondaryTap: () => showNickname(context, device),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
                  child: Column(
                    children: [
                      Center(child: DevicePicture(device, size: 78)),
                      const SizedBox(height: 8),
                      Text(
                        device.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            device.isPhone ? Icons.smartphone_rounded : Icons.computer_rounded,
                            size: 14,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              device.about,
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, color: colors.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: 0,
            top: 0,
            child: IconButton(
              tooltip: say('nickname', [device.ownName]),
              style: IconButton.styleFrom(backgroundColor: colors.surface, fixedSize: const Size.square(36)),
              padding: EdgeInsets.zero,
              iconSize: 19,
              icon: Icon(Icons.edit_outlined, color: colors.onSurfaceVariant),
              onPressed: () => showNickname(context, device),
            ),
          ),
          PositionedDirectional(
            end: 0,
            top: 0,
            child: IconButton(
              tooltip: say(star ? 'star_remove' : 'star_add', [device.name]),
              style: IconButton.styleFrom(backgroundColor: colors.surface, fixedSize: const Size.square(36)),
              padding: EdgeInsets.zero,
              iconSize: 21,
              icon: Icon(
                star ? Icons.star_rounded : Icons.star_outline_rounded,
                color: star ? soft.star : colors.onSurfaceVariant,
              ),
              onPressed: () => state.toggleStar(device.id),
            ),
          ),
        ],
      ),
    );
  }
}

/// Runs something that can go wrong and says so.
Future<void> attempt(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } on EngineError catch (e) {
    if (context.mounted) tell(context, sayError(e.code));
  } on Object catch (e) {
    if (context.mounted) tell(context, say('error_other', [e]));
  }
}

/// The kinds of things to send.
class PickTiles extends StatelessWidget {
  final void Function(List<Pick>) onPicked;
  final void Function(String) onText;

  const PickTiles({super.key, required this.onPicked, required this.onText});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final soft = Soft.of(context);
    final native = state.native;
    Future<void> pick(Future<List<Pick>> Function() how) => attempt(context, () async {
      final picks = await how();
      if (picks.isNotEmpty) onPicked(picks);
    });
    Future<void> paste() => attempt(context, () async {
      final picks = await native.paste();
      if (picks.isNotEmpty) return onPicked(picks);
      final text = await clipboardText();
      if (text.isNotEmpty) return onText(text);
      if (context.mounted) tell(context, say('clipboard_empty'));
    });
    final tiles = <(String, IconData, Color, VoidCallback)>[
      if (isPhone) ('photos', Icons.image_outlined, soft.pink, () => pick(native.pickPhotos)),
      ('file', Icons.insert_drive_file_outlined, soft.sky, () => pick(native.pickFiles)),
      ('folder', Icons.folder_outlined, soft.butter, () => pick(native.pickFolder)),
      if (isPhone) ('app', Icons.widgets_outlined, soft.mint, () => pick(() => pickApps(context))),
      (
        'text',
        Icons.notes_rounded,
        soft.lavender,
        () async {
          final text = await askText(context, state.basketText ?? '');
          if (text != null && text.trim().isNotEmpty) onText(text);
        },
      ),
      ('paste', Icons.content_paste_rounded, isPhone ? soft.sky : soft.mint, paste),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth > 560 ? tiles.length : (tiles.length == 4 ? 2 : 3);
        final width = (box.maxWidth - 10 * (columns - 1)) / columns;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (key, icon, color, action) in tiles)
              SizedBox(
                width: width,
                child: SoftCard(
                  color: color,
                  onTap: action,
                  padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 6),
                  child: Column(
                    children: [
                      Icon(icon, size: 28),
                      const SizedBox(height: 7),
                      Text(
                        say(key),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _FarCards extends StatelessWidget {
  const _FarCards();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final soft = Soft.of(context);
    Widget card(String key, IconData icon, Color color, VoidCallback onTap) => SoftCard(
      color: color,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 30),
          const SizedBox(height: 18),
          Text(say(key), style: const TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w600)),
          Text(say('${key}_note'), style: const TextStyle(fontSize: 13.5)),
        ],
      ),
    );
    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: card('far_send', Icons.public_rounded, soft.lavender, () async {
                  if (state.basketIsEmpty && !await choose(context, say('far_send'))) return;
                  if (context.mounted) await attempt(context, state.sendFar);
                }),
              ),
              const SizedBox(width: 12),
              Expanded(child: card('far_get', Icons.pin_outlined, soft.sky, () => showEnterCode(context))),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SoftCard(
          color: soft.butter,
          onTap: () => showWeb(context),
          child: Row(
            children: [
              const Icon(Icons.qr_code_2_rounded, size: 30),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(say('web'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    Text(say('web_note'), style: const TextStyle(fontSize: 13.5)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
