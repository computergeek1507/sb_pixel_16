#pragma once

// FSEQ v2 player for microSD (uncompressed, sparse or full frames).
// Plays every *.fseq in FSEQ_DIR alphabetically, then loops the whole set
// forever. Frames are scattered into the per-port rawBuf using the same
// absolute-channel model as the E1.31 / DDP parsers, so per-port start
// channel, color order, brightness and grouping all apply unchanged.
//
// Only compression type 0 (uncompressed) is supported; compressed files are
// skipped. Reference: FPP/xLights FSEQ v2 file format.

#include "esp_heap_caps.h"
#include "SBPixel16.h"
#include "sd_card.h"

#define FSEQ_MAX_FILES   64
#define FSEQ_MAX_RANGES  32
#define FSEQ_MAX_FRAME   262144u   // cap on per-frame bytes we will buffer
#define SD_RETRY_MIN_MS  5000u     // remount retry backoff while the card is gone
#define SD_RETRY_MAX_MS  60000u

struct FseqRange { uint32_t start; uint32_t len; };

// What an FSEQ file's header says, and whether this player can play it.
struct FseqInfo {
    uint32_t    dataStart  = 0;
    uint32_t    channels   = 0;
    uint32_t    frameCount = 0;
    uint32_t    frameSize  = 0;     // bytes per frame on disk (sum of ranges)
    uint8_t     stepMs     = 25;
    uint8_t     compression = 0;    // 0 none, 1 zstd, 2 zlib
    uint8_t     rangeCount = 0;
    FseqRange   ranges[FSEQ_MAX_RANGES];
    const char *problem    = nullptr;   // why it can't play; nullptr = playable
};

class FseqPlayer {
public:
    // Read [f]'s header (and sparse range table) into [info]. Returns true when
    // the file is playable; otherwise info.problem says why. Moves the file
    // position.
    static bool describe(File &f, FseqInfo &info) {
        info = FseqInfo();
        uint8_t h[32];
        f.seek(0);
        if (f.read(h, 32) != 32 || h[0] != 'P' || h[1] != 'S' || h[2] != 'E' || h[3] != 'Q') {
            info.problem = "not an FSEQ file"; return false;
        }
        if (h[7] != 2) { info.problem = "FSEQ v1 (export as v2)"; return false; }

        info.dataStart   = rd16(h + 4);
        info.channels    = rd32(h + 10);
        info.frameCount  = rd32(h + 14);
        info.stepMs      = h[18] ? h[18] : 25;
        info.compression = h[20] & 0x0F;
        uint16_t compBlocks = (uint16_t)(((h[20] & 0xF0) << 4) | h[21]);
        uint8_t  numRanges  = h[22];

        if (info.compression != 0) {
            info.problem = info.compression == 1 ? "zstd compressed (export uncompressed)"
                                                 : "compressed (export uncompressed)";
            return false;
        }
        if (info.frameCount == 0 || info.channels == 0) { info.problem = "empty"; return false; }
        if (numRanges > FSEQ_MAX_RANGES) { info.problem = "too many sparse ranges"; return false; }

        // Sparse range table follows the compression block index.
        if (numRanges == 0) {
            info.ranges[0]  = { 0, info.channels };   // full frame = one implicit range
            info.rangeCount = 1;
            info.frameSize  = info.channels;
        } else {
            f.seek(32u + (uint32_t)compBlocks * 8u);
            uint8_t rb[6];
            for (int i = 0; i < numRanges; i++) {
                if (f.read(rb, 6) != 6) { info.problem = "truncated header"; return false; }
                info.ranges[info.rangeCount++] = { rd24(rb), rd24(rb + 3) };
                info.frameSize += rd24(rb + 3);
            }
        }
        if (info.frameSize == 0 || info.frameSize > FSEQ_MAX_FRAME) {
            info.problem = "frame too large"; return false;
        }
        if ((uint64_t)info.dataStart + (uint64_t)info.frameCount * info.frameSize > f.size()) {
            info.problem = "file shorter than its frames"; return false;
        }
        return true;
    }

    // Mount the card (SLOT-0 IOMUX, on-chip LDO ch4, power pin GPIO45 — see
    // sd_card.h) and scan the sequence folder. Safe to call repeatedly — runs
    // once. Call at boot AFTER setupParlio() so PARLIO gets its DMA first; early
    // mount is what works on this board.
    bool begin() {
        if (_begun) return _mounted;
        _begun = true;
        SDCard.mount();
        return afterMount();
    }

