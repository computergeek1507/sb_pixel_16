#pragma once
#include "sd_card.h"
#include "SBPixel16.h"

// POST /api/files?path=/sequences/show.fseq  (multipart, one file)
// POST /api/files?path=...&offset=N&total=T  (multipart, one piece of a file)
//
// Writes a file to the microSD card, so tools (SB Show Builder, github.com/computergeek1507/sb_show_builder) and the
// SD Card page can update a show over the network instead of moving the card.
// Only these paths are accepted:
//   /config.json            (applied by loadConfigFromSD() at the next boot, then
//                            renamed to /config_old.json)
//   /sequences/<name>.fseq
//   /playlists/<name>.json  (for a TRIG_PLAYLIST trigger input, see gpio_triggers.h)
// The data goes to <path>.part first and replaces <path> only when the whole
// file arrived; loop() swaps it in (closing it first if it's playing) and
// rescans the sequences, so a new sequence plays without a reboot. Pixel
// output pauses during the upload (g_otaActive).
//
// Without offset/total the request is the whole file. With them it is the
// piece starting at byte [offset] of a [total]-byte file: offset 0 starts
// <path>.part afresh, later pieces must start where the .part file ends
// (409 otherwise), and the piece that reaches [total] installs the file.
// Pieces answer {"ok":true,"received":N}.
//
// AsyncTCP has no backpressure: send large files in pieces (the SD Card page
// sends 32 KB at a time, each after the last was answered), or pace a
// whole-file upload (SB Show Builder sends at most 256 KB/s).

static File     g_upFile;
static String   g_upPath;
static bool     g_upFailed  = false;
static const char *g_upError = nullptr;   // why g_upFailed, for the reply
static uint32_t g_upOffset  = 0;          // where this request's data starts
static uint32_t g_upBytes   = 0;          // bytes this request wrote

// Swap a finished upload into place, done by loop() (see installFile()).
static String          g_sdInstallPath;
static volatile bool   g_sdInstallPending = false;
static volatile bool   g_sdInstallOk      = false;

static bool filesSafeName(const String &s) {
    if (s.isEmpty() || s.length() > 40) return false;
    for (size_t i = 0; i < s.length(); i++) {
        char c = s[i];
        if (!(isalnum((unsigned char)c) || c == '_' || c == '-' || c == ' ' || c == '.'))
            return false;
    }
    return s.indexOf("..") < 0;
}

static bool filesAllowedPath(const String &p) {
    if (p == "/config.json") return true;
    if (p.startsWith("/sequences/") && p.endsWith(".fseq"))
        return filesSafeName(p.substring(strlen("/sequences/")));
    if (p.startsWith("/playlists/") && p.endsWith(".json"))
        return filesSafeName(p.substring(strlen("/playlists/")));
    return false;
}

static void filesSendError(AsyncWebServerRequest *req, int code, const char *msg) {
    req->send(code, "application/json", String("{\"error\":\"") + msg + "\"}");
}

static uint32_t filesParam(AsyncWebServerRequest *req, const char *name, uint32_t dflt) {
    return req->hasParam(name) ? (uint32_t)strtoul(req->getParam(name)->value().c_str(), nullptr, 10)
                               : dflt;
}

// Called once the whole request has been received.
void api_files_complete(AsyncWebServerRequest *req) {
    if (!g_sdMounted)                 { filesSendError(req, 503, "no SD card"); return; }
    if (g_upFailed || g_upPath.isEmpty()) {
        int code = g_upError && strcmp(g_upError, "offset mismatch") == 0 ? 409 : 400;
        filesSendError(req, code, g_upPath.isEmpty() ? "bad path" : g_upError ? g_upError : "write failed");
        return;
    }
    uint32_t received = g_upOffset + g_upBytes;
    if (req->hasParam("total") && received < filesParam(req, "total", 0)) {
        req->send(200, "application/json",
                  String("{\"ok\":true,\"received\":") + received + "}");
        return;                                     // more pieces to come
    }

    // Whole file here: loop() swaps it in. Wait for it (a few ms; capped).
    g_sdInstallPath    = g_upPath;
    g_sdInstallOk      = false;
    g_sdInstallPending = true;
    for (int i = 0; i < 300 && g_sdInstallPending; i++) delay(10);
    if (g_sdInstallPending) { filesSendError(req, 503, "busy, try again"); return; }
    if (!g_sdInstallOk)     { filesSendError(req, 500, "could not replace file"); return; }
    Serial.printf("SD: wrote %s (%lu bytes)\n", g_upPath.c_str(), (unsigned long)received);
    g_upPath = "";
    req->send(200, "application/json", String("{\"ok\":true,\"received\":") + received + "}");
}

void api_files_upload(AsyncWebServerRequest *req, const String &filename,
                      size_t index, uint8_t *data, size_t len, bool final)
{
    g_otaActive = true;          // pause pixel rendering (see loop())
    g_otaLastMs = millis();

    if (index == 0) {
        if (g_upFile) g_upFile.close();
        g_upFailed = false;
        g_upError  = nullptr;
        g_upBytes  = 0;
        g_upOffset = filesParam(req, "offset", 0);
        g_upPath   = req->hasParam("path") ? req->getParam("path")->value() : "";
        if (!g_sdMounted || g_sdFormatState == SDFMT_RUNNING || !filesAllowedPath(g_upPath)) {
            g_upFailed = true;
            if (!filesAllowedPath(g_upPath)) g_upPath = "";
            return;
        }
        if (g_upPath.startsWith("/sequences/") && !SDCard.exists("/sequences"))
            SDCard.mkdir("/sequences");
        if (g_upPath.startsWith("/playlists/") && !SDCard.exists("/playlists"))
            SDCard.mkdir("/playlists");
        String part = g_upPath + ".part";
        if (g_upOffset && !SDCard.exists(part)) {  // appending would create it empty
            g_upFailed = true;
            g_upError  = "offset mismatch";
            return;
        }
        g_upFile = SDCard.open(part, g_upOffset ? FILE_APPEND : FILE_WRITE);
        if (!g_upFile) { g_upFailed = true; return; }
        if (g_upFile.size() != g_upOffset) {      // a piece went missing or repeated
            g_upFile.close();
            g_upFailed = true;
            g_upError  = "offset mismatch";
            return;
        }
    }
    if (g_upFailed || !g_upFile) return;
    if (len && g_upFile.write(data, len) != len) {
        g_upFailed = true;
        g_upError  = "write failed (card full?)";
        g_upFile.close();
        SDCard.remove(g_upPath + ".part");
        return;
    }
    g_upBytes += len;
    if (final) g_upFile.close();
}

// POST /api/sd/format?confirm=yes
//
// Erases the microSD card and creates a fresh FAT32 filesystem (MBR, 32 KB
// clusters) — the way to make an exFAT card usable, since exFAT isn't
// supported. Everything on the card is lost. The format itself runs in loop()
// (it blocks for seconds and must not run in the async web task); this returns
// 202 immediately. Poll /api/status: sdFormat goes "running" → "ok"/"failed".

void api_sd_format(AsyncWebServerRequest *req) {
    if (!req->hasParam("confirm") || req->getParam("confirm")->value() != "yes") {
        filesSendError(req, 400, "add ?confirm=yes — this erases the SD card");
        return;
    }
    if (g_sdFormatState == SDFMT_RUNNING) { filesSendError(req, 409, "format already running"); return; }
    if (g_upFile)                         { filesSendError(req, 409, "file upload in progress"); return; }
    g_sdFormatState = SDFMT_RUNNING;      // loop() picks this up
    req->send(202, "application/json", "{\"ok\":true,\"started\":true}");
}
