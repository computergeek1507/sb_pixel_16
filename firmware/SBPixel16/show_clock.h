#pragma once
#include <Arduino.h>
#include <Wire.h>
#include <RTClib.h>
#include <time.h>
#include <sys/time.h>
#include <esp_sntp.h>

// Time of day for the FSEQ show schedule.
//
// Sources, best first:
//   - Network time (NTP) once Ethernet has an IP, in the configured POSIX time
//     zone (daylight saving included). Re-syncs every hour.
//   - An RTC module (DS3231 / PCF8523 / DS1307) on the OLED's I2C bus
//     (GPIO7/8): read at boot, and set whenever NTP or the web page sets the
//     time, so a show keeps its schedule through power cuts with no network.
//   - The web page's "Set from this computer" (POST /api/time).
// Without any of them the time is unknown; the schedule's "Play with no time"
// setting decides what happens then.

#define CLOCK_MIN_VALID 1704067200UL   // 2024-01-01: anything earlier = not set

// TS_KEPT: the chip's clock survived a software restart (OTA, reboot); only a
// power cut loses it.
enum TimeSource : uint8_t { TS_NONE = 0, TS_RTC, TS_NTP, TS_MANUAL, TS_KEPT };

// What the FSEQ player should be doing (g_showState).
enum ShowState : uint8_t {
    SHOW_ALWAYS = 0,   // schedule off: loop forever (no clock needed)
    SHOW_ON,           // inside the schedule window
    SHOW_OFF,          // outside it: dark
    SHOW_NOTIME_ON,    // time unknown, "Play with no time" on
    SHOW_NOTIME_OFF,   // time unknown, "Play with no time" off: dark
};

inline const char *showStateName(uint8_t s) {
    switch (s) {
        case SHOW_ON:         return "on";
        case SHOW_OFF:        return "off";
        case SHOW_NOTIME_ON:  return "no time, playing";
        case SHOW_NOTIME_OFF: return "no time, dark";
        default:              return "always";
    }
}

inline bool showPlays(uint8_t s) { return s == SHOW_ALWAYS || s == SHOW_ON || s == SHOW_NOTIME_ON; }

// Is local time [t] inside the window [start, end) (minutes after midnight) on
// one of [days] (bit 0 = Sunday ... bit 6 = Saturday)? start == end means all
// day. A window that crosses midnight (e.g. 18:00-01:00) belongs to the day it
// starts on, so 00:30 Saturday counts if Friday is ticked.
inline bool scheduleActive(const struct tm &t, uint16_t start, uint16_t end, uint8_t days) {
    int now = t.tm_hour * 60 + t.tm_min;
    int wd  = t.tm_wday, yd = (wd + 6) % 7;
    bool today = days & (1 << wd), yesterday = days & (1 << yd);
    if (start == end) return today;
    if (start < end)  return today && now >= start && now < end;
    return (today && now >= start) || (yesterday && now < end);
}

// "HH:MM" -> minutes after midnight; -1 if malformed.
inline int parseHhMm(const char *s) {
    if (!s) return -1;
    int h, m;
    char tail;
    if (sscanf(s, "%d:%d%c", &h, &m, &tail) != 2) return -1;
    if (h < 0 || h > 23 || m < 0 || m > 59) return -1;
    return h * 60 + m;
}

inline String formatHhMm(uint16_t mins) {
    char b[6];
    snprintf(b, sizeof(b), "%02u:%02u", (unsigned)(mins / 60) % 24, (unsigned)mins % 60);
    return String(b);
}

class ShowClock;
extern ShowClock     showClock;        // defined in SBPixel16.ino
extern volatile uint8_t g_showState;   // ShowState, updated each second
extern volatile bool g_clockReconfig;  // time zone / NTP changed: re-apply in loop()