    // Erase the card and create a fresh FAT32 filesystem, then remount and
    // rescan (an empty card has no sequences). Closes the playing file first;
    // the caller must make sure no other file on the card is open.
    bool formatCard() {
        stop();
        Serial.println("SD: formatting as FAT32...");
        uint32_t t0 = millis();
        bool ok = SDCard.format();
        Serial.printf("SD: format %s (0x%x) in %lu ms\n", ok ? "done" : "FAILED",
                      (unsigned)SDCard.lastError(), (unsigned long)(millis() - t0));
        _begun = true;
        afterMount();
        return ok;
    }

    // Delete [path] from the card and rescan the playlist. A file must be
    // closed before FatFs deletes it, so if it's the one playing, playback
    // stops first (and restarts at the top of the list); otherwise the current
    // sequence keeps playing. Call from loop(), not the web task.
    bool deleteFile(const String &path) {
        if (!_mounted) return false;
        if (_oneShot && _oneShotPath == path) endOneShot();
        bool playing = _file && _curFile >= 0 && _files[_curFile] == path;
        String keep  = (!playing && _curFile >= 0) ? _files[_curFile] : String();
        if (playing) stop();

        bool ok = SDCard.remove(path);
        Serial.printf("SD: delete %s %s\n", path.c_str(), ok ? "done" : "FAILED");

        rescanKeeping(keep);
        return ok;
    }

    // An upload finished: replace [path] with the file at [part] and rescan, so
    // a new sequence joins the playlist straight away. Like deleteFile(), a
    // file being played is closed first (playback restarts at the top of the
    // list). Call from loop(), not the web task.
    bool installFile(const String &part, const String &path) {
        if (!_mounted) return false;
        if (_oneShot && _oneShotPath == path) endOneShot();
        bool playing = _file && _curFile >= 0 && _files[_curFile] == path;
        String keep  = (!playing && _curFile >= 0) ? _files[_curFile] : String();
        if (playing) stop();

        bool ok = (!SDCard.exists(path) || SDCard.remove(path)) && SDCard.rename(part, path);
        if (!ok) SDCard.remove(part);
        Serial.printf("SD: install %s %s\n", path.c_str(), ok ? "done" : "FAILED");

        rescanKeeping(keep);
        return ok;
    }

    // Outside the show schedule: close the playing file but keep the list, so
    // the next tick() starts again at the first sequence.
    void rest() {
        _oneShot = false;
        if (_file) _file.close();
        _curFile = -1; _started = false;
        g_fseqName[0] = 0; g_fseqFrame = 0; g_fseqFrames = 0;
    }

    // A trigger input: play [path] once from its first frame, over whatever
    // is showing (the playlist, or E1.31 / DDP), then hand back. In FSEQ mode
    // the interrupted sequence starts again from its top afterwards. Firing
    // again while it plays starts it over. False if it can't be played.
    bool playOnce(const String &path) {
        if (!_mounted) { _retryAtMs = 0; retryMount(); }    // try now, not on the timer
        if (!_mounted) return false;
        int resume = _oneShot ? _resumeFile : _curFile;
        _openIoErr = false;
        if (!openPath(path) && checkCard(_openIoErr) && _mounted) {
            resume = _curFile;                          // the remount reset the list
            openPath(path);
        }
        if (!_file) {
            _resumeFile = resume;
            endOneShot();
            return false;
        }
        _oneShot     = true;
        _oneShotPath = path;
        _resumeFile  = resume;
        return true;
    }

    // True while a triggered sequence is playing; loop() then ticks the player
    // whatever the input protocol is.
    bool oneShot() const { return _oneShot; }

