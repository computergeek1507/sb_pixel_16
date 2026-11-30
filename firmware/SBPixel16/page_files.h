#pragma once
#include <SD_MMC.h>
#include "SBPixel16.h"

// POST /api/files?path=/sequences/show.fseq  (multipart, one file)
//
// Writes a file to the microSD card, so tools (SB Show Builder) can update a
// show over the network instead of moving the card. Only these paths are
// accepted:
//   /config.json            (read by loadConfigFromSD() at every boot)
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
    if (SD_MMC.exists(g_upPath) && !SD_MMC.remove(g_upPath)) {
        SD_MMC.remove(part);
        filesSendError(req, 500, "could not replace file (in use?)");
        return;
    }
    if (!SD_MMC.rename(part, g_upPath)) { filesSendError(req, 500, "rename failed"); return; }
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
        if (!g_sdMounted || !filesAllowedPath(g_upPath)) {
            g_upFailed = true;
            if (!filesAllowedPath(g_upPath)) g_upPath = "";
            return;
        }
        if (g_upPath.startsWith("/sequences/") && !SD_MMC.exists("/sequences"))
            SD_MMC.mkdir("/sequences");
        g_upFile = SD_MMC.open(g_upPath + ".part", FILE_WRITE);
        if (!g_upFile) { g_upFailed = true; return; }
    }
    if (g_upFailed || !g_upFile) return;
    if (len && g_upFile.write(data, len) != len) {
        g_upFailed = true;
        g_upFile.close();
        SD_MMC.remove(g_upPath + ".part");
        return;
    }
    if (final) g_upFile.close();
}
