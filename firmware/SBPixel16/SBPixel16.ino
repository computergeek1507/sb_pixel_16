/*
 * SBPixel16.ino
 *
 * 16-port (HW3: 24-port) WS2812 pixel controller for ESP32-P4-EV
 * Input: E1.31 (sACN) or DDP over Ethernet (HW3: or Wi-Fi), or FSEQ files on microSD, played
 *        alone or as an FPP MultiSync remote
 * Config: web UI + REST API, stored in LittleFS as /config.json
 * Output: PARLIO parallel DMA — all strips driven simultaneously
 *         (HW3: through shift registers, ports 17-24 differential)
 *
 * Libraries required (install via Arduino Library Manager):
 *   ESPAsyncWebServer  github.com/me-no-dev/ESPAsyncWebServer
 *   AsyncTCP           github.com/me-no-dev/AsyncTCP
 *   ArduinoJson        arduinojson.org
 *
 * Board: ESP32-P4 (Arduino-ESP32 3.x)
 * Partition: Default 4MB with SPIFFS (1.2MB APP / 1.5MB FS)
 */

#include <ETH.h>
#include <NetworkUdp.h>
#include <AsyncTCP.h>
#include <ESPAsyncWebServer.h>
#include <LittleFS.h>
#include <ArduinoJson.h>
#include <Wire.h>
#include <Adafruit_GFX.h>
#include <Adafruit_SSD1306.h>

#include "SBPixel16.h"
#if HW_VERSION == 3
#include "shift595_ws2812.h"
#else
#include "parlio_ws2812.h"
#endif
#include "dmx_output.h"
#include "fseq_player.h"
#include "fpp_sync.h"
#include "net_menu.h"
#include "show_clock.h"
static FppSync fppSync;                 // FPP MultiSync discovery + remote mode
#include "page_index.h"
#include "page_config.h"
#include "page_ota.h"
#include "page_files.h"
#include "page_sd.h"
#include "page_test.h"
#include "page_play.h"
#include "sb_discovery.h"
#include "gpio_triggers.h"
#if HW_VERSION == 3
#include "wifi_net.h"
WifiNet wifiNet;
void wifiClearTries() { WifiNet::clearTries(); }
#endif

// ── Globals ───────────────────────────────────────────────────────────────────

AppConfig cfg;

// Raw channel data received from E1.31 / DDP (RGB, per logical pixel)
static uint8_t rawBuf[NUM_PORTS][MAX_PIXELS * 3];

uint32_t g_e131Packets = 0;
uint32_t g_ddpPackets  = 0;
uint32_t g_fps         = 0;
uint32_t g_lastPacket  = 0;
uint32_t g_vin1_mv     = 0;
uint32_t g_vin2_mv     = 0;
uint8_t  g_testMode    = 0;
uint8_t  g_testPort    = 0;
uint8_t  g_testSinglePort = 0;
uint32_t g_testColor   = 0xFF0000;

bool              g_parlioOk  = false;
volatile bool     g_menuActive = false;
volatile uint32_t g_b1HeldMs  = 0;
volatile bool     g_otaActive = false;
volatile uint32_t g_otaLastMs = 0;
volatile uint32_t g_otaFlashMs = 0;
volatile uint8_t  g_otaMode    = 0;

bool     g_sdMounted   = false;
uint32_t g_sdSizeMB    = 0;
uint16_t g_fseqCount   = 0;
uint32_t g_fseqFrame   = 0;
uint32_t g_fseqFrames  = 0;
char     g_fseqName[32] = {0};
char     g_fppMissing[64] = {0};
char     g_hostname[24] = "SBPixel16";
char     g_macStr[18]   = {0};
static SbDiscovery discovery;
ShowClock     showClock;                // time of day for the FSEQ schedule
volatile uint8_t g_showState   = SHOW_ALWAYS;
volatile bool    g_clockReconfig = false;     // UDP + mDNS discovery for SB Show Builder
char     g_sdError[24]  = {0};
volatile uint8_t g_sdFormatState = SDFMT_IDLE;
char     g_sdDeletePath[72] = {0};
volatile bool g_sdDeletePending = false;
SdCardFS SDCard;

static bool          s_ethConnected = false;
static AsyncWebServer web(HTTP_PORT);
static NetworkUDP    e131Udp;
static NetworkUDP    ddpUdp;
#if HW_VERSION == 3
static Shift595Ws2812 parlio;
#else
static ParlioWs2812  parlio;
#endif
static DmxOutput     dmx;
static FseqPlayer    fseq;
static NetMenu       netMenu;

static uint8_t dmxBuf[512];

static Adafruit_SSD1306 oled(OLED_W, OLED_H, &Wire, -1);
static bool             s_oledFound = false;

// ── E1.31 packet buffer (638 bytes) ──────────────────────────────────────────
static uint8_t e131Buf[638];

static const uint8_t ACN_ID[12] = {
    0x41,0x53,0x43,0x2d,0x45,0x31,0x2e,0x31,0x37,0x00,0x00,0x00
};

// ── DDP packet buffer ─────────────────────────────────────────────────────────
static uint8_t ddpBuf[1460];   // 14-byte header (with timecode) + 1440 data

// ── Config load / save ────────────────────────────────────────────────────────

void configToJSON(String &out) {
    JsonDocument doc;

    JsonObject net   = doc["network"].to<JsonObject>();
    net["dhcp"]      = cfg.dhcp;
    net["ip"]        = cfg.ip;
    net["subnet"]    = cfg.subnet;
    net["gateway"]   = cfg.gateway;

#if HW_VERSION == 3
    JsonObject wf    = doc["wifi"].to<JsonObject>();
    wf["mode"]       = cfg.wifiMode;
    wf["ssid"]       = cfg.wifiSsid;
    wf["passwordSet"] = !cfg.wifiPass.isEmpty();   // the password itself never leaves
#endif

    doc["protocol"]      = cfg.protocol;
    doc["universeStart"] = cfg.uniStart;
    doc["universeSize"]  = cfg.uniSize;

    JsonArray ports = doc["ports"].to<JsonArray>();
    for (int i = 0; i < NUM_PORTS; i++) {
        JsonObject p      = ports.add<JsonObject>();
        p["pixelCount"]   = cfg.ports[i].pixelCount;
        p["startChannel"] = cfg.ports[i].startChannel;
        p["colorOrder"]   = cfg.ports[i].colorOrder;
        p["nullPixels"]   = cfg.ports[i].nullPixels;
        p["grouping"]     = cfg.ports[i].grouping;
        p["brightness"]   = cfg.ports[i].brightness;
    }

    doc["dmxEnabled"]  = cfg.dmxEnabled;
    doc["dmxStartCh"]  = cfg.dmxStartCh;
    doc["dmxChannels"] = cfg.dmxChannels;

    JsonObject sch     = doc["schedule"].to<JsonObject>();
    sch["enabled"]     = cfg.schedEnabled;
    sch["start"]       = formatHhMm(cfg.schedStart);
    sch["end"]         = formatHhMm(cfg.schedEnd);
    sch["days"]        = cfg.schedDays;
    sch["playNoTime"]  = cfg.playNoTime;

    JsonObject clk     = doc["clock"].to<JsonObject>();
    clk["tz"]          = cfg.tz;
    clk["ntp"]         = cfg.ntpServer;
    clk["rtc"]         = cfg.rtcType;

    JsonObject trg     = doc["triggers"].to<JsonObject>();
    trg["fppHost"]     = cfg.fppHost;
    JsonArray ins      = trg["inputs"].to<JsonArray>();
    for (int i = 0; i < TRIG_COUNT; i++) {
        JsonObject t   = ins.add<JsonObject>();
        t["action"]    = cfg.triggers[i].action;
        t["fseq"]      = cfg.triggers[i].fseq;
        t["slot"]      = cfg.triggers[i].slot;
        t["playlist"]  = cfg.triggers[i].playlist;
    }

    serializeJson(doc, out);
}

