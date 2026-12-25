import 'package:flutter/material.dart';

import '../look.dart';
import '../state.dart';
import '../words.dart';

/// Tells on the home page that a newer version can be had.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final soft = Soft.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final button = FilledButton(
      onPressed: state.updateProgress == null ? state.installUpdate : null,
      child: Text(say('update_now')),
    );
    final note = state.updateNote ?? (state.isBusy ? say('update_stops') : null);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SoftCard(
        color: soft.butter,
        child: Row(
          children: [
            const Icon(Icons.system_update_alt_rounded, size: 28),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    say('update_ready', [state.update!.version]),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                  if (note != null) Text(note, style: const TextStyle(fontSize: 13.5)),
                  if (state.updateProgress != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: LinearProgressIndicator(value: state.updateProgress),
                    ),
                  if (narrow) Padding(padding: const EdgeInsets.only(top: 10), child: button),
                ],
              ),
            ),
            if (!narrow) Padding(padding: const EdgeInsetsDirectional.only(start: 16), child: button),
          ],
        ),
      ),
    );
  }
}
