#pragma once

// FPP (Falcon Player) MultiSync: discovery and remote mode, UDP port 32320.
//
// Discovery (every input protocol): answers the "discover" pings FPP and
// xLights send, and announces itself when the network comes up, when the input
// protocol changes and once an hour (FPP forgets a system after 2 hours), so
// the board shows up on FPP's MultiSync page and in xLights' Discover.
//
// Remote mode (cfg.protocol == PROTO_FPP): the sync packets of an FPP player
// with "Send MultiSync Packets" on drive the FseqPlayer, which plays this
// board's own copy of the sequence from the SD card in step with it. Media
// (audio/video) sync, FPP commands and plugin packets are ignored.
//
// Packets (little endian; see src/MultiSync.h and .cpp in FPP):
//   0  "FPPD"   4 type   5 u16 length of what follows
//   type 1, sync:  7 action   8 file type   9 u32 frame   13 float seconds
//                  17 file name, NUL terminated
//   type 3, blank: no data
//   type 4, ping:  see buildPing()
// Players send by multicast (239.70.80.80), broadcast or unicast, depending on
// their settings; some send the same packet more than one way, so acting on a
// packet twice must be harmless.

#include <NetworkUdp.h>
#include "SBPixel16.h"
#include "fseq_player.h"

#define FPP_PORT            32320
#define FPP_PKT_SYNC        1
#define FPP_PKT_BLANK       3
#define FPP_PKT_PING        4
#define FPP_SYNC_START      0
#define FPP_SYNC_STOP       1
#define FPP_SYNC_SYNC       2
#define FPP_SYNC_OPEN       3
#define FPP_FILE_SEQ        0
#define FPP_PING_DATA       294         // ping version 3
#define FPP_PING_LEN        (7 + FPP_PING_DATA)
#define FPP_TYPE_OTHER      0xC0        // "other system": FPP has no id for this board
#define FPP_MODE_BRIDGE     0x01        // E1.31 / DDP input
#define FPP_MODE_PLAYER     0x02        // plays the SD card by itself
#define FPP_MODE_REMOTE     0x08
#define FPP_PING_EVERY_MS   3600000UL

class FppSync {
public:
    // The network is up (or up again): (re)open the socket and announce the
    // board. Safe from the network event task; poll() does the work.
    void networkUp() { _startPending = true; }

    // Handle waiting packets and due pings. Call every loop() while connected.
    // True if a blank packet arrived: the caller darkens the outputs.
    bool poll(FseqPlayer &player, const AppConfig &cfg, IPAddress myIp, const char *name) {
        uint32_t now = millis();
        if (_startPending) {
            _startPending = false;
            _up = _udp.beginMulticast(IPAddress(239, 70, 80, 80), FPP_PORT);
            Serial.printf("[FPP] UDP %u %s\n", FPP_PORT, _up ? "ok" : "FAILED");
            _protocol = cfg.protocol;
            if (_up) announce(cfg, myIp, name, true);
        }
        if (!_up) return false;

        bool blank = false;
        for (int i = 0; i < 16; i++) {
            if (_udp.parsePacket() <= 0) break;
            uint8_t b[256];                     // the longest name we take fits
            int len = _udp.read(b, sizeof(b));
            _udp.clear();   // drop any tail, or parsePacket() never moves on
            IPAddress from = _udp.remoteIP();
            if (from == myIp) continue;         // our own ping, looped back
            blank |= handle(b, len, from, player, cfg);
        }

        // Answer discovery a few ms late, differently on each board, so a show
        // full of them doesn't answer all at once.
        if (_replyDue && (int32_t)(now - _replyAt) >= 0) {
            _replyDue = false;
            uint8_t p[FPP_PING_LEN];
            buildPing(p, cfg, myIp, name, false);
            send(_replyTo, p);
            send(IPAddress(239, 70, 80, 80), p);
        }
        if (_protocol != cfg.protocol || now - _lastPing >= FPP_PING_EVERY_MS) {
            _protocol = cfg.protocol;
            announce(cfg, myIp, name, false);
        }
        return blank;
    }

    // Throw away waiting packets (pixel output is paused for an upload), so
    // out of date positions aren't acted on afterwards.
    void discard() {
        if (!_up) return;
        for (int i = 0; i < 16 && _udp.parsePacket() > 0; i++) _udp.clear();
    }

    uint32_t  syncPackets() const { return _syncPackets; }
    IPAddress master()      const { return _master; }   // 0.0.0.0 until one syncs us

    // The version 3 ping packet, FPP_PING_LEN bytes.
    static void buildPing(uint8_t *p, const AppConfig &cfg, IPAddress ip,
                          const char *name, bool discover) {
        memset(p, 0, FPP_PING_LEN);
        memcpy(p, "FPPD", 4);
        p[4] = FPP_PKT_PING;
        p[5] = FPP_PING_DATA & 0xFF;
        p[6] = FPP_PING_DATA >> 8;
        uint8_t *d = p + 7;
        int major = 0, minor = 0;
        sscanf(FW_VERSION, "%d.%d", &major, &minor);
        d[0] = 3;                               // ping version
        d[1] = discover ? 1 : 0;
        d[2] = FPP_TYPE_OTHER;
        d[3] = major >> 8; d[4] = major;        // these two are big endian
        d[5] = minor >> 8; d[6] = minor;
        d[7] = cfg.protocol == PROTO_FPP  ? FPP_MODE_REMOTE
             : cfg.protocol == PROTO_FSEQ ? FPP_MODE_PLAYER : FPP_MODE_BRIDGE;
        for (int i = 0; i < 4; i++) d[8 + i] = ip[i];
        strlcpy((char *)d + 12, name, 65);
        snprintf((char *)d + 77, 41, "%s-b%d", FW_VERSION, FW_BUILD);
        strlcpy((char *)d + 118, "SBPixel16", 41);
        channelRanges((char *)d + 159, 121, cfg);
    }

