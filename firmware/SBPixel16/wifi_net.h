#pragma once

// Wi-Fi for HW3: the ESP32-C6 on the ESP32-P4-NANO, reached over SDIO with
// ESP-Hosted (the Arduino core's WiFi library does that part). Off by default.
//
// Everything that can block runs in its own low-priority task, so a slow or
// missing Wi-Fi chip never delays the pixels, Ethernet or the web pages.

#include <WiFi.h>
#include <Preferences.h>
#include <esp_system.h>
#include "SBPixel16.h"

#define WIFI_MAX_TRIES     2       // boots in a row that may fail to reach the chip
#define WIFI_SETTLED_MS    10000   // running this long counts as a good start

// The core restarts the P4 when the C6 doesn't answer. Counted across those
// restarts (RTC memory survives them), or a dead chip would reboot us forever.
#define WIFI_GUARD_MAGIC   0x53425746UL
RTC_NOINIT_ATTR static volatile uint32_t s_wifiGuardMagic;
RTC_NOINIT_ATTR static volatile uint32_t s_wifiTries;

class WifiNet {
public:
    // The password lives in NVS, not in config.json: the web server serves the
    // whole filesystem, and exported configs get shared.
    static String loadPassword() {
        Preferences p;
        if (!p.begin("sbwifi", true)) return "";
        String s = p.getString("pass", "");
        p.end();
        return s;
    }
    static void savePassword(const String &pass) {
        if (loadPassword() == pass) return;
        Preferences p;
        if (!p.begin("sbwifi", false)) { Serial.println("[WiFi] password not saved"); return; }
        if (pass.isEmpty()) p.remove("pass"); else p.putString("pass", pass);
        p.end();
    }

    // Settings changed, or a restart asked for by the user: try again next boot.
    static void clearTries() { s_wifiGuardMagic = WIFI_GUARD_MAGIC; s_wifiTries = 0; }

    // Call once, after Ethernet is started. Returns at once.
    void begin(const AppConfig &c, const char *hostname) {
        if (esp_reset_reason() == ESP_RST_POWERON || s_wifiGuardMagic != WIFI_GUARD_MAGIC) clearTries();
        _mode = c.wifiMode;
        if (_mode == WIFI_NET_OFF) return;
        if (s_wifiTries >= WIFI_MAX_TRIES) {
            Serial.println("[WiFi] chip didn't answer: Wi-Fi is off until the next power cycle");
            _state = S_NOCHIP;
            return;
        }
        strlcpy(_host, hostname, sizeof(_host));
        strlcpy(_ssid, c.wifiSsid.length() ? c.wifiSsid.c_str() : hostname, sizeof(_ssid));
        strlcpy(_pass, c.wifiPass.c_str(), sizeof(_pass));
        _state = S_STARTING;
        if (xTaskCreatePinnedToCore(taskEntry, "wifi_net", 8192, this, 1, nullptr, 0) != pdPASS)
            _state = S_NOCHIP;
    }

    // From the network event handler. True if the connection just came up.
    bool onEvent(arduino_event_id_t e) {
        switch (e) {
        case ARDUINO_EVENT_WIFI_STA_GOT_IP:       _state = S_UP; return true;
        case ARDUINO_EVENT_WIFI_AP_START:         _state = S_UP; return true;
        case ARDUINO_EVENT_WIFI_STA_DISCONNECTED:
        case ARDUINO_EVENT_WIFI_STA_LOST_IP:
            if (_state == S_UP) Serial.println("[WiFi] connection lost");
            if (_state != S_OFF) _state = S_CONNECTING;
            return false;
        case ARDUINO_EVENT_WIFI_AP_STOP:          _state = S_STARTING; return false;
        default: return false;
        }
    }

