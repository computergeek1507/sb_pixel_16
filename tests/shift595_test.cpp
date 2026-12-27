// Runs the HW3 encoder against three simulated 74AHCT595s and reads the 24
// outputs back like WS2812 pixels would. On any PC:
//   g++ -std=c++17 -Wall -O2 tests/shift595_test.cpp -o t && ./t
#include "../firmware/SBPixel16/shift595_encode.h"

#include <cstdio>
#include <cstdlib>
#include <vector>

#define CHECK(x) do { if (!(x)) { printf("line %d: %s failed\n", __LINE__, #x); exit(1); } } while (0)

struct Chips {
    uint8_t shift[SR_CHIPS], out[SR_CHIPS];
    bool    latch = false;
    Chips() { for (int c = 0; c < SR_CHIPS; c++) { shift[c] = rand(); out[c] = rand(); } }  // random at power up

    void clock(uint8_t nibble) {
        const bool l = nibble & 8;                      // data and latch change on the falling edge
        if (l && !latch) for (int c = 0; c < SR_CHIPS; c++) out[c] = shift[c];
        latch = l;
        for (int c = 0; c < SR_CHIPS; c++)              // then the rising edge shifts: QA is bit 0
            shift[c] = (uint8_t)(shift[c] << 1 | ((nibble >> c) & 1));
    }
    bool port(int p) const { return out[p / 8] >> (p % 8) & 1; }
};

static void test(int pixels) {
    const SrPlan plan = srPlan(pixels);
    CHECK(plan.count > 0);
    std::vector<uint8_t> want((size_t)pixels * 3 * SR_PORTS);
    for (auto &b : want) b = (uint8_t)rand();

    const uint32_t kGuard = 0xDEADBEEF;
    std::vector<uint32_t> buf(plan.bytes / 4 + 1, 0xFFFFFFFF);
    buf.back() = kGuard;
    static SrEncoder encoder;
    encoder.begin(buf.data(), plan);
    for (int i = 0; i < pixels * 3; i++) encoder.add(&want[(size_t)i * SR_PORTS]);
    encoder.finish();
    CHECK(buf.back() == kGuard);

    Chips chips;
    std::vector<std::vector<int>> runs(SR_PORTS);       // lengths of high and low, in clocks
    bool last[SR_PORTS] = {};
    bool started = false;
    auto step = [&](uint8_t nibble) {
        chips.clock(nibble);
        for (int p = 0; p < SR_PORTS; p++) {
            const bool level = started && chips.port(p);
            if (level != last[p] || runs[p].empty()) { runs[p].push_back(0); last[p] = level; }
            runs[p].back()++;
        }
    };

    // As the driver does it: a frame of zeros goes out before the outputs are enabled.
    for (int i = 0; i < 16; i++) step(i == 8 ? 8 : 0);
    started = true;
    uint32_t offset = 0;
    for (int i = 0; i < plan.count; i++) {
        const SrPiece &p = plan.pieces[i];
        CHECK(p.offset == offset && p.offset % SR_ALIGN == 0 && p.bytes % SR_ALIGN == 0);
        CHECK(p.bytes * 8 <= 0x7FFFF);
        const uint8_t *bytes = (const uint8_t *)buf.data() + p.offset;
        for (uint32_t b = 0; b < p.bytes; b++) { step(bytes[b] & 15); step(bytes[b] >> 4); }
        offset += p.bytes;
        // Idle between pieces: data low, clock running on.
        for (int idle = rand() % 100; idle > 0; idle--) step(0);
    }
    CHECK(offset == plan.bytes);

    for (int port = 0; port < SR_PORTS; port++) {
        const auto &r = runs[port];
        CHECK(!last[port]);
        CHECK(r.back() >= SR_RESET_WORDS * 8);
        CHECK((int)r.size() == 1 + pixels * 24 * 2);    // low, then high and low for each bit
        for (int bit = 0; bit < pixels * 24; bit++) {
            const int high = r[1 + bit * 2], low = r[2 + bit * 2];
            const bool one = want[(size_t)(bit / 8) * SR_PORTS + port] >> (7 - bit % 8) & 1;
            CHECK(high == (one ? 16 : 8));
            // Longer only where pieces meet, or at the end: 2 ticks and the 100 idle clocks at most.
            CHECK(low >= (one ? 8 : 16));
            if (bit < pixels * 24 - 1) CHECK(low <= (one ? 8 : 16) + 16 + 100);
        }
    }
    printf("%4d pixels: %7zu bytes, %2d piece(s), ok\n", pixels, plan.bytes, plan.count);
}

int main() {
    for (int pixels : {1, 2, 50, 100, 223, 224, 225, 226, 227, 228, 340, 452, 453, 454, 800, 1000, 2770}) test(pixels);
    CHECK(srPlan(1 << 20).count == 0);
}
