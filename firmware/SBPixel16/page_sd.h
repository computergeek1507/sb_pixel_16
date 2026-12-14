#pragma once
#include "sd_card.h"
#include "fseq_player.h"

// GET /api/sd/files — what's on the microSD card.
//
// {"mounted":true,"state":"4bit","totalMB":59700,"freeMB":59650,
//  "config":{"present":true,"size":812},
//  "dir":"/sequences","playing":"/sequences/show.fseq",
//  "files":[{"path":"/sequences/show.fseq","size":1234567,"fseq":true,
//            "playable":true,"frames":2400,"stepMs":25,"durationMs":60000,
//            "channels":1530,"frameSize":1530,"ranges":1,"compression":0},
//           {"path":"/sequences/notes.txt","size":42,"fseq":false}, ...]}
//
// Lists the sequence folder (or the card root when it has none — the same
// place the player looks), reading each .fseq header. Not-playable files
// carry "problem" with the reason. At most FSEQ_MAX_FILES entries.

static void sdJsonStr(AsyncResponseStream *out, const char *s) {
    out->print('"');
    for (; *s; s++) {
        char c = *s;
        if (c == '"' || c == '\\') { out->print('\\'); out->print(c); }
        else if ((uint8_t)c < 0x20) out->print(' ');
        else out->print(c);
    }
    out->print('"');
}

void api_sd_files(AsyncWebServerRequest *req) {
    AsyncResponseStream *out = req->beginResponseStream("application/json");
    out->printf("{\"mounted\":%s,\"state\":", g_sdMounted ? "true" : "false");
    sdJsonStr(out, g_sdError);

    if (!g_sdMounted || g_sdFormatState == SDFMT_RUNNING) {
        out->print(",\"files\":[]}");
        req->send(out);
        return;
    }

    uint64_t total = 0, freeB = 0;
    esp_vfs_fat_info(SD_MOUNT_POINT, &total, &freeB);
    out->printf(",\"totalMB\":%lu,\"freeMB\":%lu",
                (unsigned long)(total / (1024ULL * 1024ULL)),
                (unsigned long)(freeB / (1024ULL * 1024ULL)));

    File cfgFile = SDCard.open(SD_CONFIG_FILE, FILE_READ);
    if (cfgFile) {
        out->printf(",\"config\":{\"present\":true,\"size\":%lu}", (unsigned long)cfgFile.size());
        cfgFile.close();
    } else {
        out->printf(",\"config\":{\"present\":false,\"used\":%s}",
                    SDCard.exists(SD_CONFIG_USED) ? "true" : "false");
    }

    const char *dirPath = FSEQ_DIR;
    File dir = SDCard.open(dirPath);
    if (!dir || !dir.isDirectory()) {
        if (dir) dir.close();
        dirPath = "/";
        dir = SDCard.open(dirPath);
    }
    out->print(",\"dir\":");
    sdJsonStr(out, dirPath);
    out->print(",\"playing\":");
    sdJsonStr(out, g_fseqName);

    out->print(",\"files\":[");
    int n = 0;
    if (dir) {
        for (File f = dir.openNextFile(); f && n < FSEQ_MAX_FILES; f = dir.openNextFile()) {
            if (f.isDirectory()) { f.close(); continue; }
            const char *p = f.path();
            if (n++) out->print(',');
            out->print("{\"path\":");
            sdJsonStr(out, (p && *p) ? p : f.name());
            out->printf(",\"size\":%lu", (unsigned long)f.size());

            String lower = String(f.name()); lower.toLowerCase();
            if (!lower.endsWith(".fseq")) {
                out->print(",\"fseq\":false}");
                f.close();
                continue;
            }
            FseqInfo info;
            bool ok = FseqPlayer::describe(f, info);
            out->printf(",\"fseq\":true,\"playable\":%s", ok ? "true" : "false");
            if (info.frameCount) {
                out->printf(",\"frames\":%lu,\"stepMs\":%u,\"durationMs\":%lu"
                            ",\"channels\":%lu,\"frameSize\":%lu,\"ranges\":%u,\"compression\":%u",
                            (unsigned long)info.frameCount, info.stepMs,
                            (unsigned long)((uint64_t)info.frameCount * info.stepMs),
                            (unsigned long)info.channels, (unsigned long)info.frameSize,
                            info.rangeCount, info.compression);
            }
            if (!ok) { out->print(",\"problem\":"); sdJsonStr(out, info.problem); }
            out->print('}');
            f.close();
        }
        dir.close();
    }
    out->print("]}");
    req->send(out);
}

// POST /api/sd/delete?path=/sequences/show.fseq
//
// Deletes one file: anything directly in the sequence folder or the card root
// (sequences, leftover .part uploads, config.json). Folders can't be deleted.
// The delete runs in loop() — the player must close the file first if it's
// playing it — so this returns 202; re-read /api/sd/files to see the result.

static bool sdDeletablePath(const String &p) {
    String name;
    if (p.startsWith("/sequences/")) name = p.substring(strlen("/sequences/"));
    else if (p.startsWith("/"))      name = p.substring(1);
    else return false;
    return name.indexOf('/') < 0 && filesSafeName(name);
}

// GET /api/sd/download?path=/sequences/show.fseq
//
// Sends one file from the card as an attachment: anything directly in the
// sequence folder or the card root (the files /api/sd/files lists). Streamed
// from the card by the web task while the show keeps playing.
void api_sd_download(AsyncWebServerRequest *req) {
    String path = req->hasParam("path") ? req->getParam("path")->value() : String();
    if (!g_sdMounted)                     { filesSendError(req, 503, "no SD card"); return; }
    if (g_sdFormatState == SDFMT_RUNNING) { filesSendError(req, 409, "format running"); return; }
    if (!sdDeletablePath(path))           { filesSendError(req, 400, "bad path"); return; }
    File f = SDCard.open(path, FILE_READ);
    if (!f)              { filesSendError(req, 404, "no such file"); return; }
    bool dir = f.isDirectory();
    f.close();
    if (dir)             { filesSendError(req, 400, "is a folder"); return; }
    req->send(req->beginResponse(SDCard, path, "application/octet-stream", true));
}

void api_sd_delete(AsyncWebServerRequest *req) {
    String path = req->hasParam("path") ? req->getParam("path")->value() : String();
    if (!g_sdMounted)                     { filesSendError(req, 503, "no SD card"); return; }
    if (g_sdFormatState == SDFMT_RUNNING) { filesSendError(req, 409, "format running"); return; }
    if (g_sdDeletePending)                { filesSendError(req, 409, "a delete is still running"); return; }
    if (!sdDeletablePath(path) || path.length() >= sizeof(g_sdDeletePath)) {
        filesSendError(req, 400, "bad path"); return;
    }
    File f = SDCard.open(path, FILE_READ);
    if (!f)              { filesSendError(req, 404, "no such file"); return; }
    if (f.isDirectory()) { f.close(); filesSendError(req, 400, "is a folder"); return; }
    f.close();
    if (g_upFile)        { filesSendError(req, 409, "file upload in progress"); return; }

    strncpy(g_sdDeletePath, path.c_str(), sizeof(g_sdDeletePath) - 1);
    g_sdDeletePath[sizeof(g_sdDeletePath) - 1] = 0;
    g_sdDeletePending = true;              // loop() picks this up
    req->send(202, "application/json", "{\"ok\":true}");
}
