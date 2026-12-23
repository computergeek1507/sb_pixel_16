#pragma once

// Trigger inputs on the J19 "GPIO" header (GPIO22 = pin 3, GPIO23 = pin 1,
// GND on pins 2 and 4). Each input is active LOW with the internal pull-up, so
// a button, PIR or relay contact to GND fires it when it closes. What it does
// is set per input on the Inputs page (cfg.triggers):
//   - play an FSEQ file from the SD card once, over whatever is showing, or
//   - tell an FPP to run one of its Command Preset slots
//     (POST http://<fppHost>/api/command, "Trigger Command Preset Slot").
// The request is plain HTTP over a socket (HTTPClient would pull in TLS and
// overflow the app partition) and runs in its own task, so the pixel loop
// never waits on the network.

#include <NetworkClient.h>
#include <ArduinoJson.h>
#include "SBPixel16.h"
#include "sd_card.h"
#include "fseq_player.h"   // FSEQ_MAX_FILES, FSEQ_DIR

// Defined in the .ino (the player lives there).
static bool playTriggeredFseq(const String &path);
static bool playTriggeredPlaylist(const String *paths, int count, bool repeat);

static const uint8_t TRIG_PINS[TRIG_COUNT] = { TRIG1_PIN, TRIG2_PIN };

char g_trigStatus[96] = "";
static volatile uint8_t s_trigTest = 0;   // bit i: Test button pressed for input i

struct PresetRequest { char host[64]; uint8_t slot; uint8_t input; };
static QueueHandle_t s_presetQ = nullptr;

static void trigSay(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(g_trigStatus, sizeof(g_trigStatus), fmt, ap);
    va_end(ap);
    Serial.printf("Trigger: %s\n", g_trigStatus);
}

// POST [body] to http://[host]/api/command ([host] may end in :port). Returns
// the HTTP status, or 0 if FPP couldn't be reached; [reply] gets the first
// line of the answer's body, or why it failed.
static int postFppCommand(const char *host, const char *body, String &reply) {
    String h = host;
    uint16_t port = 80;
    int colon = h.lastIndexOf(':');
    if (colon > 0) { port = (uint16_t)h.substring(colon + 1).toInt(); h = h.substring(0, colon); }
    NetworkClient c;
    c.setTimeout(3000);
    if (!c.connect(h.c_str(), port, 2000)) { reply = "no answer"; return 0; }
    c.printf("POST /api/command HTTP/1.0\r\nHost: %s\r\nContent-Type: application/json\r\n"
             "Content-Length: %u\r\nConnection: close\r\n\r\n%s",
             host, (unsigned)strlen(body), body);
    String status = c.readStringUntil('\n');            // "HTTP/1.1 200 OK"
    int code = status.startsWith("HTTP/") && status.length() >= 12
             ? status.substring(9, 12).toInt() : 0;
    while (c.connected() || c.available()) {            // skip the headers
        String line = c.readStringUntil('\n');
        if (line == "\r" || line.isEmpty()) break;
    }
    reply = c.readStringUntil('\n');
    c.stop();
    if (!code) reply = "bad reply";
    return code;
}

// Reads /playlists/[name] (".json" appended if missing) from the SD card —
// {"repeat":bool,"entries":["a.fseq","b.fseq",...]}, entries relative to
// /sequences, the same format SB Player's playlists use — into [paths] (up to
// [cap] entries, each turned into a full /sequences/... path) and [repeat].
// Returns the entry count, or 0 if the file is missing, empty, or bad.
static int loadPlaylistEntries(const String &name, String *paths, int cap, bool &repeat) {
    repeat = false;
    if (name.isEmpty()) return 0;
    String path = "/playlists/" + name;
    if (!path.endsWith(".json")) path += ".json";
    File f = SDCard.open(path, FILE_READ);
    if (!f) return 0;
    JsonDocument doc;
    DeserializationError err = deserializeJson(doc, f);
    f.close();
    if (err) return 0;
    repeat = doc["repeat"] | false;
    int n = 0;
    for (JsonVariantConst e : doc["entries"].as<JsonArrayConst>()) {
        if (n >= cap) break;
        const char *file = e.as<const char*>();
        if (!file || !*file) continue;
        paths[n++] = String(FSEQ_DIR "/") + file;
    }
    return n;
}

static void presetTask(void *) {
    PresetRequest r;
    for (;;) {
        if (xQueueReceive(s_presetQ, &r, portMAX_DELAY) != pdTRUE) continue;
        char body[96];
        snprintf(body, sizeof(body),
                 "{\"command\":\"Trigger Command Preset Slot\",\"args\":[\"%u\"]}", r.slot);
        String reply;
        int code = postFppCommand(r.host, body, reply);
        reply.trim();
        if (reply.length() > 40) reply = reply.substring(0, 40);
        trigSay("GPIO%u: FPP %s preset slot %u: %s%s", TRIG_PINS[r.input], r.host, r.slot,
                code == 200 ? "" : "failed, ", reply.c_str());
    }
}