bool jsonToConfig(const String &json) {
    JsonDocument doc;
    if (deserializeJson(doc, json) != DeserializationError::Ok) return false;

    JsonObject net = doc["network"];
    if (!net.isNull()) {
        if (net["dhcp"].is<bool>())           cfg.dhcp    = net["dhcp"].as<bool>();
        if (net["ip"].is<const char*>())      cfg.ip      = net["ip"].as<String>();
        if (net["subnet"].is<const char*>())  cfg.subnet  = net["subnet"].as<String>();
        if (net["gateway"].is<const char*>()) cfg.gateway = net["gateway"].as<String>();
    }

#if HW_VERSION == 3
    JsonObject wf = doc["wifi"];
    if (!wf.isNull()) {
        if (wf["mode"].is<int>())             cfg.wifiMode = (uint8_t)constrain(wf["mode"].as<int>(), 0, 255);
        if (wf["ssid"].is<const char*>())     cfg.wifiSsid = wf["ssid"].as<String>();
        if (wf["password"].is<const char*>()) cfg.wifiPass = wf["password"].as<String>();
    }
#endif

    if (doc["protocol"].is<int>())      cfg.protocol = doc["protocol"].as<uint8_t>();
    if (doc["universeStart"].is<int>()) cfg.uniStart = doc["universeStart"].as<uint16_t>();
    if (doc["universeSize"].is<int>())  cfg.uniSize  = doc["universeSize"].as<uint16_t>();

    JsonArray ports = doc["ports"].as<JsonArray>();
    int i = 0;
    for (JsonObject p : ports) {
        if (i >= NUM_PORTS) break;
        if (p["pixelCount"].is<int>())   cfg.ports[i].pixelCount   = p["pixelCount"].as<uint16_t>();
        if (p["startChannel"].is<int>()) cfg.ports[i].startChannel = p["startChannel"].as<uint32_t>();
        if (p["colorOrder"].is<int>())   cfg.ports[i].colorOrder   = p["colorOrder"].as<uint8_t>();
        if (p["nullPixels"].is<int>())   cfg.ports[i].nullPixels   = p["nullPixels"].as<uint8_t>();
        if (p["grouping"].is<int>())     cfg.ports[i].grouping     = p["grouping"].as<uint8_t>();
        if (p["brightness"].is<int>())   cfg.ports[i].brightness   = p["brightness"].as<uint8_t>();
        i++;
    }
    if (doc["dmxEnabled"].is<bool>())  cfg.dmxEnabled  = doc["dmxEnabled"].as<bool>();
    if (doc["dmxStartCh"].is<int>())   cfg.dmxStartCh  = doc["dmxStartCh"].as<uint32_t>();
    if (doc["dmxChannels"].is<int>())  cfg.dmxChannels = doc["dmxChannels"].as<uint16_t>();

    // Schedule: a malformed time becomes 0xFFFF, which validateConfig rejects.
    JsonObject sch = doc["schedule"];
    if (!sch.isNull()) {
        if (sch["enabled"].is<bool>())        cfg.schedEnabled = sch["enabled"].as<bool>();
        if (sch["start"].is<const char*>()) {
            int m = parseHhMm(sch["start"]); cfg.schedStart = m < 0 ? 0xFFFF : m;
        }
        if (sch["end"].is<const char*>()) {
            int m = parseHhMm(sch["end"]);   cfg.schedEnd   = m < 0 ? 0xFFFF : m;
        }
        if (sch["days"].is<int>())            cfg.schedDays  = (uint8_t)min(sch["days"].as<int>(), 255);
        if (sch["playNoTime"].is<bool>())     cfg.playNoTime = sch["playNoTime"].as<bool>();
    }
    JsonObject clk = doc["clock"];
    if (!clk.isNull()) {
        if (clk["tz"].is<const char*>())  cfg.tz        = clk["tz"].as<String>();
        if (clk["ntp"].is<const char*>()) cfg.ntpServer = clk["ntp"].as<String>();
        if (clk["rtc"].is<const char*>()) cfg.rtcType   = clk["rtc"].as<String>();
    }
    JsonObject trg = doc["triggers"];
    if (!trg.isNull()) {
        if (trg["fppHost"].is<const char*>()) {
            cfg.fppHost = trg["fppHost"].as<String>();
            cfg.fppHost.trim();
        }
        int n = 0;
        for (JsonObject t : trg["inputs"].as<JsonArray>()) {
            if (n >= TRIG_COUNT) break;
            if (t["action"].is<int>())         cfg.triggers[n].action   = (uint8_t)min(t["action"].as<int>(), 255);
            if (t["fseq"].is<const char*>())   cfg.triggers[n].fseq     = t["fseq"].as<String>();
            if (t["slot"].is<int>())           cfg.triggers[n].slot     = (uint8_t)constrain(t["slot"].as<int>(), 0, 255);
            if (t["playlist"].is<const char*>()) cfg.triggers[n].playlist = t["playlist"].as<String>();
            n++;
        }
    }

    return true;
}

void defaultConfig() {
    cfg.dhcp     = true;
    cfg.wifiMode = WIFI_NET_OFF;
    cfg.ip       = "192.168.1.200";
    cfg.subnet   = "255.255.255.0";
    cfg.gateway  = "192.168.1.1";
    cfg.protocol   = PROTO_E131;
    cfg.uniStart   = 1;
    cfg.uniSize    = 510;
    for (int i = 0; i < NUM_PORTS; i++) {
        cfg.ports[i].pixelCount   = 100;
        cfg.ports[i].startChannel = (uint32_t)(i * 510) + 1;
        cfg.ports[i].colorOrder   = CO_RGB;
        cfg.ports[i].nullPixels   = 0;
        cfg.ports[i].grouping     = 1;
        cfg.ports[i].brightness   = 30;
    }
}

void saveConfig() {
    String json;
    configToJSON(json);
    File f = LittleFS.open(CONFIG_FILE, "w");
    if (f) { f.print(json); f.close(); }
    else    Serial.println("saveConfig: open failed");
#if HW_VERSION == 3
    WifiNet::savePassword(cfg.wifiPass);
#endif
}

// True when LittleFS had no usable settings at boot, or only the factory
// defaults (new board, or a filesystem image flashed by an older firmware,
// which then wrote the defaults): loadConfigFromSD() then falls back to the
// card's config_old.json.
static bool s_cfgMissing = false;

