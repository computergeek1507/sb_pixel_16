#pragma once

// GET /api/status  — live runtime stats
void get_status(AsyncWebServerRequest *request) {
    char buf[1600];
    // Clock: local time "YYYY-MM-DD HH:MM:SS", or "" when unknown.
    char local[24] = "";
    if (showClock.valid()) {
        time_t now = time(nullptr);
        struct tm t;
        localtime_r(&now, &t);
        strftime(local, sizeof(local), "%Y-%m-%d %H:%M:%S", &t);
    }
    // Last trigger event, made safe for a JSON string.
    char trigStatusJson[sizeof(g_trigStatus)];
    {
        size_t o = 0;
        for (const char *p = g_trigStatus; *p && o < sizeof(trigStatusJson) - 1; p++)
            trigStatusJson[o++] = (*p == '"' || *p == '\\' || (uint8_t)*p < 0x20) ? '\'' : *p;
        trigStatusJson[o] = 0;
    }
    const char *proto = cfg.protocol == PROTO_DDP  ? "ddp"
                      : cfg.protocol == PROTO_FSEQ ? "fseq"
                      : cfg.protocol == PROTO_FPP  ? "fpp"
                                                   : "e131";
    snprintf(buf, sizeof(buf),
        "{\"fps\":%lu,\"e131Packets\":%lu,\"ddpPackets\":%lu"
        ",\"protocol\":\"%s\""
        ",\"vin1_mv\":%lu,\"vin2_mv\":%lu"
        ",\"testMode\":%u,\"testPort\":%u,\"testColor\":\"%06lX\""
        ",\"sdMounted\":%s,\"sdSizeMB\":%lu,\"fseqCount\":%u"
        ",\"fseqName\":\"%s\",\"fseqFrame\":%lu,\"fseqFrames\":%lu"
        ",\"version\":\"%s\",\"build\":%u,\"buildDate\":\"%s\",\"uptime\":%llu"
        ",\"parlioOk\":%s,\"menuActive\":%s,\"b1HeldMs\":%lu"
        ",\"otaMode\":%u,\"otaFlashMs\":%lu,\"freePsram\":%lu,\"psramSize\":%lu"
        ",\"sdError\":\"%s\",\"sdFormat\":\"%s\""
        ",\"name\":\"%s\",\"mac\":\"%s\""
        ",\"time\":%lld,\"localTime\":\"%s\",\"timeSource\":\"%s\",\"rtc\":%s"
        ",\"schedule\":%s,\"show\":\"%s\""
        ",\"fppPackets\":%lu,\"fppMaster\":\"%s\",\"fppMissing\":\"%s\""
        ",\"hw\":%d,\"ports\":%d,\"diffPortFirst\":%d"
        ",\"trigger\":\"%s\",\"inputs\":[%s,%s]}",
        (unsigned long)g_fps,
        (unsigned long)g_e131Packets,
        (unsigned long)g_ddpPackets,
        proto,
        (unsigned long)g_vin1_mv,
        (unsigned long)g_vin2_mv,
        g_testMode, g_testSinglePort + 1u, (unsigned long)g_testColor,
        g_sdMounted ? "true" : "false",
        (unsigned long)g_sdSizeMB,
        g_fseqCount,
        g_fseqName,
        (unsigned long)g_fseqFrame,
        (unsigned long)g_fseqFrames,
        FW_VERSION, (unsigned)FW_BUILD, FW_BUILD_DATE,
        (unsigned long long)(esp_timer_get_time() / 1000000),   // seconds since boot
        g_parlioOk ? "true" : "false",
        g_menuActive ? "true" : "false",
        (unsigned long)g_b1HeldMs,
        (unsigned)g_otaMode,
        (unsigned long)g_otaFlashMs,
        (unsigned long)ESP.getFreePsram(),
        (unsigned long)ESP.getPsramSize(),
        g_sdError,
        g_sdFormatState == SDFMT_RUNNING ? "running"
          : g_sdFormatState == SDFMT_OK  ? "ok"
          : g_sdFormatState == SDFMT_FAILED ? "failed" : "idle",
        g_hostname, g_macStr,
        showClock.valid() ? (long long)time(nullptr) : 0LL, local,
        showClock.sourceName(), showClock.rtcFound() ? "true" : "false",
        cfg.schedEnabled ? "true" : "false", showStateName(g_showState),
        (unsigned long)fppSync.syncPackets(),
        fppSync.syncPackets() ? fppSync.master().toString().c_str() : "",
        g_fppMissing,
        HW_VERSION, NUM_PORTS, DIFF_PORT_FIRST,
        trigStatusJson,
        digitalRead(TRIG1_PIN) == LOW ? "true" : "false",
        digitalRead(TRIG2_PIN) == LOW ? "true" : "false");
    request->send(200, "application/json", buf);
}