    // Called from loop() in FSEQ mode, or while oneShot(). Advances/scatters
    // frames on the sequence's own step-time cadence; between frames it does
    // nothing.
    void tick(uint8_t rawBuf[][MAX_PIXELS * 3], const AppConfig &cfg, uint8_t *dmxBuf) {
        if (!_mounted) { retryMount(); return; }

        if (!_file) {                                       // open first file
            if (_fileCount == 0) return;
            if (!openNextPlayable()) { checkCard(_openIoErr); return; }
        }

        uint32_t now = millis();
        if (_started && (now - _lastFrameMs) < _stepMs) return;
        _started      = true;
        _lastFrameMs  = now;

        if (applyFrame(rawBuf, cfg, dmxBuf)) {
            _readFails = 0;
        } else {
            // Short read: the card may have dropped off the bus. Remount it if
            // it no longer answers (or reads keep failing); else skip the frame.
            if (checkCard(true)) return;
        }

        if (++_curFrame >= _frameCount) {
            if (_oneShot) endOneShot();         // back to whatever was showing
            else          openNextPlayable();   // wraps at end of list
        }
    }

private:
    bool     _begun   = false;
    bool     _mounted = false;
    int      _fileCount = 0;
    String   _files[FSEQ_MAX_FILES];
    int      _curFile = -1;

    File     _file;
    uint32_t _dataStart  = 0;
    uint32_t _frameCount = 0;
    uint32_t _frameSize  = 0;   // bytes per frame on disk
    uint8_t  _stepMs     = 25;
    uint32_t _curFrame   = 0;
    uint32_t _lastFrameMs = 0;
    bool     _started    = false;

    FseqRange _ranges[FSEQ_MAX_RANGES];
    int      _rangeCount = 0;

    uint8_t *_frameBuf = nullptr;
    size_t   _frameCap = 0;

    bool     _oneShot    = false;   // a triggered sequence is playing
    String   _oneShotPath;
    int      _resumeFile = -1;      // playlist entry it interrupted (-1 none)

    uint32_t _retryAtMs   = 0;      // next remount attempt while unmounted
    uint32_t _retryGapMs  = SD_RETRY_MIN_MS;
    uint32_t _lastCheckMs = 0;      // last card health check after an I/O error
    uint32_t _remounts    = 0;      // recoveries since boot (for the log)
    uint8_t  _readFails   = 0;      // health checks in a row that saw a failed read/open
    bool     _openIoErr   = false;  // an open failed at the card, not on the file's format

    // An open or read on the card failed. If the card has stopped answering,
    // unmount it and mount it again (power-cycling it through its FET), then
    // rescan; playback restarts at the top of the list. Returns true when it
    // remounted or the card is now gone, false if the card is fine (the error
    // was the file's). Checks at most once a second. Reads or opens that keep
    // failing for ~5 s remount even if the card still answers status (seen in
    // the field: the card answered CMD13 but its directory read back empty).
    bool checkCard(bool readFailed = false) {
        uint32_t now = millis();
        if (_lastCheckMs && now - _lastCheckMs < 1000) return false;
        _lastCheckMs = now;
        if (SDCard.alive() && !(readFailed && ++_readFails >= 5)) return false;
        _readFails = 0;

        Serial.println("SD: card stopped responding — remounting");
        if (_file) _file.close();
        _oneShot = false;
        _fileCount = 0; _curFile = -1; _started = false;
        g_fseqCount = 0; g_fseqName[0] = 0; g_fseqFrame = 0; g_fseqFrames = 0;
        _mounted = false; g_sdMounted = false;   // web pages stop touching it first
        SDCard.unmount();
        _retryAtMs  = 0;
        _retryGapMs = SD_RETRY_MIN_MS;
        retryMount();
        return true;
    }

    // While the card is unmounted, try to mount it again, backing off from
    // SD_RETRY_MIN_MS to SD_RETRY_MAX_MS. A failed attempt blocks for about a
    // second (output pauses), hence the backoff.
    void retryMount() {
        if (!_begun) return;
        uint32_t now = millis();
        if (_retryAtMs && (int32_t)(now - _retryAtMs) < 0) return;
        SDCard.unmount();
        SDCard.mount();
        if (afterMount()) {
            _remounts++;
            Serial.printf("SD: remounted (%lu since boot)\n", (unsigned long)_remounts);
            _retryAtMs  = 0;
            _retryGapMs = SD_RETRY_MIN_MS;
        } else {
            _retryAtMs  = millis() + _retryGapMs;
            _retryGapMs = _retryGapMs * 2 > SD_RETRY_MAX_MS ? SD_RETRY_MAX_MS : _retryGapMs * 2;
        }
    }

    // The triggered sequence ended (or couldn't open): close it, so the next
    // tick() in FSEQ mode reopens the sequence it interrupted, from the top.
    void endOneShot() {
        _oneShot = false;
        if (_file) _file.close();
        _curFile = _resumeFile >= 0 ? _resumeFile - 1 : -1;
        _started = false;
        g_fseqName[0] = 0; g_fseqFrame = 0; g_fseqFrames = 0;
    }

