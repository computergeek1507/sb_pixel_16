import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/schedule.dart';
import '../core/show.dart';

/// Edits the show's schedule: loop forever, or a start/end time on chosen
/// days, plus the time zone. Changes apply on OK.
Future<void> showScheduleDialog(BuildContext context, ShowState state) async {
  final cur = state.show.settings.schedule;
  final s = ShowSchedule.fromJson(cur.toJson()); // edited copy
  final player = state.show.settings.target == ExportTarget.player;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        Future<void> pickTime(bool start) async {
          final m = start ? s.start : s.end;
          final t = await showTimePicker(
            context: ctx,
            initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
          );
          if (t == null) return;
          setState(() {
            if (start) {
              s.start = t.hour * 60 + t.minute;
            } else {
              s.end = t.hour * 60 + t.minute;
            }
          });
        }

        final presetIdx = tzPresets.indexWhere((p) => p.$2 == s.tz);
        final on = s.enabled;
        return AlertDialog(
          title: const Text('Show schedule'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioGroup<bool>(
                    groupValue: on,
                    onChanged: (v) => setState(() => s.enabled = v ?? false),
                    child: const Column(
                      children: [
                        RadioListTile(
                          key: ValueKey('schedLoop'),
                          value: false,
                          dense: true,
                          title: Text('Loop forever'),
                          subtitle: Text(
                            'Plays from power-on. No clock needed.',
                          ),
                        ),
                        RadioListTile(
                          key: ValueKey('schedOn'),
                          value: true,
                          dense: true,
                          title: Text('On a schedule'),
                        ),
                      ],
                    ),
                  ),
                  Opacity(
                    opacity: on ? 1 : .45,
                    child: IgnorePointer(
                      ignoring: !on,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text('From '),
                              OutlinedButton(
                                key: const ValueKey('schedStart'),
                                onPressed: () => pickTime(true),
                                child: Text(hhmm(s.start)),
                              ),
                              const Text('  to  '),
                              OutlinedButton(
                                key: const ValueKey('schedEnd'),
                                onPressed: () => pickTime(false),
                                child: Text(hhmm(s.end)),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  s.allDay
                                      ? 'all day'
                                      : s.crossesMidnight
                                      ? 'runs past midnight'
                                      : '',
                                  style: const TextStyle(color: Colors.white60),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 4,
                            children: [
                              for (var i = 0; i < 7; i++)
                                FilterChip(
                                  label: Text(dayNames[i]),
                                  selected: s.days & (1 << i) != 0,
                                  onSelected: (v) =>
                                      setState(() => s.days ^= 1 << i),
                                ),
                            ],
                          ),
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: s.playNoTime,
                            onChanged: (v) =>
                                setState(() => s.playNoTime = v ?? true),
                            title: const Text('Play with no time'),
                            subtitle: const Text(
                              'Before the clock is set (no RTC, no network '
                              'time): play anyway, or stay dark.',
                            ),
                          ),
                          DropdownButtonFormField<int>(
                            initialValue: presetIdx < 0
                                ? tzPresets.length
                                : presetIdx,
                            decoration: const InputDecoration(
                              labelText: 'Time zone (daylight saving included)',
                              isDense: true,
                            ),
                            items: [
                              for (var i = 0; i < tzPresets.length; i++)
                                DropdownMenuItem(
                                  value: i,
                                  child: Text(tzPresets[i].$1),
                                ),
                              if (presetIdx < 0)
                                DropdownMenuItem(
                                  value: tzPresets.length,
                                  child: Text('Custom: ${s.tz}'),
                                ),
                            ],
                            onChanged: (i) => setState(() {
                              if (i != null && i < tzPresets.length) {
                                s.tz = tzPresets[i].$2;
                              }
                            }),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            player
                                ? 'The SB Player gets this as its schedule.json '
                                      '(needs player build 4). "Upload to devices" '
                                      'also sets its time zone; from a card, set it '
                                      'on the player\'s Config page.'
                                : 'The SB Pixel 16 gets this in its config.json. '
                                      'It needs network time or an RTC to know '
                                      'the time (or "Set from this computer" on '
                                      'its Schedule page).',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 12,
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
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('schedOk'),
              onPressed: s.enabled && s.days == 0
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('OK'),
            ),
          ],
        );
      },
    ),
  );
  if (ok == true) {
    state.show.settings.schedule = s;
    state.changed();
  }
}