void loadConfig() {
    defaultConfig();
    String defaults;
    configToJSON(defaults);
#if HW_VERSION == 3
    cfg.wifiPass = WifiNet::loadPassword();
#endif
    if (!LittleFS.exists(CONFIG_FILE)) {
        s_cfgMissing = true;
        Serial.println("No config — writing defaults");
        saveConfig();
        return;
    }
    File f = LittleFS.open(CONFIG_FILE, "r");
    if (!f) return;
    String json = f.readString();
    f.close();
    String err;
    if (!jsonToConfig(json)) {
        Serial.println("Config parse failed — using defaults");
        s_cfgMissing = true;
        defaultConfig();
        return;
    }
#if HW_VERSION == 3
    // E.g. the password is gone because the flash was erased: that costs the
    // Wi-Fi setup, not every other setting.
    if (!validateWifi(cfg, err)) {
        Serial.printf("Wi-Fi settings invalid (%s): off\n", err.c_str());
        cfg.wifiMode = WIFI_NET_OFF;
    }
#endif
    if (!validateConfig(cfg, err)) {
        // Out-of-range values (e.g. pixelCount > MAX_PIXELS) would overrun the
        // per-port buffers, so never run with them.
        Serial.printf("Config invalid (%s) — using defaults\n", err.c_str());
        s_cfgMissing = true;
        defaultConfig();
    } else {
        String now;
        configToJSON(now);
        if (now == defaults) s_cfgMissing = true;   // never set up
    }
}

// If the SD card has a /config.json, merge it over the current config (only
// fields present in the file are changed), persist the result to LittleFS and
// rename the file to /config_old.json, so it is applied once: settings changed
// later on the web pages stay until SB Show Builder writes a new config.json.
// Call after fseq.begin() — SD must already be mounted, and PARLIO must already
// be sized from the LittleFS config (setupParlio() runs before fseq.begin()).
// pixelCount/nullPixels/grouping determine PARLIO's DMA buffer size, which is
// fixed at parlio.begin() and can't be resized live — if the SD config changes
// any of those, reboot so the next boot sizes PARLIO correctly from the start.
void loadConfigFromSD() {
    if (!g_sdMounted) return;
    // A new config.json is applied once. With none, and no saved settings at
    // all, the last one applied (config_old.json) stands in for them.
    const char *path = SD_CONFIG_FILE;
    bool restoring = false;
    if (!SDCard.exists(SD_CONFIG_FILE)) {
        if (!s_cfgMissing || !SDCard.exists(SD_CONFIG_USED)) {
            Serial.println("SD: no config.json found");
            return;
        }
        path = SD_CONFIG_USED;
        restoring = true;
        Serial.println("SD: no saved settings — restoring them from config_old.json");
    }
    File f = SDCard.open(path, FILE_READ);
    if (!f) { Serial.println("SD: config.json open failed"); return; }
    String json = f.readString();
    f.close();

    struct BufShape { uint16_t pixelCount; uint8_t nullPixels; uint8_t grouping; };
    BufShape before[NUM_PORTS];
    for (int i = 0; i < NUM_PORTS; i++)
        before[i] = { cfg.ports[i].pixelCount, cfg.ports[i].nullPixels, cfg.ports[i].grouping };

    AppConfig prev = cfg;
    if (!jsonToConfig(json)) {
        Serial.println("SD: config.json parse failed — ignoring");
        return;
    }
    // Same checks as POST /api/config: a hand-edited card file must not push
    // e.g. pixelCount past MAX_PIXELS and overrun rawBuf.
    String err;
    if (!validateConfig(cfg, err)) {
        Serial.printf("SD: config.json invalid (%s) — ignoring\n", err.c_str());
        cfg = prev;
        return;
    }

    bool resizesBuffer = false;
    for (int i = 0; i < NUM_PORTS; i++) {
        if (cfg.ports[i].pixelCount != before[i].pixelCount ||
            cfg.ports[i].nullPixels != before[i].nullPixels ||
            cfg.ports[i].grouping   != before[i].grouping) {
            resizesBuffer = true;
            break;
        }
    }

    saveConfig();   // mirror the merged config to LittleFS either way
    Serial.println("SD: config.json loaded");

    // Used: keep it as config_old.json (replacing an older one) so the next
    // boot doesn't apply it again over changes made on the web pages.
    if (restoring) {
        // restored from it: leave it where it is
    } else if (SDCard.exists(SD_CONFIG_USED) && !SDCard.remove(SD_CONFIG_USED)) {
        Serial.println("SD: old config_old.json won't delete — config.json will apply again next boot");
    } else if (SDCard.rename(SD_CONFIG_FILE, SD_CONFIG_USED))
        Serial.println("SD: config.json renamed to config_old.json");
    else
        Serial.println("SD: config.json rename FAILED — it will apply again next boot");

    if (resizesBuffer) {
        Serial.println("SD: config changes pixel/null/grouping — rebooting to resize PARLIO");
        delay(200);
        ESP.restart();
    }
}

// ── Ethernet ──────────────────────────────────────────────────────────────────

// Ethernet is preferred; Wi-Fi (HW3) does the same job when it's the only one up.
static bool netUp() {
#if HW_VERSION == 3
    return s_ethConnected || wifiNet.up();
#else
    return s_ethConnected;
#endif
}
static IPAddress netIP() {
#if HW_VERSION == 3
    if (!s_ethConnected && wifiNet.up()) return wifiNet.ip();
#endif
    return ETH.localIP();
}

// An interface came up. [first]: nothing was up before, so start listening.
// The sockets listen on every interface, so a second one only needs its
// multicast group joined.
static void networkStarted(bool first) {
    if (first) {
        e131Udp.begin(E131_UDP_PORT);
        ddpUdp.begin(DDP_UDP_PORT);
        Serial.println("UDP listeners started");
    }
    fppSync.networkUp();
    if (first) {
        discovery.begin("sbpixel16", g_hostname, g_macStr, FW_VERSION, FW_BUILD);
        showClock.startNtp(cfg.ntpServer, cfg.tz);
    }
}

void ethEvent(arduino_event_id_t event) {
#if HW_VERSION == 3
    bool wasUp = netUp();
    if (wifiNet.onEvent(event)) {
        Serial.print("[WiFi] IP = "); Serial.println(wifiNet.ip());
        networkStarted(!wasUp);
        updateOLED();
    }
#else
    const bool wasUp = false;
#endif
    switch (event) {
    case ARDUINO_EVENT_ETH_START:
        Serial.println("ETH: started");
        {   // unique per board, so several on one network can be told apart
            uint8_t mac[6];
            ETH.macAddress(mac);
            sbUniqueName(g_hostname, sizeof(g_hostname), "SBPixel16", mac);
            sbMacString(g_macStr, sizeof(g_macStr), mac);
        }
        ETH.setHostname(g_hostname);
        break;
    case ARDUINO_EVENT_ETH_CONNECTED:
        Serial.println("ETH: link up");
        updateOLED();
        break;
    case ARDUINO_EVENT_ETH_GOT_IP:
        Serial.print("ETH: IP = "); Serial.println(ETH.localIP());
        s_ethConnected = true;
        networkStarted(!wasUp);
        updateOLED();
        break;
    case ARDUINO_EVENT_ETH_DISCONNECTED:
        Serial.println("ETH: link down");
        s_ethConnected = false;
        updateOLED();
        break;
    default: break;
    }
}

