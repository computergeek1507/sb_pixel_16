#pragma once
#include "SBPixel16.h"

// ── ESPixelStick V4 compatibility shim ───────────────────────────────────────
// Emulates just enough of ESPixelStick V4's HTTP config API (GET/POST
// /conf/admininfo.json, /conf/input_config.json, /conf/output_config.json) for
// xLights to treat this board as an "ESPixelStick" controller when a user adds
// it by IP and uses "Upload Output Configuration" / "Upload Input Configuration".
// Multicast auto-discovery is NOT emulated — add the controller by IP in xLights.
//
// Schema reverse-engineered from xLights' own client, src-core/controllers/
// ESPixelStick.cpp (ESPixelStick::SetOutputsV4 / SetInputUniverses): each config
// file's content sits under a top-level key matching the file's base name
// ({"output_config": {...}}), and each "port" is an object keyed by a short id
// string ("0".."15") holding the active protocol id (port-level "type", an int)
// plus one sub-object per protocol id it supports, each with its own "type"
// (a string name) and settings. xLights only ever rewrites fields that already
// exist in the sub-object it fetched, so every field it might set must be
// present (with the right JSON type: string/int/float) in what we serve.

static const char *coOrderName(uint8_t co) {
    switch (co) {
        case CO_RGB: return "rgb";
        case CO_BGR: return "bgr";
        case CO_RBG: return "rbg";
        case CO_GBR: return "gbr";
        case CO_BRG: return "brg";
        default:     return "grb";   // CO_GRB
    }
}

static int coOrderFromName(const String &name) {
    if (name == "rgb") return CO_RGB;
    if (name == "bgr") return CO_BGR;
    if (name == "rbg") return CO_RBG;
    if (name == "gbr") return CO_GBR;
    if (name == "brg") return CO_BRG;
    if (name == "grb") return CO_GRB;
    return -1;   // unsupported (e.g. an RGBW order) — leave the port alone
}

// ── GET /conf/admininfo.json ─────────────────────────────────────────────────
// Only "version" is checked: xLights requires it present and starting with
// '4' to use this JSON config path instead of the older WebSocket one.

void api_esps_admininfo_get(AsyncWebServerRequest *request) {
    JsonDocument doc;
    JsonObject admin = doc["admin"].to<JsonObject>();
    admin["version"]   = "4.0.0";
    admin["BoardName"] = "SBPixel16";
    admin["arch"]      = "ESP32-P4";
    String out;
    serializeJson(doc, out);
    request->send(200, "application/json", out);
}

// ── GET /conf/output_config.json ─────────────────────────────────────────────
// Protocol id "0" = Disabled, "1" = this board's one pixel driver (WS2811-
// compatible — the actual chip is whatever the per-port wiring expects; xLights
// only cares that the name is in its ESPixelStick protocol list).

void api_esps_output_get(AsyncWebServerRequest *request) {
    JsonDocument doc;
    JsonObject out = doc["output_config"].to<JsonObject>();
    out["cfgver"]      = 4;
    out["MaxChannels"] = (uint32_t)NUM_PORTS * MAX_PIXELS * 3;

    JsonObject channels = out["channels"].to<JsonObject>();
    for (int i = 0; i < NUM_PORTS; i++) {
        JsonObject port = channels[String(i)].to<JsonObject>();
        port["type"] = 1;   // every physical port is wired; always the pixel driver

        JsonObject disabled = port["0"].to<JsonObject>();
        disabled["type"] = "Disabled";

        JsonObject pix = port["1"].to<JsonObject>();
        pix["type"]             = "WS2811";
        pix["pixel_count"]      = cfg.ports[i].pixelCount;
        pix["color_order"]      = coOrderName(cfg.ports[i].colorOrder);
        pix["brightness"]       = cfg.ports[i].brightness;
        pix["gamma"]            = 1.0;
        pix["group_size"]       = cfg.ports[i].grouping;
        pix["prependnullcount"] = cfg.ports[i].nullPixels;
        pix["appendnullcount"]  = 0;
        pix["zig_size"]         = 1;
    }
    String json;
    serializeJson(doc, json);
    request->send(200, "application/json", json);
}

// ── GET /conf/input_config.json ──────────────────────────────────────────────
// One input channel ("0"): protocol "0" = E1.31, "1" = DDP — the two protocols
// this board actually accepts. xLights only ever selects between them.

void api_esps_input_get(AsyncWebServerRequest *request) {
    JsonDocument doc;
    JsonObject in = doc["input_config"].to<JsonObject>();
    JsonObject channels = in["channels"].to<JsonObject>();
    JsonObject ch0 = channels["0"].to<JsonObject>();
    ch0["type"] = (cfg.protocol == PROTO_DDP) ? 1 : 0;

    JsonObject e131 = ch0["0"].to<JsonObject>();
    e131["type"]           = "E1.31";
    e131["universe"]       = cfg.uniStart;
    e131["universe_limit"] = cfg.uniSize;

    JsonObject ddp = ch0["1"].to<JsonObject>();
    ddp["type"] = "DDP";

    String json;
    serializeJson(doc, json);
    request->send(200, "application/json", json);
}

