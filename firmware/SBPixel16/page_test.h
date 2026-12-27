#pragma once

// POST /api/test?mode=N[&port=P][&color=RRGGBB]
//
// Test patterns (they override E1.31 / DDP / FSEQ while on):
//   0 OFF   1 RED   2 GREEN   3 BLUE   4 RAINBOW   5 PORTS (cycle, 2 s each)
//   6 WHITE (mind the power draw)   7 PORT (only port P, from 1, in color)
//   8 COUNT (port N lights N pixels, white - count them to read the port number)
//   9 CYCLE1S (cycle, 1 s each; port 1 blue, every other port red)
// Per-port brightness and color order still apply. BTN1 cycles modes 0-5.
// /api/status reports testMode, testPort (1-based) and testColor.

void api_test(AsyncWebServerRequest *req) {
    if (!req->hasParam("mode")) {
        req->send(400, "application/json", "{\"error\":\"mode required (0-9)\"}");
        return;
    }
    long mode = req->getParam("mode")->value().toInt();
    if (mode < 0 || mode >= TEST_MODE_COUNT) {
        req->send(400, "application/json", "{\"error\":\"mode must be 0-9\"}");
        return;
    }
    if (req->hasParam("port")) {
        long port = req->getParam("port")->value().toInt();
        if (port < 1 || port > NUM_PORTS) {
            req->send(400, "application/json", "{\"error\":\"port must be 1-" + String(NUM_PORTS) + "\"}");
            return;
        }
        g_testSinglePort = (uint8_t)(port - 1);
    }
    if (req->hasParam("color")) {
        String c = req->getParam("color")->value();
        if (c.startsWith("#")) c.remove(0, 1);
        char *end = nullptr;
        unsigned long rgb = strtoul(c.c_str(), &end, 16);
        if (c.length() != 6 || !end || *end) {
            req->send(400, "application/json", "{\"error\":\"color must be RRGGBB\"}");
            return;
        }
        g_testColor = (uint32_t)rgb;
    }
    g_testMode = (uint8_t)mode;   // loop() resets/blanks on the change
    req->send(200, "application/json", "{\"ok\":true}");
}