    // ── helpers ───────────────────────────────────────────────────────────────

    // Rescan the playlist, then find the sequence that was playing ([keep])
    // at its new index so playback carries on with it.
    void rescanKeeping(const String &keep) {
        scanPlaylist();
        _curFile = -1;
        for (int i = 0; i < _fileCount; i++)
            if (_files[i] == keep) { _curFile = i; break; }
    }

    // Close the playing file and forget the playlist.
    void stop() {
        _oneShot = false;
        if (_file) _file.close();
        _fileCount = 0; _curFile = -1; _started = false;
        g_fseqCount = 0; g_fseqName[0] = 0; g_fseqFrame = 0; g_fseqFrames = 0;
    }

    // Publish the mount result to the status globals; scan if mounted.
    bool afterMount() {
        const char *s;
        char hex[24];
        switch (SDCard.state()) {
            case SD_MOUNTED:     s = SDCard.oneBit() ? "1bit" : "4bit"; break;
            case SD_NO_CARD:     s = "no card";     break;
            case SD_UNFORMATTED: s = "unformatted"; break;
            case SD_ERROR:
                snprintf(hex, sizeof(hex), "err 0x%x", (unsigned)SDCard.lastError());
                s = hex; break;
            default:             s = "not mounted"; break;
        }
        strncpy(g_sdError, s, sizeof(g_sdError) - 1);
        g_sdError[sizeof(g_sdError) - 1] = 0;

        _mounted    = SDCard.mounted();
        g_sdMounted = _mounted;
        g_sdSizeMB  = (uint32_t)(SDCard.cardSize() / (1024ULL * 1024ULL));
        if (!_mounted) {
            Serial.printf("SD: mount failed (%s)%s\n", s,
                          SDCard.state() == SD_UNFORMATTED ? " — card must be FAT32" : "");
            return false;
        }
        Serial.printf("SD: mounted (%s), %lu MB\n", s, (unsigned long)g_sdSizeMB);
        scanPlaylist();
        return true;
    }