    bool        on()   const { return _mode != WIFI_NET_OFF; }
    bool        up()   const { return _state == S_UP; }
    bool        isAp() const { return _mode == WIFI_NET_AP; }
    IPAddress   ip()   const { return isAp() ? WiFi.softAPIP() : WiFi.localIP(); }
    const char *ssid() const { return _ssid; }
    int         rssi() const { return _rssi; }          // 0 = unknown
    const char *chipVersion() const { return _chipVer; }  // "" = unknown
    const char *hostVersion() const { return _hostVer; }
    const char *stateName() const {
        switch (_state) {
            case S_STARTING:   return "starting";
            case S_CONNECTING: return "connecting";
            case S_UP:         return "up";
            case S_NOCHIP:     return "nochip";
            default:           return "off";
        }
    }

private:
    enum State : uint8_t { S_OFF, S_STARTING, S_CONNECTING, S_UP, S_NOCHIP };
    uint8_t          _mode  = WIFI_NET_OFF;
    volatile State   _state = S_OFF;
    volatile int     _rssi  = 0;
    char _host[24] = {0}, _ssid[33] = {0}, _pass[65] = {0};
    char _chipVer[16] = {0}, _hostVer[16] = {0};

    static void taskEntry(void *self) { ((WifiNet *)self)->run(); vTaskDelete(nullptr); }

    void run() {
        s_wifiTries = s_wifiTries + 1;      // undone below, once it has worked
        Serial.printf("[WiFi] starting (try %lu)\n", (unsigned long)s_wifiTries);
        WiFi.persistent(false);
        WiFi.setHostname(_host);
        if (!WiFi.mode(isAp() ? WIFI_AP : WIFI_STA)) {   // starts the C6; may restart the P4
            Serial.println("[WiFi] chip doesn't answer");
            _state = S_NOCHIP;
            return;
        }
        uint32_t a, b, c;
        hostedGetSlaveVersion(&a, &b, &c);
        if (a | b | c) snprintf(_chipVer, sizeof(_chipVer), "%u.%u.%u", (unsigned)a, (unsigned)b, (unsigned)c);
        hostedGetHostVersion(&a, &b, &c);
        snprintf(_hostVer, sizeof(_hostVer), "%u.%u.%u", (unsigned)a, (unsigned)b, (unsigned)c);
        Serial.printf("[WiFi] chip firmware %s, expected %s\n", _chipVer[0] ? _chipVer : "unknown", _hostVer);

        WiFi.setSleep(false);               // power save holds packets back
        bool ok;
        if (isAp()) {
            ok = WiFi.softAP(_ssid, _pass);
        } else {
            _state = S_CONNECTING;
            WiFi.setAutoReconnect(true);
            ok = WiFi.begin(_ssid, _pass[0] ? _pass : nullptr) != WL_CONNECT_FAILED;
        }
        Serial.printf("[WiFi] %s \"%s\" %s\n", isAp() ? "own network" : "joining", _ssid, ok ? "ok" : "FAILED");

        vTaskDelay(pdMS_TO_TICKS(WIFI_SETTLED_MS));
        clearTries();
        for (;;) {      // asking the C6 takes a moment, so not from the web task
            _rssi = (!isAp() && up()) ? WiFi.RSSI() : 0;
            vTaskDelay(pdMS_TO_TICKS(5000));
        }
    }
};
extern WifiNet wifiNet;

// ── GET /api/wifi ─────────────────────────────────────────────────────────────

void api_wifi_get(AsyncWebServerRequest *request) {
    JsonDocument doc;
    doc["state"] = wifiNet.stateName();
    doc["ap"]    = wifiNet.isAp();
    doc["ssid"]  = wifiNet.ssid();
    doc["ip"]    = wifiNet.up() ? wifiNet.ip().toString() : String("");
    doc["rssi"]  = wifiNet.rssi();
    doc["chipVersion"] = wifiNet.chipVersion();
    doc["hostVersion"] = wifiNet.hostVersion();
    String out;
    serializeJson(doc, out);
    request->send(200, "application/json", out);
}