// ── POST /conf/output_config.json ────────────────────────────────────────────
// Body is {"output_config": {...}} — the same shape GET served, with xLights'
// changes folded in. Only ports whose active protocol is "1" (the pixel
// driver) are applied; a port xLights set to "Disabled" is left as-is, since
// every physical port here is always driven.

void api_esps_output_post(AsyncWebServerRequest *request, uint8_t *data, size_t len,
                          size_t index, size_t total)
{
    static String body;
    if (index == 0) body = "";
    body += String((char*)data, len);
    if (index + len < total) return;

    JsonDocument doc;
    if (deserializeJson(doc, body) != DeserializationError::Ok || !doc["output_config"].is<JsonObject>()) {
        request->send(400, "application/json", "{\"status\":\"File Not supported\"}");
        return;
    }
    JsonObject channels = doc["output_config"]["channels"];
    if (channels.isNull()) {
        request->send(400, "application/json", "{\"status\":\"File Not supported\"}");
        return;
    }

    AppConfig backup = cfg;
    for (int i = 0; i < NUM_PORTS; i++) {
        JsonObject port = channels[String(i)];
        if (port.isNull() || !port["type"].is<int>() || port["type"].as<int>() != 1) continue;
        JsonObject pix = port["1"];
        if (pix.isNull()) continue;

        // Clamp to this hardware's limits rather than rejecting the whole
        // upload: a layout can easily have a prop with more pixels on one
        // output than this board supports there, and every other port's
        // change should still land.
        if (pix["pixel_count"].is<int>())
            cfg.ports[i].pixelCount = (uint16_t)constrain(pix["pixel_count"].as<int>(), 1, MAX_PIXELS);
        if (pix["brightness"].is<int>())
            cfg.ports[i].brightness = (uint8_t)constrain(pix["brightness"].as<int>(), 0, 100);
        if (pix["group_size"].is<int>())
            cfg.ports[i].grouping = (uint8_t)constrain(pix["group_size"].as<int>(), 1, MAX_GROUPING);
        if (pix["prependnullcount"].is<int>())
            cfg.ports[i].nullPixels = (uint8_t)constrain(pix["prependnullcount"].as<int>(), 0, MAX_NULL_PIXELS);
        if (pix["color_order"].is<const char*>()) {
            int co = coOrderFromName(pix["color_order"].as<String>());
            if (co >= 0) cfg.ports[i].colorOrder = (uint8_t)co;
        }
    }

    // xLights' V4 output upload never sends a per-port start channel — it
    // assumes the board lays every port out back-to-back in port order,
    // starting at absolute channel 1 (ESPixelStick's own convention). Any
    // port's pixel-count change shifts every port after it, so recompute
    // the whole layout here, not just the ports this upload touched.
    {
        uint32_t cursor = 1;
        for (int i = 0; i < NUM_PORTS; i++) {
            cfg.ports[i].startChannel = cursor;
            cursor += (uint32_t)cfg.ports[i].pixelCount * 3;
        }
    }

    String err;
    if (!validateConfig(cfg, err)) {
        cfg = backup;
        request->send(400, "application/json", "{\"status\":\"" + err + "\"}");
        return;
    }
    saveConfig();
    request->send(200, "application/json", "{\"status\":\"XFER Complete\"}");
}

// ── POST /conf/input_config.json ─────────────────────────────────────────────

void api_esps_input_post(AsyncWebServerRequest *request, uint8_t *data, size_t len,
                         size_t index, size_t total)
{
    static String body;
    if (index == 0) body = "";
    body += String((char*)data, len);
    if (index + len < total) return;

    JsonDocument doc;
    if (deserializeJson(doc, body) != DeserializationError::Ok || !doc["input_config"].is<JsonObject>()) {
        request->send(400, "application/json", "{\"status\":\"File Not supported\"}");
        return;
    }
    JsonObject ch0 = doc["input_config"]["channels"]["0"];
    if (ch0.isNull() || !ch0["type"].is<int>()) {
        request->send(400, "application/json", "{\"status\":\"File Not supported\"}");
        return;
    }

    AppConfig backup = cfg;
    int selected = ch0["type"].as<int>();
    if (selected == 0 && ch0["0"].is<JsonObject>()) {
        cfg.protocol = PROTO_E131;
        JsonObject e131 = ch0["0"];
        if (e131["universe"].is<int>())       cfg.uniStart = e131["universe"].as<uint16_t>();
        if (e131["universe_limit"].is<int>()) cfg.uniSize  = e131["universe_limit"].as<uint16_t>();
    } else if (selected == 1) {
        cfg.protocol = PROTO_DDP;
    }

    String err;
    if (!validateConfig(cfg, err)) {
        cfg = backup;
        request->send(400, "application/json", "{\"status\":\"" + err + "\"}");
        return;
    }
    saveConfig();
    request->send(200, "application/json", "{\"status\":\"XFER Complete\"}");
}
