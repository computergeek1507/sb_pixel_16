/// When the show plays: always (loop forever), or between a start and end time
/// on chosen days. Written to the SB Pixel 16's config.json ("schedule" and
/// "clock") or the SB Player's schedule.json.
library;

/// POSIX time zones offered in the dialog (same list as the firmware pages).
const tzPresets = <(String, String)>[
  ('US Eastern', 'EST5EDT,M3.2.0,M11.1.0'),
  ('US Central', 'CST6CDT,M3.2.0,M11.1.0'),
  ('US Mountain', 'MST7MDT,M3.2.0,M11.1.0'),
  ('Arizona', 'MST7'),
  ('US Pacific', 'PST8PDT,M3.2.0,M11.1.0'),
  ('Alaska', 'AKST9AKDT,M3.2.0,M11.1.0'),
  ('Hawaii', 'HST10'),
  ('UK / Ireland', 'GMT0BST,M3.5.0/1,M10.5.0'),
  ('Central Europe', 'CET-1CEST,M3.5.0,M10.5.0/3'),
  ('Australia Eastern', 'AEST-10AEDT,M10.1.0,M4.1.0/3'),
  ('UTC', 'UTC0'),
];

const dayNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// "17:05" for 17 * 60 + 5.
String hhmm(int minutes) =>
    '${(minutes ~/ 60 % 24).toString().padLeft(2, '0')}:'
    '${(minutes % 60).toString().padLeft(2, '0')}';

/// Minutes after midnight from "HH:MM"; null if malformed.
int? parseHhmm(String? s) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s?.trim() ?? '');
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  if (h > 23 || min > 59) return null;
  return h * 60 + min;
}

class ShowSchedule {
  ShowSchedule({
    this.enabled = false,
    this.start = 17 * 60,
    this.end = 23 * 60,
    this.days = 0x7F,
    this.playNoTime = true,
    String? tz,
  }) : tz = tz ?? tzPresets.first.$2;

  /// False: loop forever (no clock needed).
  bool enabled;

  /// Minutes after midnight, local time. An end before the start runs past
  /// midnight; start == end plays all day.
  int start, end;

  /// Bit 0 = Sunday ... bit 6 = Saturday.
  int days;

  /// Play while the device doesn't know the time yet.
  bool playNoTime;

  /// POSIX time zone (daylight saving included). The SB Pixel 16 gets it in
  /// config.json; an SB Player's is set on its own Config page.
  String tz;

  bool get crossesMidnight => end < start;
  bool get allDay => start == end;

  /// "Fri 17:00-23:00" style summary, or "Loop forever".
  String get summary {
    if (!enabled) return 'Loop forever';
    final d = days == 0x7F
        ? 'Every day'
        : days == 0x3E
        ? 'Mon-Fri'
        : days == 0x41
        ? 'Sat-Sun'
        : [
            for (var i = 0; i < 7; i++)
              if (days & (1 << i) != 0) dayNames[i],
          ].join(' ');
    final t = allDay ? 'all day' : '${hhmm(start)}-${hhmm(end)}';
    return '$d $t';
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'start': hhmm(start),
    'end': hhmm(end),
    'days': days,
    'playNoTime': playNoTime,
    'tz': tz,
  };

  factory ShowSchedule.fromJson(Object? j) {
    if (j is! Map) return ShowSchedule();
    return ShowSchedule(
      enabled: j['enabled'] as bool? ?? false,
      start: parseHhmm(j['start'] as String?) ?? 17 * 60,
      end: parseHhmm(j['end'] as String?) ?? 23 * 60,
      days: ((j['days'] as num?)?.toInt() ?? 0x7F) & 0x7F,
      playNoTime: j['playNoTime'] as bool? ?? true,
      tz: (j['tz'] as String?)?.trim().isNotEmpty == true
          ? (j['tz'] as String).trim()
          : null,
    );
  }

  /// The SB Pixel 16 config.json keys (merged over the controller's own
  /// settings). Off still writes "schedule", so the card's show loops forever
  /// as it says; the clock is only sent with a schedule.
  Map<String, dynamic> pixel16Json() => {
    'schedule': {
      'enabled': enabled,
      'start': hhmm(start),
      'end': hhmm(end),
      'days': days,
      'playNoTime': playNoTime,
    },
    if (enabled) 'clock': {'tz': tz},
  };

  /// The SB Player's schedule.json for playlist [playlist] (file name).
  /// Off: the boot playlist loops forever. On: one entry for the window; the
  /// boot playlist only covers the time before the clock is set, if
  /// [playNoTime] (needs SB Player build 4 for "boot_until_clock").
  Map<String, dynamic> playerJson(String playlist) => !enabled
      ? {'boot_playlist': playlist, 'entries': <Object>[]}
      : {
          'boot_playlist': playNoTime ? playlist : '',
          if (playNoTime) 'boot_until_clock': true,
          'entries': [
            {
              'days': days,
              'start_hour': start ~/ 60,
              'start_min': start % 60,
              'end_hour': end ~/ 60,
              'end_min': end % 60,
              'playlist': playlist,
            },
          ],
        };
}
