import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../look.dart';
import '../platform.dart';
import '../state.dart';
import '../words.dart';
import 'home.dart';
import 'question.dart';
import 'shell.dart';

/// A transfer on the home page, from the first contact to the finished files.
class JobCard extends StatelessWidget {
  final Job job;

  const JobCard({super.key, required this.job});

  String get _title {
    final what = switch (job.count) {
      0 => startOf(job.text?.trimLeft() ?? '…', 200).split('\n').first,
      1 => shortName(job.title),
      _ => '${apart(shortName(job.title))} · ${sayCount(job.count)}',
    };
    return what.isEmpty ? '…' : what;
  }

  String get _status {
    final peer = job.peer == null ? '' : say(job.sending ? 'to' : 'from', [job.peer!.name]);
    final parts = switch (job.phase) {
      'connecting' => [say(job.far ? (job.sending ? 'preparing_code' : 'finding') : 'connecting')],
      'code' => [if (job.count > 0) saySize(job.total)],
      'asking' => [peer, say('asking')],
      'moving' => [
        peer,
        if (job.speed > 0) '${saySize(job.speed)}/s',
        if (job.secondsLeft case final s?) say('left', [sayTime(s)]),
      ],
      'again' => [say('again')],
      'done' => [say(job.sending ? 'done_sent' : 'done_got'), peer, if (job.count > 0) saySize(job.total)],
      'declined' => [say('declined')],
      'cancelled' => [say('cancelled')],
      _ => [sayError(job.error ?? '')],
    };
    return parts.where((p) => p.isNotEmpty).join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final colors = Theme.of(context).colorScheme;
    final failed = job.phase == 'failed' || job.phase == 'declined';
    final showsBar = const {'connecting', 'asking', 'moving', 'again'}.contains(job.phase);
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 8, 14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: failed ? colors.error : colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (job.peer case final peer?)
                DevicePicture(peer, size: 46)
              else
                Icon(job.far ? Icons.public_rounded : Icons.devices_rounded, size: 34, color: colors.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                    ),
                    Text(_status, style: TextStyle(color: failed ? colors.error : colors.onSurfaceVariant)),
                  ],
                ),
              ),
              IconButton(
                tooltip: say(job.isOver ? 'close' : 'cancel'),
                icon: const Icon(Icons.close_rounded),
                onPressed: () => job.isOver ? state.forget(job) : state.cancel(job),
              ),
            ],
          ),
          if (showsBar)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 12, end: 8, start: 2),
              child: LinearProgressIndicator(
                value: job.phase == 'moving' ? job.progress : null,
                minHeight: 9,
                borderRadius: BorderRadius.circular(6),
                backgroundColor: Soft.of(context).mint,
              ),
            ),
          if (job.phase == 'moving')
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 6, start: 2, end: 8),
              child: Text(
                [
                  '${(job.progress * 100).floor()} %',
                  '${saySize(job.done)} / ${saySize(job.total)}',
                  if (job.direct != null) say(job.direct! ? 'direct' : 'relay'),
                ].join(' · '),
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
            ),
          if (job.phase == 'code') _Code(job),
          _Actions(job),
        ],
      ),
    );
  }
}

class _Code extends StatelessWidget {
  final Job job;

  const _Code(this.job);

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final soft = Soft.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 12, end: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(say('code_title')),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: soft.butter, borderRadius: BorderRadius.circular(18)),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SelectableText(
                job.code ?? '',
                textDirection: TextDirection.ltr,
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 1.5, color: soft.ink),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 20),
                label: Text(say('copy')),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: say('code_share', [job.code!])));
                  tell(context, say('copied'));
                },
              ),
              if (isPhone)
                OutlinedButton.icon(
                  icon: const Icon(Icons.share_outlined, size: 20),
                  label: Text(say('share')),
                  onPressed: () => state.native.share(say('code_share', [job.code!])),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            job.deliveries > 0 ? say('delivered', [job.deliveries]) : say('code_note'),
            style: TextStyle(fontSize: 13.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  final Job job;

  const _Actions(this.job);

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final done = job.phase == 'done';
    final buttons = [
      if (done && !job.sending && job.text != null)
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: job.text!));
            tell(context, say('copied'));
          },
          child: Text(say('copy')),
        ),
      if (done && job.saved.length == 1 && (isPhone || !isProgram(job.saved.first)))
        TextButton(
          onPressed: () => openFile(context, job.saved.first),
          child: Text(say(isPhone && RegExp(r'\.apks?$').hasMatch(job.saved.first) ? 'install' : 'open')),
        ),
      if (done && job.saved.isNotEmpty)
        TextButton(
          onPressed: () async {
            if (!await state.native.reveal(job.saved.first) && context.mounted) tell(context, say('gone'));
          },
          child: Text(say('show_folder')),
        ),
      if (job.isOver && !done && job.sending)
        TextButton(onPressed: () => attempt(context, () => state.again(job)), child: Text(say('send_again'))),
    ];
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(alignment: WrapAlignment.end, children: buttons),
    );
  }
}
