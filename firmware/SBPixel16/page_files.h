#pragma once
#include "sd_card.h"
#include "SBPixel16.h"

// POST /api/files?path=/sequences/show.fseq  (multipart, one file)
//
// Writes a file to the microSD card, so tools (SB Show Builder, github.com/computergeek1507/sb_show_builder) can update a
// show over the network instead of moving the card. Only these paths are
// accepted:
//   /config.json            (applied by loadConfigFromSD() at the next boot, then
//                            renamed to /config_old.json)
//   /sequences/<name>.fseq
// The data goes to <path>.part first and replaces <path> only when the whole
// upload arrived. Pixel output pauses during the upload (g_otaActive), and the
// client should reboot the controller afterwards (POST /api/reboot) so the
// sequence list and config are re-read.
//
// AsyncTCP has no backpressure: clients should pace large uploads (SB Show
// Builder sends at most 256 KB/s).

static File   g_upFile;
static String g_upPath;
static bool   g_upFailed = false;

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
    return false;
}

static void filesSendError(AsyncWebServerRequest *req, int code, const char *msg) {
    req->send(code, "application/json", String("{\"error\":\"") + msg + "\"}");
}

// Called once the whole request has been received.
void api_files_complete(AsyncWebServerRequest *req) {
    if (!g_sdMounted)                 { filesSendError(req, 503, "no SD card"); return; }
    if (g_upFailed || g_upPath.isEmpty()) {
        filesSendError(req, 400, g_upPath.isEmpty() ? "bad path" : "write failed");
        return;
    }
    String part = g_upPath + ".part";
    if (SDCard.exists(g_upPath) && !SDCard.remove(g_upPath)) {
        SDCard.remove(part);
        filesSendError(req, 500, "could not replace file (in use?)");
        return;
    }
    if (!SDCard.rename(part, g_upPath)) { filesSendError(req, 500, "rename failed"); return; }
    Serial.printf("SD: wrote %s\n", g_upPath.c_str());
    g_upPath = "";
    req->send(200, "application/json", "{\"ok\":true}");
}

void api_files_upload(AsyncWebServerRequest *req, const String &filename,
                      size_t index, uint8_t *data, size_t len, bool final)
{
    g_otaActive = true;          // pause pixel rendering (see loop())
    g_otaLastMs = millis();

    if (index == 0) {
        if (g_upFile) g_upFile.close();
        g_upFailed = false;
        g_upPath   = req->hasParam("path") ? req->getParam("path")->value() : "";
        if (!g_sdMounted || g_sdFormatState == SDFMT_RUNNING || !filesAllowedPath(g_upPath)) {
            g_upFailed = true;
            if (!filesAllowedPath(g_upPath)) g_upPath = "";
            return;
        }
        if (g_upPath.startsWith("/sequences/") && !SDCard.exists("/sequences"))
            SDCard.mkdir("/sequences");
        g_upFile = SDCard.open(g_upPath + ".part", FILE_WRITE);
        if (!g_upFile) { g_upFailed = true; return; }
    }
    if (g_upFailed || !g_upFile) return;
    if (len && g_upFile.write(data, len) != len) {
        g_upFailed = true;
        g_upFile.close();
        SDCard.remove(g_upPath + ".part");
        return;
    }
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