void setupEthernet() {
    Network.onEvent(ethEvent);

    if (!cfg.dhcp) {
        IPAddress ipAddr, ipSub, ipGw;
        if (!ipAddr.fromString(cfg.ip) || !ipSub.fromString(cfg.subnet) || !ipGw.fromString(cfg.gateway)) {
            Serial.println("Invalid IP in config — using defaults");
            ipAddr.fromString("192.168.1.200");
            ipSub.fromString("255.255.255.0");
            ipGw.fromString("192.168.1.1");
        }
        ETH.config(ipAddr, ipGw, ipSub);
        Serial.print("ETH: static IP = "); Serial.println(cfg.ip);
    } else {
        Serial.println("ETH: DHCP enabled");
    }

    ETH.begin(ETH_PHY_TYPE, ETH_PHY_ADDR, ETH_PHY_MDC, ETH_PHY_MDIO,
              ETH_PHY_POWER, ETH_CLK_MODE);
#if HW_VERSION == 3
    ETH.setRoutePrio(150);     // above Wi-Fi's 100: with both up, use the cable
#endif
}

// ── OLED ──────────────────────────────────────────────────────────────────────

// 8x11 SD-card glyph (solid body with a notched top-right corner), shown in the
// top-right of the header while a card is mounted.
static const uint8_t SD_ICON[] = {
    0b11111000, 0b11111100, 0b11111110, 0b11111111, 0b11111111, 0b11100111,
    0b11111111, 0b11111111, 0b11111111, 0b11111111, 0b11111111,
};

void updateOLED() {
    if (!s_oledFound) return;
    if (netMenu.active()) { netMenu.render(oled); return; }
    oled.clearDisplay();
    oled.setTextSize(1);
    oled.setTextColor(SSD1306_WHITE);

    oled.setCursor(0, 0);
    // "SBPixel16-A1B2"; shortened to "SB16-A1B2" when a test name shares the line
    oled.print(g_testMode > 0 && strlen(g_hostname) > 9 ? "SB16" : "SBPixel16");
    if (const char *dash = strchr(g_hostname, '-')) oled.print(dash);
    if (g_testMode > 0) {
        oled.setCursor(58, 0);          // compact: "T:RAINBOW" fits before the SD icon
        oled.print("T:");
        oled.print(testModeName());
    }
    if (g_sdMounted)
        oled.drawBitmap(120, 0, SD_ICON, 8, 11, SSD1306_WHITE);

    oled.setCursor(0, 9);
    if (s_ethConnected) {
        oled.print(ETH.localIP().toString());
#if HW_VERSION == 3
    } else if (wifiNet.up()) {
        oled.print("WiFi ");
        oled.print(wifiNet.ip().toString());
#endif
    } else {
        oled.print(cfg.dhcp ? "DHCP: waiting..." : "No link");
    }

    oled.setCursor(0, 18);
    if (cfg.protocol == PROTO_FSEQ) {
        oled.print("FSEQ  FPS:");
        oled.print(g_fps);
        // Row 27: what's playing (or why not). Row 36: the time and the
        // schedule. Row 45 is the voltages, below.
        oled.setCursor(0, 27);
        if (g_sdFormatState == SDFMT_RUNNING) oled.print("Formatting SD...");
        else if (!g_sdMounted)    oled.print(strcmp(g_sdError, "unformatted") == 0
                                             ? "SD: not FAT32" : "No SD card");
        else if (g_fseqCount == 0) oled.print("No sequences");
        else if (g_showState == SHOW_OFF)        oled.print("Show off (schedule)");
        else if (g_showState == SHOW_NOTIME_OFF) oled.print("Dark: clock not set");
        else if (g_fseqName[0]) {
            // Playing: a circle with a hand that turns a quarter each redraw
            // (once a second), at the right end of the row.
            const int cx = 123, cy = 30;
            static const int8_t hand[4][2] = { {0, -3}, {3, 0}, {0, 3}, {-3, 0} };
            const int8_t *h = hand[(millis() / 1000) % 4];
            oled.drawCircle(cx, cy, 4, SSD1306_WHITE);
            oled.drawLine(cx, cy, cx + h[0], cy + h[1], SSD1306_WHITE);
            const char *slash = strrchr(g_fseqName, '/');   // file name only
            char name[20];                                  // 19 columns, then the spinner
            strlcpy(name, slash ? slash + 1 : g_fseqName, sizeof(name));
            oled.print(name);
        }

        // "Fri 12:25  Loop" / "12:25 on til 23:00" / "12:25 off til 17:00"
        char row36[22];
        if (showClock.valid()) {
            time_t now = time(nullptr);
            struct tm t;
            localtime_r(&now, &t);
            if (!cfg.schedEnabled) {
                strftime(row36, sizeof(row36), "%a %H:%M  Loop", &t);
            } else {
                bool on = g_showState == SHOW_ON;
                snprintf(row36, sizeof(row36), "%02d:%02d %s %s", t.tm_hour, t.tm_min,
                         on ? "on til" : "off til",
                         formatHhMm(on ? cfg.schedEnd : cfg.schedStart).c_str());
            }
        } else {
            strlcpy(row36, !cfg.schedEnabled ? "Loop (no clock)"
                         : cfg.playNoTime   ? "No clock: playing"
                                            : "No clock: set time", sizeof(row36));
        }
        if (g_testMode != 5 && g_testMode != 7 && g_testMode != 9) {   // test modes 5/7/9 use this row
            oled.setCursor(0, 36);
            oled.print(row36);
        }
    } else if (cfg.protocol == PROTO_FPP) {
        oled.print("FPP Remote FPS:");
        oled.print(g_fps);
        // Row 27: what's playing (or why not). Row 36: who we follow.
        char row[22];
        if (g_sdFormatState == SDFMT_RUNNING) strlcpy(row, "Formatting SD...", sizeof(row));
        else if (!g_sdMounted)  strlcpy(row, strcmp(g_sdError, "unformatted") == 0
                                             ? "SD: not FAT32" : "No SD card", sizeof(row));
        else if (g_fseqName[0]) {
            const char *slash = strrchr(g_fseqName, '/');
            strlcpy(row, slash ? slash + 1 : g_fseqName, sizeof(row));
        }
        else if (g_fppMissing[0]) snprintf(row, sizeof(row), "No: %s", g_fppMissing);
        else                      strlcpy(row, "Idle", sizeof(row));
        oled.setCursor(0, 27);
        oled.print(row);
        if (g_testMode != 5 && g_testMode != 7 && g_testMode != 9) {
            oled.setCursor(0, 36);
            if (fppSync.syncPackets()) { oled.print("From "); oled.print(fppSync.master().toString()); }
            else oled.print("Waiting for FPP");
        }
    } else {
        oled.print(cfg.protocol == PROTO_DDP ? "DDP" : "E1.31");
        oled.print("  FPS:");
        oled.print(g_fps);

        oled.setCursor(0, 27);
        oled.print("Pkts:");
        oled.print(cfg.protocol == PROTO_DDP ? g_ddpPackets : g_e131Packets);
    }

    oled.setCursor(0, 45);
    char vbuf[22];
    snprintf(vbuf, sizeof(vbuf), "V1:%u.%02uV V2:%u.%02uV",
             g_vin1_mv / 1000, (g_vin1_mv % 1000) / 10,
             g_vin2_mv / 1000, (g_vin2_mv % 1000) / 10);
    oled.print(vbuf);

    if (g_testMode == 5) {
        oled.setCursor(0, 36);
        oled.print("Port ");
        oled.print(g_testPort + 1);
        oled.print(g_testPort % 2 == 0 ? " RED" : " BLUE");
    } else if (g_testMode == 9) {
        oled.setCursor(0, 36);
        oled.print("Port ");
        oled.print(g_testPort + 1);
        oled.print(g_testPort == 0 ? " BLUE" : " RED");
    } else if (g_testMode == 7) {
        char cbuf[22];
        snprintf(cbuf, sizeof(cbuf), "Port %u #%06lX", g_testSinglePort + 1,
                 (unsigned long)g_testColor);
        oled.setCursor(0, 36);
        oled.print(cbuf);
    }

    oled.setCursor(0, 56);
    oled.print("v"); oled.print(FW_VERSION);
    oled.print(" b"); oled.print(FW_BUILD);

    oled.display();
}

