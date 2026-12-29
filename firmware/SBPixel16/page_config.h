#pragma once

// These are defined in the .ino:
void configToJSON(String &out);
bool jsonToConfig(const String &json);
void saveConfig();

// ── Validation ────────────────────────────────────────────────────────────────

static bool validateConfig(const AppConfig &c, String &err) {
    if (c.protocol > PROTO_FPP) {
        err = "protocol invalid (0=E1.31, 1=DDP, 2=FSEQ, 3=FPP remote)"; return false;
    }
    if (c.uniSize < 1 || c.uniSize > 512) {
        err = "universeSize must be 1-512"; return false;
    }
    if (c.schedStart >= 24 * 60 || c.schedEnd >= 24 * 60) {
        err = "schedule start/end must be HH:MM (00:00-23:59)"; return false;
    }
    if (c.schedDays > 0x7F) { err = "schedule days must be 0-127 (bit 0 = Sunday)"; return false; }
    if (c.schedEnabled && c.schedDays == 0) { err = "schedule needs at least one day"; return false; }
    if (c.tz.length() > 63 || c.ntpServer.length() > 63) {
        err = "time zone and NTP server must be under 64 characters"; return false;
    }
    {
        String r = c.rtcType; r.toUpperCase();
        if (r != "DS3231" && r != "PCF8523" && r != "DS1307" && r != "NONE") {
            err = "rtc must be DS3231, PCF8523, DS1307 or none"; return false;
        }
    }
    if (c.fppHost.length() > 63) { err = "FPP address must be under 64 characters"; return false; }
    for (int i = 0; i < TRIG_COUNT; i++) {
        const auto &t = c.triggers[i];
        String which = "input " + String(i + 1) + " ";
        if (t.action > TRIG_PRESET) { err = which + "action invalid (0=none, 1=fseq, 2=FPP preset)"; return false; }
        if (t.fseq.length() > 63)   { err = which + "sequence path must be under 64 characters"; return false; }
        if (t.slot < 1)             { err = which + "preset slot must be 1-255"; return false; }
        if (t.action == TRIG_FSEQ && t.fseq.isEmpty()) { err = which + "needs a sequence"; return false; }
        if (t.action == TRIG_PRESET && c.fppHost.isEmpty()) { err = which + "needs the FPP address"; return false; }
    }
    if (c.dmxEnabled) {
        if (c.dmxStartCh < 1)                         { err = "dmxStartCh must be >= 1";   return false; }
        if (c.dmxChannels < 1 || c.dmxChannels > 512) { err = "dmxChannels must be 1-512"; return false; }
    }
    for (int i = 0; i < NUM_PORTS; i++) {
        if (c.ports[i].pixelCount < 1 || c.ports[i].pixelCount > MAX_PIXELS) {
            err = "port " + String(i) + " pixelCount out of range (1-" + MAX_PIXELS + ")";
            return false;
        }
        if (c.ports[i].startChannel < 1) {
            err = "port " + String(i) + " startChannel must be >= 1";
            return false;
        }
        if (c.ports[i].colorOrder > CO_BRG) {
            err = "port " + String(i) + " colorOrder invalid (0-5)";
            return false;
        }
        if (c.ports[i].nullPixels > MAX_NULL_PIXELS) {
            err = "port " + String(i) + " nullPixels max " + MAX_NULL_PIXELS;
            return false;
        }
        if (c.ports[i].grouping < 1 || c.ports[i].grouping > MAX_GROUPING) {
            err = "port " + String(i) + " grouping must be 1-" + MAX_GROUPING;
            return false;
        }
        if (c.ports[i].brightness > 100) {
            err = "port " + String(i) + " brightness must be 0-100";
            return false;
        }
        if (c.ports[i].description.length() > 40) {
            err = "port " + String(i) + " description max 40 characters";
            return false;
        }
    }
    return true;
}

// ── GET /api/config ───────────────────────────────────────────────────────────

void api_config_get(AsyncWebServerRequest *request) {
    String json;
    configToJSON(json);
    request->send(200, "application/json", json);
}

// ── POST /api/config ──────────────────────────────────────────────────────────

void api_config_post(AsyncWebServerRequest *request, uint8_t *data, size_t len,
                     size_t index, size_t total)
{
    static String body;
    if (index == 0) body = "";
    body += String((char*)data, len);

    if (index + len < total) return;  // wait for full body

    AppConfig newCfg = cfg;
    if (!jsonToConfig(body)) {
        request->send(400, "application/json", "{\"error\":\"JSON parse error\"}");
        return;
    }

    String err;
    if (!validateConfig(cfg, err)) {
        cfg = newCfg;  // restore
        request->send(400, "application/json", "{\"error\":\"" + err + "\"}");
        return;
    }

    saveConfig();
    // Time zone / NTP server may have changed: loop() re-applies them.
    if (cfg.tz != newCfg.tz || cfg.ntpServer != newCfg.ntpServer) g_clockReconfig = true;
    request->send(200, "application/json", "{\"ok\":true}");
}

// ── POST /api/time?epoch=N ────────────────────────────────────────────────────
// Sets the clock (and the RTC, if fitted) from the browser's time: for shows
// on a network with no time server.

void api_time_post(AsyncWebServerRequest *request) {
    if (!request->hasParam("epoch")) {
        request->send(400, "application/json", "{\"error\":\"add ?epoch=<unix seconds>\"}");
        return;
    }
    long long t = atoll(request->getParam("epoch")->value().c_str());
    if (t < (long long)CLOCK_MIN_VALID || t > 4102444800LL) {   // 2024..2100
        request->send(400, "application/json", "{\"error\":\"epoch out of range\"}");
        return;
    }
    showClock.setManual((time_t)t);
    request->send(200, "application/json", "{\"ok\":true}");
}

// ── POST /api/reboot ──────────────────────────────────────────────────────────

void api_reboot(AsyncWebServerRequest *request) {
    request->send(200, "application/json", "{\"ok\":true}");
    delay(200);
    ESP.restart();
}
