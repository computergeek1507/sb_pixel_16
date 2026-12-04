import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/app_state.dart';
import 'package:sb_show_builder/core/schedule.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/ui/schedule_dialog.dart';

void main() {
  test('off: SB Player boot playlist loops, SB Pixel 16 schedule disabled', () {
    final s = ShowSchedule();
    expect(s.summary, 'Loop forever');
    expect(jsonDecode(buildPlayerScheduleJson('yard', s)), {
      'boot_playlist': 'yard.json',
      'entries': <Object>[],
    });
    final px = s.pixel16Json();
    expect(px['schedule']['enabled'], false);
    expect(px.containsKey('clock'), false);
  });

  test('on: one window, boot playlist only until the clock is set', () {
    final s = ShowSchedule(enabled: true, start: 18 * 60, end: 60, days: 0x3E);
    expect(s.summary, 'Mon-Fri 18:00-01:00');
    expect(s.crossesMidnight, true);
    final j = s.playerJson('yard.json');
    expect(j['boot_playlist'], 'yard.json');
    expect(j['boot_until_clock'], true);
    expect(j['entries'], [
      {
        'days': 0x3E,
        'start_hour': 18,
        'start_min': 0,
        'end_hour': 1,
        'end_min': 0,
        'playlist': 'yard.json',
      },
    ]);
    s.playNoTime = false;
    expect(s.playerJson('yard.json')['boot_playlist'], '');
    expect(s.pixel16Json(), {
      'schedule': {
        'enabled': true,
        'start': '18:00',
        'end': '01:00',
        'days': 0x3E,
        'playNoTime': false,
      },
      'clock': {'tz': 'EST5EDT,M3.2.0,M11.1.0'},
    });
  });

  test('saved with the project', () {
    final st = ShowSettings(
      schedule: ShowSchedule(enabled: true, start: 17 * 60 + 30, tz: 'MST7'),
    );
    final back = ShowSettings.fromJson(jsonDecode(jsonEncode(st.toJson())));
    expect(back.schedule.toJson(), st.schedule.toJson());
    // Projects from before the schedule existed loop forever.
    expect(ShowSettings.fromJson({}).schedule.enabled, false);
  });

  test('parseHhmm rejects bad times', () {
    expect(parseHhmm('7:05'), 425);
    expect(parseHhmm('24:00'), isNull);
    expect(parseHhmm('12:60'), isNull);
    expect(parseHhmm(null), isNull);
  });

  testWidgets('dialog turns the schedule on and picks days', (tester) async {
    final state = ShowState();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showScheduleDialog(ctx, state),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('schedOn')));
    await tester.pump();
    await tester.tap(find.text('Sun'));
    await tester.tap(find.text('Sat'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('schedOk')));
    await tester.pumpAndSettle();
    expect(state.show.settings.schedule.enabled, true);
    expect(state.show.settings.schedule.summary, 'Mon-Fri 17:00-23:00');
    await tester.pump(const Duration(seconds: 10)); // autosave timer
  });
}