void setupOLED() {
    Wire.begin(OLED_SDA, OLED_SCL);
    if (!oled.begin(SSD1306_SWITCHCAPVCC, OLED_ADDR)) {
        Serial.println("OLED not found — display disabled");
        return;
    }
    s_oledFound = true;
    oled.setRotation(2);
    oled.clearDisplay();
    oled.setTextSize(2);
    oled.setTextColor(SSD1306_WHITE);
    oled.setCursor(0, 0);
    oled.println("SBPixel16");
    oled.setTextSize(1);
    oled.setCursor(0, 20);
    oled.print("v"); oled.print(FW_VERSION);
    oled.print(" build "); oled.print(FW_BUILD);
    oled.setCursor(0, 32);
    oled.println("Starting...");
    oled.display();
    Serial.println("OLED: SSD1306 128x64 found");
}

// ── PARLIO LED output ─────────────────────────────────────────────────────────

void setupParlio() {
    g_parlioOk = parlio.begin(cfg);
    if (!g_parlioOk)
        Serial.println("PARLIO init failed!");
}

// ── DMX output ────────────────────────────────────────────────────────────────

void setupDmx() {
    if (!cfg.dmxEnabled) return;
    dmx.begin(DMX_TX_PIN);
}

// ── E1.31 packet parsing ──────────────────────────────────────────────────────

static void parseE131() {
    int pktLen = e131Udp.parsePacket();
    // parsePacket() returns nothing more while any of a packet is unread, so
    // always clear() what isn't wanted.
    if (pktLen < 638) { e131Udp.clear(); return; }
    e131Udp.read(e131Buf, sizeof(e131Buf));
    e131Udp.clear();

    if (memcmp(&e131Buf[4], ACN_ID, 12) != 0) return;
    uint32_t rootVec  = ((uint32_t)e131Buf[18] << 24) | ((uint32_t)e131Buf[19] << 16) |
                        ((uint32_t)e131Buf[20] << 8)  |  e131Buf[21];
    uint32_t frameVec = ((uint32_t)e131Buf[40] << 24) | ((uint32_t)e131Buf[41] << 16) |
                        ((uint32_t)e131Buf[42] << 8)  |  e131Buf[43];
    if (rootVec != 0x04 || frameVec != 0x02) return;
    if (e131Buf[117] != 0x02) return;
    if (e131Buf[125] != 0x00) return;

    uint16_t universe  = ((uint16_t)e131Buf[113] << 8) | e131Buf[114];
    const uint8_t *chanData = &e131Buf[126];
    uint16_t chanCount = (uint16_t)(((e131Buf[123] << 8) | e131Buf[124]) - 1);
    if (chanCount > 512) chanCount = 512;

    if (universe < cfg.uniStart) return;

    for (int port = 0; port < NUM_PORTS; port++) {
        uint32_t portAbs0 = cfg.ports[port].startChannel - 1;
        uint32_t portAbs1 = portAbs0 + (uint32_t)cfg.ports[port].pixelCount * 3 - 1;
        uint32_t uniAbs0  = (uint32_t)(universe - cfg.uniStart) * cfg.uniSize;
        uint32_t uniAbs1  = uniAbs0 + chanCount - 1;

        uint32_t ov0 = max(portAbs0, uniAbs0);
        uint32_t ov1 = min(portAbs1, uniAbs1);
        if (ov0 > ov1) continue;

        uint32_t copyLen  = ov1 - ov0 + 1;
        uint32_t uniOff   = ov0 - uniAbs0;
        uint32_t portOff  = ov0 - portAbs0;

        memcpy(rawBuf[port] + portOff, chanData + uniOff, copyLen);
    }

    // DMX output fill
    if (cfg.dmxEnabled) {
        uint32_t dmxAbs0 = cfg.dmxStartCh - 1;
        uint32_t dmxAbs1 = dmxAbs0 + 511;
        uint32_t uniAbs0 = (uint32_t)(universe - cfg.uniStart) * cfg.uniSize;
        uint32_t uniAbs1 = uniAbs0 + chanCount - 1;
        uint32_t ov0 = max(dmxAbs0, uniAbs0);
        uint32_t ov1 = min(dmxAbs1, uniAbs1);
        if (ov0 <= ov1)
            memcpy(dmxBuf + (ov0 - dmxAbs0), chanData + (ov0 - uniAbs0), ov1 - ov0 + 1);
    }

    g_lastPacket = millis();
    g_e131Packets++;
}

// ── DDP packet parsing ────────────────────────────────────────────────────────

static void parseDDP() {
    int pktLen = ddpUdp.parsePacket();
    if (pktLen < 10) { ddpUdp.clear(); return; }
    int len = ddpUdp.read(ddpBuf, sizeof(ddpBuf));
    ddpUdp.clear();

    uint8_t  flags  = ddpBuf[0];
    uint8_t  type   = ddpBuf[2];
    uint32_t offset = ((uint32_t)ddpBuf[4] << 24) | ((uint32_t)ddpBuf[5] << 16) |
                      ((uint32_t)ddpBuf[6] << 8)  |  ddpBuf[7];
    uint16_t dlen   = ((uint16_t)ddpBuf[8] << 8)  |  ddpBuf[9];

    // Version 1 data packets only: not queries (0x02) or replies (0x04). PUSH
    // (0x01) marks the last packet of a frame, so it is not required here;
    // every packet carries pixel data.
    if ((flags & 0xC0) != 0x40) return;
    if (flags & 0x06) return;
    // Data type: xLights and FPP send 0 (undefined), the DDP spec's RGB 8-bit
    // is 0x0B, and older SB tools sent 0x01. Anything else isn't RGB pixels.
    if (type != 0x00 && type != 0x01 && type != 0x0B) return;

    int hdr = (flags & 0x10) ? 14 : 10;   // TIMECODE flag adds 4 header bytes
    if (len <= hdr) return;
    if (hdr + dlen > len) dlen = (uint16_t)(len - hdr);
    if (dlen == 0) return;
    const uint8_t *data = &ddpBuf[hdr];

    uint32_t pktAbs0 = offset;
    uint32_t pktAbs1 = offset + dlen - 1;

    for (int port = 0; port < NUM_PORTS; port++) {
        uint32_t portAbs0 = cfg.ports[port].startChannel - 1;
        uint32_t portAbs1 = portAbs0 + (uint32_t)cfg.ports[port].pixelCount * 3 - 1;

        uint32_t ov0 = max(portAbs0, pktAbs0);
        uint32_t ov1 = min(portAbs1, pktAbs1);
        if (ov0 > ov1) continue;

        uint32_t copyLen = ov1 - ov0 + 1;
        uint32_t pktOff  = ov0 - pktAbs0;
        uint32_t portOff = ov0 - portAbs0;

        memcpy(rawBuf[port] + portOff, data + pktOff, copyLen);
    }

    // DMX output fill
    if (cfg.dmxEnabled) {
        uint32_t dmxAbs0 = cfg.dmxStartCh - 1;
        uint32_t dmxAbs1 = dmxAbs0 + 511;
        uint32_t ov0 = max(dmxAbs0, pktAbs0);
        uint32_t ov1 = min(dmxAbs1, pktAbs1);
        if (ov0 <= ov1)
            memcpy(dmxBuf + (ov0 - dmxAbs0), data + (ov0 - pktAbs0), ov1 - ov0 + 1);
    }

    g_lastPacket = millis();
    g_ddpPackets++;
}