    // The channels this board outputs, as FPP writes them: "0-299,510-809"
    // (first channel 0, ends included). Ports that touch or overlap are joined;
    // if the list doesn't fit, one range spans them all.
    static void channelRanges(char *out, size_t size, const AppConfig &cfg) {
        struct { uint32_t a, b; } r[NUM_PORTS + 1], t;
        int n = 0;
        for (int i = 0; i < NUM_PORTS; i++) {
            uint32_t a = cfg.ports[i].startChannel - 1;
            r[n].a = a; r[n++].b = a + cfg.ports[i].pixelCount * 3u - 1;
        }
        if (cfg.dmxEnabled) {
            uint32_t a = cfg.dmxStartCh - 1;
            r[n].a = a; r[n++].b = a + cfg.dmxChannels - 1;
        }
        for (int i = 1; i < n; i++)             // sort by first channel
            for (int j = i; j > 0 && r[j].a < r[j - 1].a; j--) {
                t.a = r[j].a; t.b = r[j].b;
                r[j] = r[j - 1];
                r[j - 1].a = t.a; r[j - 1].b = t.b;
            }
        int m = 0;
        for (int i = 1; i < n; i++) {
            if (r[i].a <= r[m].b + 1) { if (r[i].b > r[m].b) r[m].b = r[i].b; }
            else r[++m] = r[i];
        }
        size_t len = 0;
        for (int i = 0; i <= m; i++) {
            int w = snprintf(out + len, size - len, "%s%lu-%lu", i ? "," : "",
                             (unsigned long)r[i].a, (unsigned long)r[i].b);
            if (w < 0 || len + w >= size) {
                snprintf(out, size, "%lu-%lu", (unsigned long)r[0].a, (unsigned long)r[m].b);
                return;
            }
            len += w;
        }
    }

private:
    NetworkUDP    _udp;
    volatile bool _startPending = false;
    bool          _up           = false;
    uint8_t       _protocol     = 0;        // as last announced
    uint32_t      _lastPing     = 0;
    bool          _replyDue     = false;
    uint32_t      _replyAt      = 0;
    IPAddress     _replyTo;
    uint32_t      _syncPackets  = 0;
    IPAddress     _master;

    void send(IPAddress to, const uint8_t *p) {
        if (!_udp.beginPacket(to, FPP_PORT)) return;
        _udp.write(p, FPP_PING_LEN);
        _udp.endPacket();
    }

    void announce(const AppConfig &cfg, IPAddress myIp, const char *name, bool discover) {
        uint8_t p[FPP_PING_LEN];
        buildPing(p, cfg, myIp, name, discover);
        send(IPAddress(255, 255, 255, 255), p);
        send(IPAddress(239, 70, 80, 80), p);
        _lastPing = millis();
    }

    // Act on one packet; true for a blank packet.
    bool handle(const uint8_t *b, int len, IPAddress from, FseqPlayer &player,
                const AppConfig &cfg) {
        if (len < 7 || memcmp(b, "FPPD", 4) != 0) return false;

        if (b[4] == FPP_PKT_PING) {
            if (len >= 9 && b[8] == 1) {        // discover
                // Someone else is waiting for their answer: they also get the
                // multicast one.
                _replyTo  = from;
                _replyAt  = millis() + 2 + (esp_random() % 20);
                _replyDue = true;
            }
            return false;
        }
        if (cfg.protocol != PROTO_FPP) return false;
        if (b[4] == FPP_PKT_BLANK) return true;
        if (b[4] != FPP_PKT_SYNC || len < 18 || b[8] != FPP_FILE_SEQ) return false;

        char name[FPP_NAME_MAX + 1];
        size_t room = len - 17;
        size_t n = strnlen((const char *)b + 17, room);
        if (n == 0 || n > FPP_NAME_MAX) return false;
        memcpy(name, b + 17, n);
        name[n] = 0;
        const char *file = name;
        if (name[0] == '/') {                   // a full path on the player
            file = strstr(name, "/sequences/");
            if (!file) return false;
            file += strlen("/sequences/");
        }
        if (!*file || strstr(file, "..")) return false;

        uint32_t frame = b[9] | (b[10] << 8) | ((uint32_t)b[11] << 16) | ((uint32_t)b[12] << 24);
        float secs;
        memcpy(&secs, b + 13, 4);
        if (!(secs > 0)) secs = 0;              // also NaN
        if (secs > 86400) secs = 86400;
        if (frame > 86400000u) frame = 86400000u;

        _syncPackets++;
        _master = from;
        switch (b[7]) {
            case FPP_SYNC_OPEN:  player.remoteOpen(file);  break;
            case FPP_SYNC_START: player.remoteStart(file); break;
            case FPP_SYNC_STOP:  player.remoteStop(file);  break;
            case FPP_SYNC_SYNC:  player.remoteSync(file, frame, (uint32_t)(secs * 1000)); break;
        }
        return false;
    }
};
