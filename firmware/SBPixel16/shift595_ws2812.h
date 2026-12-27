#pragma once

// WS2812 output of HW3: 24 ports from 5 GPIOs, through three 74AHCT595 shift
// registers fed by PARLIO. See shift595_encode.h for the signal and
// hardware/HW3_OUTPUTS.md for the wiring. Used like ParlioWs2812.
//
// Ports 17-24 leave the board as differential pairs. The line drivers do that
// on their own: here they are ports like the others.

#include "driver/gpio.h"
#include "driver/parlio_tx.h"
#include "esp_heap_caps.h"
#include "SBPixel16.h"
#include "shift595_encode.h"

static_assert(NUM_PORTS == SR_PORTS, "three 74AHCT595s drive 24 ports");

class Shift595Ws2812 {
public:
    // Call once after loadConfig(). Returns false on error.
    bool begin(const AppConfig &cfg) {
        // Off until the shift registers hold something: they wake up random.
        gpio_set_level((gpio_num_t)PIN_SR_OE, 1);   // before it becomes an output
        pinMode(PIN_SR_OE, OUTPUT);

        _maxPhys = 0;
        for (int i = 0; i < NUM_PORTS; i++) {
            int phys = cfg.ports[i].nullPixels + cfg.ports[i].pixelCount * max(1, (int)cfg.ports[i].grouping);
            if (phys > _maxPhys) _maxPhys = phys;
        }
        _plan = srPlan(_maxPhys);
        if (_plan.count == 0) {
            Serial.printf("PARLIO: %d pixels per port are too many\n", _maxPhys);
            return false;
        }

        _buf = (uint32_t *)heap_caps_aligned_calloc(SR_ALIGN, 1, _plan.bytes, MALLOC_CAP_DMA | MALLOC_CAP_INTERNAL);
        const bool internal = _buf != nullptr;
        if (!_buf) _buf = (uint32_t *)heap_caps_aligned_calloc(SR_ALIGN, 1, _plan.bytes, MALLOC_CAP_SPIRAM);
        if (!_buf) {
            Serial.println("PARLIO: DMA buffer alloc failed");
            return false;
        }

        parlio_tx_unit_config_t ucfg = {};
        ucfg.clk_src            = PARLIO_CLK_SRC_DEFAULT;
        ucfg.clk_in_gpio_num    = (gpio_num_t)-1;
        ucfg.output_clk_freq_hz = SR_CLK_HZ;
        ucfg.data_width         = 4;
        for (auto &pin : ucfg.data_gpio_nums) pin = (gpio_num_t)-1;
        ucfg.data_gpio_nums[0]  = (gpio_num_t)PIN_SR_DATA1;
        ucfg.data_gpio_nums[1]  = (gpio_num_t)PIN_SR_DATA2;
        ucfg.data_gpio_nums[2]  = (gpio_num_t)PIN_SR_DATA3;
        ucfg.data_gpio_nums[3]  = (gpio_num_t)PIN_SR_LATCH;
        ucfg.clk_out_gpio_num   = (gpio_num_t)PIN_SR_CLK;
        ucfg.valid_gpio_num     = (gpio_num_t)-1;
        ucfg.trans_queue_depth  = SR_MAX_PIECES;
        ucfg.max_transfer_size  = SR_MAX_BYTES;
        ucfg.dma_burst_size     = 64;
        // The chips read on the rising edge, so change data on the falling one.
        ucfg.shift_edge         = PARLIO_SHIFT_EDGE_NEG;
        ucfg.bit_pack_order     = PARLIO_BIT_PACK_ORDER_LSB;

        esp_err_t err = parlio_new_tx_unit(&ucfg, &_tx);
        if (err == ESP_OK) err = parlio_tx_unit_enable(_tx);
        if (err != ESP_OK) {
            Serial.printf("PARLIO: init failed: %s\n", esp_err_to_name(err));
            _tx = nullptr;
            return false;
        }

        clear();
        waitDone();
        if (!_ok) return false;
        digitalWrite(PIN_SR_OE, LOW);   // all outputs are low now
        Serial.printf("PARLIO: 24 ports by shift register, maxPhys=%d buf=%u B (%s) in %d piece(s)\n",
                      _maxPhys, (unsigned)_plan.bytes, internal ? "internal" : "PSRAM", _plan.count);
        return true;
    }

    // Encode rawBuf (per-port logical RGB, row=port, col=pixel*3) and transmit.
    void show(const uint8_t rawBuf[][MAX_PIXELS * 3], const AppConfig &cfg) {
        if (!_tx) return;
        waitDone();
        encode(rawBuf, cfg);
        transmit();
    }

    // All pixels off.
    void clear() {
        if (!_tx) return;
        waitDone();
        const uint8_t off[NUM_PORTS] = {};
        _encoder.begin(_buf, _plan);
        for (int i = 0; i < _maxPhys * 3; i++) _encoder.add(off);
        _encoder.finish();
        transmit();
    }

    void waitDone() {
        if (_tx) parlio_tx_unit_wait_all_done(_tx, 500);
    }

private:
    parlio_tx_unit_handle_t _tx  = nullptr;
    uint32_t               *_buf = nullptr;
    int                     _maxPhys = 0;
    bool                    _ok  = true;
    SrPlan                  _plan;
    SrEncoder               _encoder;

    void encode(const uint8_t rawBuf[][MAX_PIXELS * 3], const AppConfig &cfg) {
        // Which color goes out first, second and third (index into R,G,B).
        static const uint8_t kOrder[][3] = {
            {1, 0, 2}, {0, 1, 2}, {2, 1, 0}, {0, 2, 1}, {1, 2, 0}, {2, 0, 1},  // CO_GRB ... CO_BRG
        };
        struct { const uint8_t *order; int first, end, group; uint16_t bri; } port[NUM_PORTS];
        for (int p = 0; p < NUM_PORTS; p++) {
            const PortConfig &c = cfg.ports[p];
            port[p].order = kOrder[c.colorOrder <= CO_BRG ? c.colorOrder : CO_GRB];
            port[p].group = max(1, (int)c.grouping);
            port[p].first = c.nullPixels;
            port[p].end   = c.nullPixels + c.pixelCount * port[p].group;
            port[p].bri   = min<uint16_t>(c.brightness, 100);
        }

        _encoder.begin(_buf, _plan);
        for (int px = 0; px < _maxPhys; px++) {
            uint8_t wire[3][NUM_PORTS] = {};    // null pixels and past the end: black
            for (int p = 0; p < NUM_PORTS; p++) {
                if (px < port[p].first || px >= port[p].end) continue;
                const uint8_t *rgb = rawBuf[p] + (px - port[p].first) / port[p].group * 3;
                for (int i = 0; i < 3; i++)
                    wire[i][p] = (uint8_t)((uint16_t)rgb[port[p].order[i]] * port[p].bri / 100);
            }
            for (int i = 0; i < 3; i++) _encoder.add(wire[i]);
        }
        _encoder.finish();
    }

    void transmit() {
        parlio_transmit_config_t tcfg = {};
        tcfg.idle_value = 0;    // latch low: the outputs keep their level, low
        for (int i = 0; i < _plan.count; i++) {
            const SrPiece &p = _plan.pieces[i];
            esp_err_t err = parlio_tx_unit_transmit(_tx, (uint8_t *)_buf + p.offset, p.bytes * 8, &tcfg);
            if (err != ESP_OK) {
                if (_ok) Serial.printf("PARLIO: transmit failed: %s\n", esp_err_to_name(err));
                _ok = false;
                return;
            }
        }
        _ok = true;
    }
};