// ── ADC ───────────────────────────────────────────────────────────────────────

static uint32_t s_adcTimer = 0;

static uint32_t oversample(int pin) {
    uint32_t sum = 0;
    for (int i = 0; i < ADC_SAMPLES; i++) sum += analogReadMilliVolts(pin);
    return sum / ADC_SAMPLES;
}

void readADC() {
    uint32_t now = millis();
    if (now - s_adcTimer < 500) return;
    s_adcTimer = now;
    g_vin1_mv = oversample(VIN1_PIN) * VIN_DIV_NUM / VIN_DIV_DEN;
    g_vin2_mv = oversample(VIN2_PIN) * VIN_DIV_NUM / VIN_DIV_DEN;
}

void setupADC() {
    analogReadResolution(12);
    analogSetAttenuation(ADC_11db);
    g_vin1_mv = oversample(VIN1_PIN) * VIN_DIV_NUM / VIN_DIV_DEN;
    g_vin2_mv = oversample(VIN2_PIN) * VIN_DIV_NUM / VIN_DIV_DEN;
}

// ── Buttons ───────────────────────────────────────────────────────────────────

static bool     s_b1Prev = false;   // pressed = true
static bool     s_b2Prev = false;
static uint32_t s_b1Down = 0;
static uint32_t s_b1Rep  = 0;
static uint32_t s_b2Down = 0;
static bool     s_b2Consumed = false;   // BTN2 long-press-to-enter consumed this hold

static uint8_t  s_portCycle = 0;        // active port in the port-cycle test (mode 5)
static uint32_t s_portCycleTimer = 0;

static const char* testModeName() {
    switch (g_testMode) {
        case 1: return "RED";
        case 2: return "GREEN";
        case 3: return "BLUE";
        case 4: return "RAINBOW";
        case 5: return "PORTS";
        case 6: return "WHITE";
        case 7: return "PORT";
        case 8: return "COUNT";
        case 9: return "CYCLE1S";
        default: return "OFF";
    }
}

void setupButtons() {
    pinMode(BTN1_PIN, INPUT_PULLUP);
    pinMode(BTN2_PIN, INPUT_PULLUP);
}

void checkButtons() {
    uint32_t now = millis();
    bool b1 = (digitalRead(BTN1_PIN) == LOW);   // active-LOW
    bool b2 = (digitalRead(BTN2_PIN) == LOW);

    // ── BTN1: cycle test modes (normal) / change value (in menu, hold-repeat) ──
    if (b1 && !s_b1Prev) {              // press edge
        s_b1Down = now;
        s_b1Rep  = now;
    }
    if (b1 && netMenu.active() &&       // hold-to-repeat value change in the menu
        (now - s_b1Down) >= REPEAT_DELAY_MS && (now - s_b1Rep) >= REPEAT_RATE_MS) {
        s_b1Rep = now;
        netMenu.change();
        updateOLED();
    }
    if (!b1 && s_b1Prev) {              // release edge
        uint32_t held = now - s_b1Down;
        if (held >= BTN_DEBOUNCE_MS) {
            if (netMenu.active()) {
                if (held < REPEAT_DELAY_MS) { netMenu.change(); updateOLED(); }  // tap = one step
            } else {
                // OFF→RED→GREEN→BLUE→RAINBOW→PORTS→OFF (WHITE/PORT are web-only)
                g_testMode = g_testMode >= 5 ? 0 : g_testMode + 1;
                Serial.printf("Test mode: %s\n", testModeName());
                updateOLED();
            }
        }
    }
    g_b1HeldMs = b1 ? (now - s_b1Down) : 0;   // diagnostic
    s_b1Prev = b1;

    // ── BTN2: long-press opens the menu; tap stops test / advances field ──
    if (b2 && !s_b2Prev) {             // press edge
        s_b2Down = now;
        s_b2Consumed = false;
    }
    if (b2 && !netMenu.active() &&      // long-press opens the OLED network menu
        !s_b2Consumed && (now - s_b2Down) >= LONGPRESS_MS) {
        netMenu.enter();
        s_b2Consumed = true;           // suppress the tap action on release
        updateOLED();
    }
    if (!b2 && s_b2Prev) {             // release edge
        uint32_t held = now - s_b2Down;
        if (!s_b2Consumed && held >= BTN_DEBOUNCE_MS) {
            if (netMenu.active()) {
                netMenu.next();                    // advance field / commit
            } else {
                g_testMode = 0;                    // stop test pattern
                memset(rawBuf, 0, sizeof(rawBuf));
                parlio.show(rawBuf, cfg);
                Serial.println("Test mode: OFF");
            }
            updateOLED();
        }
        s_b2Consumed = false;
    }
    s_b2Prev = b2;
}

// ── Test pattern ──────────────────────────────────────────────────────────────

static uint8_t s_hue = 0;

// Simple full-saturation HSV → RGB
static void hsv2rgb(uint8_t h, uint8_t v, uint8_t &r, uint8_t &g, uint8_t &b) {
    uint8_t region = h / 43;
    uint8_t rem    = (uint8_t)((h % 43) * 6);
    uint8_t q = (uint8_t)((uint16_t)v * (255 - rem) >> 8);
    uint8_t t = (uint8_t)((uint16_t)v * rem >> 8);
    switch (region) {
        case 0: r=v; g=t; b=0; break;
        case 1: r=q; g=v; b=0; break;
        case 2: r=0; g=v; b=t; break;
        case 3: r=0; g=q; b=v; break;
        case 4: r=t; g=0; b=v; break;
        default:r=v; g=0; b=q; break;
    }
}