// Run input [i]'s action now (the pin closed, or the Inputs page's Test
// button). Returns false with g_trigStatus saying why when nothing happened.
bool fireTrigger(int i) {
    if (i < 0 || i >= TRIG_COUNT) return false;
    const auto &t = cfg.triggers[i];
    const unsigned pin = TRIG_PINS[i];
    switch (t.action) {
    case TRIG_FSEQ:
        if (t.fseq.isEmpty()) { trigSay("GPIO%u: no sequence chosen", pin); return false; }
        if (!playTriggeredFseq(t.fseq)) {
            trigSay("GPIO%u: can't play %s", pin, t.fseq.c_str());
            return false;
        }
        trigSay("GPIO%u: playing %s", pin, t.fseq.c_str());
        return true;
    case TRIG_PLAYLIST: {
        if (t.playlist.isEmpty()) { trigSay("GPIO%u: no playlist chosen", pin); return false; }
        static String s_plPaths[FSEQ_MAX_FILES];
        bool repeat = false;
        int n = loadPlaylistEntries(t.playlist, s_plPaths, FSEQ_MAX_FILES, repeat);
        if (n == 0) { trigSay("GPIO%u: can't load playlist %s", pin, t.playlist.c_str()); return false; }
        if (!playTriggeredPlaylist(s_plPaths, n, repeat)) {
            trigSay("GPIO%u: can't play playlist %s", pin, t.playlist.c_str());
            return false;
        }
        trigSay("GPIO%u: playing playlist %s (%d)", pin, t.playlist.c_str(), n);
        return true;
    }
    case TRIG_PRESET: {
        if (cfg.fppHost.isEmpty()) { trigSay("GPIO%u: no FPP address set", pin); return false; }
        PresetRequest r = {};
        strlcpy(r.host, cfg.fppHost.c_str(), sizeof(r.host));
        r.slot  = t.slot;
        r.input = (uint8_t)i;
        if (!s_presetQ || xQueueSend(s_presetQ, &r, 0) != pdTRUE) {
            trigSay("GPIO%u: busy, preset slot %u dropped", pin, t.slot);
            return false;
        }
        trigSay("GPIO%u: sending preset slot %u to %s", pin, t.slot, r.host);
        return true;
    }
    default:
        trigSay("GPIO%u: no action set", pin);
        return false;
    }
}

void setupTriggers() {
    for (int i = 0; i < TRIG_COUNT; i++) pinMode(TRIG_PINS[i], INPUT_PULLUP);
    s_presetQ = xQueueCreate(4, sizeof(PresetRequest));
    xTaskCreate(presetTask, "fppPreset", 6144, nullptr, 1, nullptr);
}

// Call every loop(): debounces each input and fires it as it closes (HIGH to
// LOW). Holding it closed fires once. Also runs Test button presses.
void checkTriggers() {
    static bool     stable[TRIG_COUNT]    = { true, true };   // true = open (HIGH)
    static bool     lastRaw[TRIG_COUNT]   = { true, true };
    static uint32_t changedAt[TRIG_COUNT] = {};
    uint32_t now = millis();
    for (int i = 0; i < TRIG_COUNT; i++) {
        if (s_trigTest & (1 << i)) { s_trigTest &= ~(1 << i); fireTrigger(i); }
        bool raw = digitalRead(TRIG_PINS[i]) == HIGH;
        if (raw != lastRaw[i]) { lastRaw[i] = raw; changedAt[i] = now; continue; }
        if (raw == stable[i] || now - changedAt[i] < TRIG_DEBOUNCE_MS) continue;
        stable[i] = raw;
        if (!raw && cfg.triggers[i].action != TRIG_NONE) fireTrigger(i);
    }
}

// POST /api/trigger?input=1|2 — fire an input as if it closed (Test button).
// loop() runs it, since the player isn't safe to touch from the web task; the
// result shows up as "trigger" in /api/status.
void api_trigger(AsyncWebServerRequest *req) {
    int i = req->hasParam("input") ? req->getParam("input")->value().toInt() - 1 : -1;
    if (i < 0 || i >= TRIG_COUNT) {
        req->send(400, "application/json", "{\"error\":\"input must be 1 or 2\"}");
        return;
    }
    s_trigTest |= 1 << i;
    req->send(200, "application/json", "{\"ok\":true}");
}
