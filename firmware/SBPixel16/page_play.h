#pragma once

// POST /api/play {"file":"name.fseq"} - plays one sequence from FSEQ_DIR
// once, over whatever is showing (the loop, E1.31/DDP, or FPP remote); the
// interrupted thing resumes once it ends. Firing again while it plays starts
// it over. Same body and semantics as SB Player's own /api/play, so a button
// box (or anything else) can target either controller identically.
//
// POST /api/stop - ends a triggered play early. No effect if nothing
// triggered is playing (the loop, E1.31/DDP etc. are not affected).

static bool playTriggeredFseq(const String &path);   // defined in the .ino
static void stopTriggeredFseq();                      // defined in the .ino

void api_play(AsyncWebServerRequest *request, uint8_t *data, size_t len,
              size_t index, size_t total)
{
    static String body;
    if (index == 0) body = "";
    body += String((char*)data, len);
    if (index + len < total) return;  // wait for full body

    JsonDocument doc;
    if (deserializeJson(doc, body) || !doc["file"].is<const char*>()) {
        request->send(400, "application/json", "{\"error\":\"missing file\"}");
        return;
    }
    String path = String(FSEQ_DIR "/") + doc["file"].as<const char*>();
    if (!playTriggeredFseq(path)) {
        request->send(500, "application/json", "{\"error\":\"can't play that file\"}");
        return;
    }
    request->send(200, "application/json", "{\"ok\":true}");
}

void api_stop(AsyncWebServerRequest *request) {
    stopTriggeredFseq();
    request->send(200, "application/json", "{\"ok\":true}");
}