void applyTestPattern() {
    // Mode 5: light one port at a time for PORT_CYCLE_MS, cycling all ports.
    // Odd port numbers (1,3,5,…) red, even (2,4,6,…) blue.
    if (g_testMode == 5) {
        uint32_t now = millis();
        if (now - s_portCycleTimer >= PORT_CYCLE_MS) {
            s_portCycleTimer = now;
            s_portCycle = (s_portCycle + 1) % NUM_PORTS;
        }
        g_testPort = s_portCycle;
        for (int port = 0; port < NUM_PORTS; port++) {
            uint8_t r = 0, b = 0;
            if (port == s_portCycle) {
                if (port % 2 == 0) r = 255;   // port 1,3,5,… (odd number) → red
                else               b = 255;   // port 2,4,6,… (even number) → blue
            }
            int pixN = cfg.ports[port].pixelCount;
            for (int px = 0; px < pixN; px++) {
                rawBuf[port][px * 3 + 0] = r;
                rawBuf[port][px * 3 + 1] = 0;
                rawBuf[port][px * 3 + 2] = b;
            }
        }
        return;
    }

    // Mode 9: like mode 5, but PORT_CYCLE_FAST_MS per port, and port 1 is
    // always blue (so it's the one port you can tell apart at a glance)
    // while every other port cycles through red.
    if (g_testMode == 9) {
        uint32_t now = millis();
        if (now - s_portCycleTimer >= PORT_CYCLE_FAST_MS) {
            s_portCycleTimer = now;
            s_portCycle = (s_portCycle + 1) % NUM_PORTS;
        }
        g_testPort = s_portCycle;
        for (int port = 0; port < NUM_PORTS; port++) {
            uint8_t r = 0, b = 0;
            if (port == s_portCycle) {
                if (port == 0) b = 255;   // port 1 → blue
                else           r = 255;   // every other port → red
            }
            int pixN = cfg.ports[port].pixelCount;
            for (int px = 0; px < pixN; px++) {
                rawBuf[port][px * 3 + 0] = r;
                rawBuf[port][px * 3 + 1] = 0;
                rawBuf[port][px * 3 + 2] = b;
            }
        }
        return;
    }

    // Mode 8: port N lights its first N pixels white, the rest stay dark -
    // count the lit pixels on a port to read off its number.
    if (g_testMode == 8) {
        for (int port = 0; port < NUM_PORTS; port++) {
            int pixN = cfg.ports[port].pixelCount;
            int lit = port + 1;
            for (int px = 0; px < pixN; px++) {
                uint8_t v = (px < lit) ? 255 : 0;
                rawBuf[port][px * 3 + 0] = v;
                rawBuf[port][px * 3 + 1] = v;
                rawBuf[port][px * 3 + 2] = v;
            }
        }
        return;
    }

    for (int port = 0; port < NUM_PORTS; port++) {
        int pixN = cfg.ports[port].pixelCount;
        for (int px = 0; px < pixN; px++) {
            uint8_t r = 0, g = 0, b = 0;
            switch (g_testMode) {
                case 1: r = 255; break;
                case 2: g = 255; break;
                case 3: b = 255; break;
                case 4: hsv2rgb(s_hue + (uint8_t)(px * 8), 200, r, g, b); break;
                case 6: r = g = b = 255; break;
                case 7:
                    if (port == g_testSinglePort) {
                        r = (uint8_t)(g_testColor >> 16);
                        g = (uint8_t)(g_testColor >> 8);
                        b = (uint8_t)g_testColor;
                    }
                    break;
            }
            rawBuf[port][px * 3 + 0] = r;
            rawBuf[port][px * 3 + 1] = g;
            rawBuf[port][px * 3 + 2] = b;
        }
    }
    if (g_testMode == 4) s_hue++;
}

// ── Power-up LED test ─────────────────────────────────────────────────────────

void powerUpTest() {
    const uint8_t colors[3][3] = {{255,0,0},{0,255,0},{0,0,255}};
    for (auto &c : colors) {
        for (int port = 0; port < NUM_PORTS; port++) {
            for (int px = 0; px < cfg.ports[port].pixelCount; px++) {
                rawBuf[port][px*3+0] = c[0];
                rawBuf[port][px*3+1] = c[1];
                rawBuf[port][px*3+2] = c[2];
            }
        }
        parlio.show(rawBuf, cfg);
        delay(500);
    }
    memset(rawBuf, 0, sizeof(rawBuf));
    parlio.show(rawBuf, cfg);
}

// ── Web server ────────────────────────────────────────────────────────────────

void setupWebServer() {
    web.on("/api/status", HTTP_GET, get_status);
    web.on("/api/config", HTTP_GET, api_config_get);
    web.on("/api/time",   HTTP_POST, api_time_post);

    web.on("/api/config", HTTP_POST,
        [](AsyncWebServerRequest *req) {},
        nullptr,
        api_config_post);

    web.on("/api/reboot", HTTP_POST, api_reboot);
#if HW_VERSION == 3
    web.on("/api/wifi", HTTP_GET, api_wifi_get);
#endif

    web.on("/api/ota/firmware",   HTTP_POST, api_ota_complete, api_ota_firmware_upload);
    web.on("/api/ota/filesystem", HTTP_POST, api_ota_complete, api_ota_filesystem_upload);
    web.on("/api/files",          HTTP_POST, api_files_complete, api_files_upload);
    web.on("/api/sd/format",      HTTP_POST, api_sd_format);
    web.on("/api/sd/files",       HTTP_GET,  api_sd_files);
    web.on("/api/sd/download",    HTTP_GET,  api_sd_download);
    web.on("/api/sd/delete",      HTTP_POST, api_sd_delete);
    web.on("/api/test",           HTTP_POST, api_test);
    web.on("/api/trigger",        HTTP_POST, api_trigger);

    web.on("/api/play", HTTP_POST,
        [](AsyncWebServerRequest *req) {},
        nullptr,
        api_play);
    web.on("/api/stop", HTTP_POST, api_stop);

    web.serveStatic("/", LittleFS, "/").setDefaultFile("index.html");

    web.onNotFound([](AsyncWebServerRequest *req) {
        req->send(404, "text/plain", "Not found");
    });

    web.begin();
    Serial.println("Web server started on port 80");
}

// ── setup / loop ──────────────────────────────────────────────────────────────

void setup() {
    Serial.begin(115200);
    Serial.println("\nSBPixel16 starting...");

    if (!LittleFS.begin(true)) {
        Serial.println("LittleFS mount failed — formatting");
        LittleFS.format();
        LittleFS.begin();
    }

    loadConfig();
    setupOLED();
    setupADC();
    setupButtons();
    setupTriggers();
    setupParlio();         // PARLIO must init first and unobstructed
    setupDmx();
    // Mount the microSD at boot, right after PARLIO. Early mount (in setup, not
    // lazily in the loop) is what actually works on this board; PARLIO initializes
    // first so it keeps its DMA. Gives SD status in the web UI and enables FSEQ.
    fseq.begin();
    loadConfigFromSD();    // optional /config.json on the card overrides LittleFS
    showClock.begin(cfg.rtcType, cfg.tz);  // RTC shares the OLED's I2C bus
    powerUpTest();
    setupEthernet();
#if HW_VERSION == 3
    wifiNet.begin(cfg, g_hostname);    // in the background; after Ethernet, which sets the name
#endif
    setupWebServer();

    Serial.println("Setup complete");
}