class ShowClock {
public:
    // Call after Wire.begin() (setupOLED). Sets the time zone and, if an RTC
    // answers, the system time from it.
    void begin(const String &rtcType, const String &tz) {
        setTimeZone(tz);
        _rtcKind = rtcType;
        _rtcKind.toUpperCase();
        bool ok = false;
        if (_rtcKind == "DS3231")       ok = _ds3231.begin(&Wire);
        else if (_rtcKind == "PCF8523") ok = _pcf8523.begin(&Wire);
        else if (_rtcKind == "DS1307")  ok = _ds1307.begin(&Wire);
        _rtcFound = ok;
        if (!ok) {
            Serial.printf("Clock: RTC %s\n", _rtcKind == "NONE" ? "disabled" : "not found");
            return;
        }
        uint32_t t = rtcRead();
        if (t >= CLOCK_MIN_VALID) {
            struct timeval tv = { (time_t)t, 0 };
            settimeofday(&tv, nullptr);
            _source = TS_RTC;
            Serial.printf("Clock: time from %s RTC\n", _rtcKind.c_str());
        } else {
            Serial.printf("Clock: %s RTC found, time not set\n", _rtcKind.c_str());
        }
    }

    void setTimeZone(const String &tz) {
        setenv("TZ", tz.length() ? tz.c_str() : "UTC0", 1);
        tzset();
    }

    // Call when Ethernet gets an IP. Empty [server] = no network time.
    void startNtp(const String &server, const String &tz) {
        if (!server.length()) return;
        sntp_set_time_sync_notification_cb(onNtpSync);
        configTzTime(tz.length() ? tz.c_str() : "UTC0", server.c_str());
        Serial.printf("Clock: NTP from %s\n", server.c_str());
    }

    // Time from the web page. Safe from the web task; the RTC write (I2C,
    // shared with the OLED) happens in loop().
    void setManual(time_t t) {
        struct timeval tv = { t, 0 };
        settimeofday(&tv, nullptr);
        _source = TS_MANUAL;
        _rtcWritePending = true;
    }

    // Call from loop(): copies a fresh NTP or manual time into the RTC.
    void loop() {
        if (s_ntpSynced) {
            s_ntpSynced = false;
            _source = TS_NTP;
            _rtcWritePending = true;
        }
        if (_rtcWritePending) {
            _rtcWritePending = false;
            time_t now = time(nullptr);
            if (_rtcFound && now >= (time_t)CLOCK_MIN_VALID) {
                DateTime dt((uint32_t)now);
                if (_rtcKind == "DS3231")       _ds3231.adjust(dt);
                else if (_rtcKind == "PCF8523") { _pcf8523.adjust(dt); _pcf8523.start(); }
                else if (_rtcKind == "DS1307")  _ds1307.adjust(dt);
            }
        }
    }

    bool valid() const { return time(nullptr) >= (time_t)CLOCK_MIN_VALID; }
    bool rtcFound() const { return _rtcFound; }
    TimeSource source() const {
        if (!valid()) return TS_NONE;
        return _source == TS_NONE ? TS_KEPT : _source;
    }

    const char *sourceName() const {
        switch (source()) {
            case TS_RTC:    return "rtc";
            case TS_NTP:    return "ntp";
            case TS_MANUAL: return "manual";
            case TS_KEPT:   return "kept";
            default:        return "none";
        }
    }

private:
    uint32_t rtcRead() {
        DateTime d;
        if (_rtcKind == "DS3231")       d = _ds3231.now();
        else if (_rtcKind == "PCF8523") d = _pcf8523.now();
        else if (_rtcKind == "DS1307")  d = _ds1307.now();
        return d.unixtime();
    }

    static void onNtpSync(struct timeval *) { s_ntpSynced = true; }

    static inline volatile bool s_ntpSynced = false;
    String      _rtcKind;
    bool        _rtcFound = false;
    volatile bool _rtcWritePending = false;
    TimeSource  _source = TS_NONE;
    RTC_DS3231  _ds3231;
    RTC_PCF8523 _pcf8523;
    RTC_DS1307  _ds1307;
};
