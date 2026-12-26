import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../look.dart';
import '../names.dart';
import '../state.dart';
import '../words.dart';

/// Puts the question over everything, also over an open window such as the one with the QR code.
class QuestionLayer extends StatelessWidget {
  final Widget pages;

  const QuestionLayer({super.key, required this.pages});

  @override
  Widget build(BuildContext context) {
    final question = AppScope.of(context).question;
    return Stack(
      children: [
        // Nothing behind the question can be reached with the keyboard or a screen reader.
        ExcludeFocus(
          excluding: question != null,
          child: ExcludeSemantics(excluding: question != null, child: pages),
        ),
        if (question != null)
          Positioned.fill(
            // Selecting text needs a layer of its own up here.
            child: Overlay.wrap(
              key: ValueKey(question.id),
              child: Question(job: question),
            ),
          ),
      ],
    );
  }
}

/// Nothing is received without this question, except from devices the owner has allowed. A star does not allow it.
class Question extends StatefulWidget {
  final Job job;

  const Question({super.key, required this.job});

  @override
  State<Question> createState() => _QuestionState();
}

class _QuestionState extends State<Question> {
  /// The question comes by itself. A click or a key that was meant for something else must not be the answer.
  bool _sudden = true;
  bool _always = false;
  late final Timer _calm = Timer(const Duration(milliseconds: 700), () => setState(() => _sudden = false));

  @override
  void initState() {
    super.initState();
    _calm;
  }

  @override
  void dispose() {
    _calm.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final state = AppScope.of(context);
    final soft = Soft.of(context);
    final peer = job.peer!;
    final onlyText = job.count == 0;
    final groups = groupFiles(job.files);
    final quiet = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // Whatever the other device says, the two buttons stay on the screen.
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            DevicePicture(peer, size: 104),
                            const SizedBox(height: 20),
                            Text(
                              say(onlyText ? 'wants_text' : 'wants_files', [peer.name]),
                              textAlign: TextAlign.center,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 24, height: 1.3, fontWeight: FontWeight.w700),
                            ),
                            if (peer.about.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(peer.about, maxLines: 2, overflow: TextOverflow.ellipsis, style: quiet),
                            ],
                            if (state.hasStar(peer.id)) ...[
                              const SizedBox(height: 10),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.star_rounded, size: 20, color: soft.star),
                                  const SizedBox(width: 6),
                                  Flexible(child: Text(say('starred'))),
                                ],
                              ),
                            ],
                            const SizedBox(height: 22),
                            if (job.text case final text?)
                              _Box(child: SelectableText(startOf(text, 4000), style: const TextStyle(fontSize: 16))),
                            if (!onlyText)
                              _Box(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      '${sayCount(job.count)} · ${saySize(job.total)}',
                                      style: const TextStyle(fontWeight: FontWeight.w700),
                                    ),
                                    for (final group in groups.take(100))
                                      Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Row(
                                          children: [
                                            Icon(
                                              group.count > 1 ? Icons.folder_outlined : fileIcon(group.name),
                                              size: 20,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                shortName(group.name),
                                                maxLines: 3,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              saySize(group.size),
                                              style: TextStyle(color: soft.ink.withValues(alpha: .8)),
                                            ),
                                          ],
                                        ),
                                      ),
                                    if (groups.length > 100)
                                      const Padding(padding: EdgeInsets.only(top: 8), child: Text('…')),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (peer.id.isNotEmpty && !job.far && !onlyText)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: CheckboxListTile(
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          title: Text(say('allow', [peer.name]), maxLines: 3, overflow: TextOverflow.ellipsis),
                          value: _always,
                          onChanged: (value) => setState(() => _always = value!),
                        ),
                      ),
                    const SizedBox(height: 18),
                    AbsorbPointer(
                      absorbing: _sudden,
                      child: ExcludeFocus(
                        excluding: _sudden,
                        child: Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => state.answer(job, onlyText),
                                child: Text(say(onlyText ? 'close' : 'decline')),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: FilledButton(
                                onPressed: () {
                                  if (onlyText) Clipboard.setData(ClipboardData(text: job.text ?? ''));
                                  if (_always) state.allow(peer, true);
                                  state.answer(job, true);
                                },
                                child: Text(say(onlyText ? 'copy' : 'accept')),
                              ),
                            ),
                          ],
                        ),
                      ),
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

class _Box extends StatelessWidget {
  final Widget child;

  const _Box({required this.child});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(color: Soft.of(context).sky, borderRadius: BorderRadius.circular(22)),
    child: IconTheme.merge(
      data: IconThemeData(color: Soft.of(context).ink),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: Soft.of(context).ink),
        child: child,
      ),
    ),
  );
}

/// The picture that belongs to the name of a device.
class DevicePicture extends StatelessWidget {
  final Device device;
  final double size;

  const DevicePicture(this.device, {super.key, this.size = 72});

  @override
  Widget build(BuildContext context) {
    final soft = Soft.of(context);
    final mark = device.mark;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: mark?.color(soft) ?? soft.sky, borderRadius: BorderRadius.circular(size * .36)),
      child: mark == null
          ? Icon(device.isPhone ? Icons.smartphone_rounded : Icons.computer_rounded, size: size * .5, color: soft.ink)
          : MarkIcon(mark, size: size * .56),
    );
  }
}

IconData fileIcon(String name) => switch (name.split('.').last.toLowerCase()) {
  'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' || 'bmp' => Icons.image_outlined,
  'mp4' || 'mkv' || 'mov' || 'avi' || 'webm' || '3gp' => Icons.movie_outlined,
  'mp3' || 'm4a' || 'wav' || 'flac' || 'ogg' || 'opus' => Icons.music_note_outlined,
  'apk' || 'apks' => Icons.android_rounded,
  'zip' || 'rar' || '7z' => Icons.folder_zip_outlined,
  'pdf' || 'doc' || 'docx' || 'txt' || 'xls' || 'xlsx' || 'ppt' || 'pptx' => Icons.description_outlined,
  _ => Icons.insert_drive_file_outlined,
};
