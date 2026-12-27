#pragma once

// Turns pixel bytes for 24 ports into the 4-bit stream that feeds three
// 74AHCT595 shift registers (HW3). Plain C++ without any ESP32 parts, so
// tests/shift595_test.cpp can run it on a PC against simulated chips.
//
// PARLIO sends one nibble per clock:  bit 0-2 = serial data of chip 1-3,
// bit 3 = latch. Its clock is the shift clock of all three chips.
//
// Eight clocks load all 24 outputs once: that is one tick of the WS2812
// signal and one 32-bit word here, low nibble first. A pixel bit is 3 ticks,
// as on the other boards: high, data, low. At 20 MHz a tick is 400 ns:
//   0 = 400 ns high + 800 ns low,  1 = 800 ns high + 400 ns low.
//
// The latch rises with the FIRST nibble of a word, half a clock after the last
// bit of the word before went in, so it shows that one. Everything therefore
// appears one tick late, and the stream has to end with one more word.
//
// PARLIO takes at most 65535 bytes at once, 227 pixels. Longer frames are cut
// into pieces, queued back to back. Each piece ends with a word of zeros: the
// outputs hold low until the next piece starts, and the clock, which keeps
// running in between, only shifts in more zeros.

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define SR_CHIPS        3
#define SR_PORTS        (SR_CHIPS * 8)
#define SR_CLK_HZ       20000000u        // 160 MHz / 8: no jitter from a fractional divider
#define SR_LATCH        0x00000008u      // bit 3 of the first nibble
#define SR_ALL_HIGH     (0x77777777u | SR_LATCH)
#define SR_RESET_WORDS  200              // 80 us low at the end of a frame
#define SR_ALIGN        64               // cache line: start and size of every piece
#define SR_MAX_BYTES    (65535 / SR_ALIGN * SR_ALIGN)
#define SR_MAX_PIECES   16
// 12 bytes per pixel bit + 4 for the last word is a multiple of 64 when the
// number of bits is 16n + 5, so full pieces need no padding between them.
#define SR_PIECE_BITS   (((SR_MAX_BYTES - 4) / 12 - 5) / 16 * 16 + 5)

struct SrPiece {
    uint32_t bits;     // pixel bits in it
    uint32_t offset;   // bytes from the start of the buffer
    uint32_t bytes;
};

struct SrPlan {
    int      count = 0;     // 0: the frame is too long
    size_t   bytes = 0;     // of the whole buffer
    SrPiece  pieces[SR_MAX_PIECES];
};

// How a frame of so many pixels per port is cut up.
inline SrPlan srPlan(int pixels) {
    SrPlan plan;
    uint32_t left = (uint32_t)pixels * 24;
    const uint32_t lastMax = (SR_MAX_BYTES - 4 - SR_RESET_WORDS * 4) / 12;
    while (plan.count < SR_MAX_PIECES) {
        SrPiece &p = plan.pieces[plan.count];
        p.offset = (uint32_t)plan.bytes;
        const bool last = left <= lastMax;
        if (last)                      p.bits = left;
        else if (left > SR_PIECE_BITS) p.bits = SR_PIECE_BITS;
        else                           p.bits = (left - 1 - 5) / 16 * 16 + 5;
        p.bytes = p.bits * 12 + 4 + (last ? SR_RESET_WORDS * 4 : 0);
        p.bytes = (p.bytes + SR_ALIGN - 1) / SR_ALIGN * SR_ALIGN;
        plan.bytes += p.bytes;
        plan.count++;
        left -= p.bits;
        if (last) return plan;
    }
    plan.count = 0;
    return plan;
}

class SrEncoder {
public:
    SrEncoder() {
        // Nibble i of a word reaches output 7-i of a chip (QH first, QA last).
        for (int v = 0; v < 256; v++) {
            uint32_t w = 0;
            for (int i = 0; i < 8; i++)
                if (v & (0x80 >> i)) w |= 1u << (i * 4);
            _spread[v] = w;
        }
    }

    void begin(uint32_t *buf, const SrPlan &plan) {
        _out = buf; _plan = &plan; _piece = 0; _left = plan.pieces[0].bits;
        _end = buf + plan.bytes / 4;
    }

    // One byte for each port, in the order they go out on the wire.
    void add(const uint8_t bytes[SR_PORTS]) {
        for (int bit = 7; bit >= 0; bit--) {
            uint32_t w = SR_LATCH;
            for (int chip = 0; chip < SR_CHIPS; chip++) {
                const uint8_t *b = bytes + chip * 8;
                uint8_t v = 0;
                for (int i = 0; i < 8; i++) v |= ((b[i] >> bit) & 1) << i;
                w |= _spread[v] << chip;
            }
            if (_left == 0) nextPiece();
            _out[0] = SR_ALL_HIGH;
            _out[1] = w;
            _out[2] = SR_LATCH;
            _out += 3;
            _left--;
        }
    }

    // Last word, then low until the end of the buffer.
    void finish() {
        *_out++ = SR_LATCH;
        memset(_out, 0, (size_t)(_end - _out) * 4);
    }

private:
    uint32_t      _spread[256];
    uint32_t     *_out = nullptr, *_end = nullptr;
    const SrPlan *_plan = nullptr;
    int           _piece = 0;
    uint32_t      _left = 0;

    void nextPiece() {
        *_out++ = SR_LATCH;
        _left = _plan->pieces[++_piece].bits;
    }
};