// What the FSEQ player should do now. Only FSEQ mode has a schedule; with it
// off the show loops forever and the time doesn't matter.
static uint8_t currentShowState() {
    if (cfg.protocol != PROTO_FSEQ || !cfg.schedEnabled) return SHOW_ALWAYS;
    if (!showClock.valid()) return cfg.playNoTime ? SHOW_NOTIME_ON : SHOW_NOTIME_OFF;
    time_t now = time(nullptr);
    struct tm t;
    localtime_r(&now, &t);
    return scheduleActive(t, cfg.schedStart, cfg.schedEnd, cfg.schedDays) ? SHOW_ON : SHOW_OFF;
}

// A trigger input wants [path] played once, over whatever is showing.
static bool playTriggeredFseq(const String &path) {
    fseq.begin();
    return fseq.playOnce(path);
}

// A trigger input wants to start a playlist: [count] entries played once in
// order, or looping forever if [repeat], over whatever is showing.
static bool playTriggeredPlaylist(const String *paths, int count, bool repeat) {
    fseq.begin();
    return fseq.playList(paths, count, repeat);
}

// POST /api/stop wants to end whatever a trigger (or /api/play) started early.
static void stopTriggeredFseq() {
    fseq.stopOneShot();
}

// While a triggered sequence plays, E1.31 / DDP packets are read and dropped
// so they neither draw over it nor pile up in the socket.
static void dropInput() {
    if (!netUp()) return;
    for (int i = 0; i < 64 && e131Udp.parsePacket() > 0; i++) e131Udp.clear();
    for (int i = 0; i < 64 && ddpUdp.parsePacket() > 0; i++) ddpUdp.clear();
}

static uint32_t s_refreshTimer = 0;
static uint32_t s_frameCount   = 0;
static uint32_t s_fpsTimer     = 0;

void loop() {
    uint32_t now = millis();

    // File delete requested via POST /api/sd/delete (here so the player can
    // close the file first if it's playing it). Quick, and only touches the SD
    // card, so it doesn't wait out the upload pause below.
    if (g_sdDeletePending) {
        fseq.deleteFile(String(g_sdDeletePath));
        g_sdDeletePending = false;
    }
    // An upload finished (POST /api/files): swap it in, same reasons.
    if (g_sdInstallPending) {
        g_sdInstallOk      = fseq.installFile(g_sdInstallPath + ".part", g_sdInstallPath);
        g_sdInstallPending = false;
    }

    // While an OTA upload is running, hand the CPU + flash bus to the async
    // web-server task: skip pixel rendering entirely and just yield. Cleared
    // by a timeout if the upload aborts without a final chunk.
    if (g_otaActive) {
        if (now - g_otaLastMs > 5000) g_otaActive = false;
        else { fppSync.discard(); delay(2); return; }
    }

    // SD format requested via POST /api/sd/format. Runs here, not in the web
    // task, because it blocks for seconds; pixel output pauses meanwhile.
    if (g_sdFormatState == SDFMT_RUNNING) {
        g_sdFormatState = fseq.formatCard() ? SDFMT_OK : SDFMT_FAILED;
        return;
    }

    if (netUp()) discovery.poll();

    // Into or out of FPP remote mode: close what was playing and go dark.
    static uint8_t s_prevProtocol = cfg.protocol;
    if (cfg.protocol != s_prevProtocol) {
        if (cfg.protocol == PROTO_FPP || s_prevProtocol == PROTO_FPP) {
            fseq.rest();
            g_fppMissing[0] = 0;
            memset(rawBuf, 0, sizeof(rawBuf));
            memset(dmxBuf, 0, sizeof(dmxBuf));
        }
        s_prevProtocol = cfg.protocol;
    }
    // FPP discovery (every mode) and sync packets (remote mode).
    if (netUp() && fppSync.poll(fseq, cfg, netIP(), g_hostname) &&
        g_testMode == 0 && !fseq.oneShot()) {
        memset(rawBuf, 0, sizeof(rawBuf));
        memset(dmxBuf, 0, sizeof(dmxBuf));
    }
    showClock.loop();
    if (g_clockReconfig) {             // time zone / NTP server changed
        g_clockReconfig = false;
        showClock.setTimeZone(cfg.tz);
        if (netUp()) showClock.startNtp(cfg.ntpServer, cfg.tz);
    }
    checkButtons();
    checkTriggers();
    netMenu.tick();
    g_menuActive = netMenu.active();

    // Test mode changed (button or POST /api/test): restart the port cycle,
    // and blank the pixels when a test ends so no pattern is left behind.
    static uint8_t s_prevTestMode = 0;
    if (g_testMode != s_prevTestMode) {
        if (g_testMode == 5 || g_testMode == 9) { s_portCycle = 0; s_portCycleTimer = now; }
        if (g_testMode == 0) memset(rawBuf, 0, sizeof(rawBuf));
        s_prevTestMode = g_testMode;
        updateOLED();
    }
    readADC();

    // A triggered sequence just ended: go dark until the show (or the next
    // packet) draws again, so its last frame isn't left lit.
    static bool s_wasOneShot = false;
    if (s_wasOneShot && !fseq.oneShot()) {
        memset(rawBuf, 0, sizeof(rawBuf));
        memset(dmxBuf, 0, sizeof(dmxBuf));
    }
    s_wasOneShot = fseq.oneShot();

    if (g_testMode == 0) {
        if (fseq.oneShot()) {
            fseq.tick(rawBuf, cfg, dmxBuf);   // a trigger input's sequence, over everything
            dropInput();
        } else if (cfg.protocol == PROTO_FSEQ) {
            fseq.begin();      // lazy mount on first FSEQ use (no-op after first)
            // The schedule: outside its window the show rests, dark, and the
            // next window starts again at the first sequence.
            static bool s_resting = false;
            if (showPlays(g_showState)) {
                s_resting = false;
                fseq.tick(rawBuf, cfg, dmxBuf);
            } else if (!s_resting) {
                s_resting = true;
                fseq.rest();
                memset(rawBuf, 0, sizeof(rawBuf));
                memset(dmxBuf, 0, sizeof(dmxBuf));
            }
        } else if (cfg.protocol == PROTO_FPP) {
            // Dark whenever the FPP player has nothing playing.
            static bool s_remoteLit = false;
            bool lit = fseq.remoteTick(rawBuf, cfg, dmxBuf);
            if (s_remoteLit && !lit) {
                memset(rawBuf, 0, sizeof(rawBuf));
                memset(dmxBuf, 0, sizeof(dmxBuf));
            }
            s_remoteLit = lit;
        } else if (netUp()) {
            if (cfg.protocol == PROTO_E131) parseE131();
            else                            parseDDP();
        }
    }

    if (now - s_refreshTimer >= REFRESH) {
        s_refreshTimer = now;

        if (g_testMode > 0) {
            applyTestPattern();
        } else if (g_lastPacket && (now - g_lastPacket) > DATA_TIMEOUT && !fseq.oneShot()) {
            memset(rawBuf, 0, sizeof(rawBuf));
            g_lastPacket = 0;
        }

        parlio.show(rawBuf, cfg);
        if (cfg.dmxEnabled) dmx.send(dmxBuf, cfg.dmxChannels);
        s_frameCount++;
    }

    if (now - s_fpsTimer >= 1000) {
        g_showState  = currentShowState();
        g_fps        = s_frameCount;
        s_frameCount = 0;
        s_fpsTimer   = now;
        updateOLED();
    }
}