    static uint16_t rd16(const uint8_t *p) { return p[0] | (p[1] << 8); }
    static uint32_t rd24(const uint8_t *p) { return p[0] | (p[1] << 8) | ((uint32_t)p[2] << 16); }
    static uint32_t rd32(const uint8_t *p) {
        return p[0] | (p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
    }

    void scanPlaylist() {
        _fileCount = 0;
        File dir = SDCard.open(FSEQ_DIR);
        if (!dir || !dir.isDirectory()) { if (dir) dir.close(); dir = SDCard.open("/"); }
        if (!dir) { g_fseqCount = 0; return; }

        for (File f = dir.openNextFile(); f && _fileCount < FSEQ_MAX_FILES; f = dir.openNextFile()) {
            if (!f.isDirectory()) {
                String lower = String(f.name()); lower.toLowerCase();
                if (lower.endsWith(".fseq")) {
                    const char *p = f.path();               // full path incl. folder
                    _files[_fileCount++] = (p && *p) ? String(p) : String(f.name());
                }
            }
            f.close();
        }
        dir.close();

        // Alphabetical order (simple insertion sort — list is small).
        for (int i = 1; i < _fileCount; i++) {
            String key = _files[i]; int j = i - 1;
            while (j >= 0 && _files[j] > key) { _files[j + 1] = _files[j]; j--; }
            _files[j + 1] = key;
        }
        g_fseqCount = (uint16_t)_fileCount;
        Serial.printf("FSEQ: %d sequence(s) found\n", _fileCount);
    }

    // Advance _curFile and open the next uncompressed file. Wraps the list;
    // returns false only if no file in the whole list is playable.
    bool openNextPlayable() {
        if (_file) _file.close();
        _openIoErr = false;
        for (int tries = 0; tries < _fileCount; tries++) {
            _curFile = (_curFile + 1) % _fileCount;
            if (openFile(_curFile)) return true;
        }
        return false;
    }

    bool openFile(int idx) { return openPath(_files[idx]); }

    bool openPath(const String &path) {
        if (_file) _file.close();
        _file = SDCard.open(path, FILE_READ);
        if (!_file) _openIoErr = true;  // listed when scanned, so it should open
        if (!_file) { Serial.printf("FSEQ: open failed: %s\n", path.c_str()); return false; }

        FseqInfo info;
        if (!describe(_file, info)) {
            Serial.printf("FSEQ: %s skipped: %s\n", path.c_str(), info.problem);
            _file.close(); return false;
        }
        _dataStart  = info.dataStart;
        _frameCount = info.frameCount;
        _frameSize  = info.frameSize;
        _stepMs     = info.stepMs;
        _rangeCount = info.rangeCount;
        memcpy(_ranges, info.ranges, sizeof(_ranges));
        if (!ensureBuf(_frameSize)) { _file.close(); return false; }

        _curFrame    = 0;
        _started     = false;
        strncpy(g_fseqName, path.c_str(), sizeof(g_fseqName) - 1);
        g_fseqName[sizeof(g_fseqName) - 1] = 0;
        g_fseqFrames = _frameCount;
        g_fseqFrame  = 0;
        Serial.printf("FSEQ: playing %s (%lu frames @ %ums, %d range(s))\n",
                      g_fseqName, (unsigned long)_frameCount, _stepMs, _rangeCount);
        return true;
    }

    bool ensureBuf(size_t need) {
        if (_frameCap >= need && _frameBuf) return true;
        if (_frameBuf) free(_frameBuf);
        _frameBuf = (uint8_t *)heap_caps_malloc(need, MALLOC_CAP_SPIRAM);
        if (!_frameBuf) _frameBuf = (uint8_t *)malloc(need);   // fall back to internal
        _frameCap = _frameBuf ? need : 0;
        if (!_frameBuf) Serial.println("FSEQ: frame buffer alloc failed");
        return _frameBuf != nullptr;
    }

    bool applyFrame(uint8_t rawBuf[][MAX_PIXELS * 3], const AppConfig &cfg, uint8_t *dmxBuf) {
        uint32_t pos = _dataStart + (uint64_t)_curFrame * _frameSize;
        if (!_file.seek(pos) || _file.read(_frameBuf, _frameSize) != (int)_frameSize) {
            Serial.printf("FSEQ: read failed at frame %lu of %s\n",
                          (unsigned long)_curFrame, g_fseqName);
            return false;
        }

        // Unmapped channels go dark each frame.
        for (int p = 0; p < NUM_PORTS; p++) memset(rawBuf[p], 0, MAX_PIXELS * 3);

        uint32_t off = 0;   // running offset of this range within the frame buffer
        for (int r = 0; r < _rangeCount; r++) {
            const uint32_t absStart = _ranges[r].start;
            const uint32_t len      = _ranges[r].len;
            const uint8_t *data     = _frameBuf + off;
            off += len;

            scatter(rawBuf, cfg, absStart, len, data);
            if (cfg.dmxEnabled) scatterDmx(dmxBuf, cfg, absStart, len, data);
        }
        g_fseqFrame = _curFrame;
        return true;
    }

    // Copy the overlap of [absStart, absStart+len) into each port's rawBuf.
    static void scatter(uint8_t rawBuf[][MAX_PIXELS * 3], const AppConfig &cfg,
                        uint32_t absStart, uint32_t len, const uint8_t *data) {
        uint32_t rngEnd = absStart + len - 1;
        for (int port = 0; port < NUM_PORTS; port++) {
            uint32_t portAbs0 = cfg.ports[port].startChannel - 1;
            uint32_t portAbs1 = portAbs0 + (uint32_t)cfg.ports[port].pixelCount * 3 - 1;
            uint32_t ov0 = max(portAbs0, absStart);
            uint32_t ov1 = min(portAbs1, rngEnd);
            if (ov0 > ov1) continue;
            memcpy(rawBuf[port] + (ov0 - portAbs0), data + (ov0 - absStart), ov1 - ov0 + 1);
        }
    }

    static void scatterDmx(uint8_t *dmxBuf, const AppConfig &cfg,
                           uint32_t absStart, uint32_t len, const uint8_t *data) {
        uint32_t rngEnd  = absStart + len - 1;
        uint32_t dmxAbs0 = cfg.dmxStartCh - 1;
        uint32_t dmxAbs1 = dmxAbs0 + 511;
        uint32_t ov0 = max(dmxAbs0, absStart);
        uint32_t ov1 = min(dmxAbs1, rngEnd);
        if (ov0 <= ov1) memcpy(dmxBuf + (ov0 - dmxAbs0), data + (ov0 - absStart), ov1 - ov0 + 1);
    }
};
