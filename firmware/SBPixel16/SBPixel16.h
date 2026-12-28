#pragma once

// ── Firmware version ──────────────────────────────────────────────────────────
#define FW_VERSION    "1.0.0"                 // semantic version (bump on release)
#define FW_BUILD      33                     // build number (bump each flashed build)
#define FW_BUILD_DATE (__DATE__ " " __TIME__) // compile timestamp = unique build id

// ── Board / port constants ────────────────────────────────────────────────────

// Board revision: HW1 = original, HW2 = pixel ports 12-16 rerouted, HW3 = 24
// ports through shift registers.  Build with -DHW_VERSION=2 or 3, or change
// the default here.
#ifndef HW_VERSION
#define HW_VERSION  1
#endif

#if HW_VERSION == 3
#define NUM_PORTS       24
#define DIFF_PORT_FIRST 17      // ports 17-24 leave as differential pairs on two RJ45s
#else
#define NUM_PORTS       16
#define DIFF_PORT_FIRST 0       // none
#endif
#define MAX_PIXELS      340     // max pixels per port; increase if needed (affects FPS)
#define DATA_TIMEOUT    1000    // ms before clearing pixels on no data
#define REFRESH         25      // ms between FastLED.show() calls (~40fps target)
#define PORT_CYCLE_MS   2000    // port-cycle test: ms each port stays lit
#define PORT_CYCLE_FAST_MS 1000 // fast port-cycle test (mode 9): ms each port stays lit
#define HTTP_PORT       80
#define E131_UDP_PORT   5568
#define DDP_UDP_PORT    4048
#define CONFIG_FILE     "/config.json"

// ── GPIO output pins for the 16 pixel ports ───────────────────────────────────
// Pin assignments taken directly from the board schematic DATA1–DATA16 labels.
// NOTE: DATA14=GPIO24 (USB DM) and DATA16=GPIO25 (USB DP) — using these for
// pixel output disables USB on-the-fly; acceptable since USB is not needed here.
#if HW_VERSION == 3
// ---- HW3: Waveshare ESP32-P4-NANO and three 74AHCT595s, see
// hardware/HW3_OUTPUTS.md. GPIO6, 14-19 and 54 belong to the NANO's Wi-Fi chip.
// The ESP32-P4-ETH has these pins too, so it runs this build on a breadboard. ----
#define PIN_SR_DATA1   2   // ports 1-8
#define PIN_SR_DATA2   3   // ports 9-16
#define PIN_SR_DATA3   4   // ports 17-24
#define PIN_SR_LATCH   5   // RCLK of all three
#define PIN_SR_CLK    32   // SRCLK of all three, 20 MHz
#define PIN_SR_OE     33   // OE of all three, low = on
#else
#define PIN_P0   19   // DATA1
#define PIN_P1   18   // DATA2
#define PIN_P2   17   // DATA3
#define PIN_P3   16   // DATA4
#define PIN_P4   15   // DATA5
#define PIN_P5   14   // DATA6
#define PIN_P6    6   // DATA7
#define PIN_P7    5   // DATA8
#define PIN_P8    4   // DATA9
#define PIN_P9    3   // DATA10
#define PIN_P10   2   // DATA11

// ── Board revision: pixel ports 12-16 (PIN_P11..PIN_P15) differ per HW rev ─────
// HW1 = original board.  HW2 = revised board that reroutes ports 12-16 (notably
// 14 & 16 off the USB pins GPIO24/25).

#if HW_VERSION == 2
  // ---- HW2 (revised board): ports 12-16 remapped off the USB pins ----
  #define PIN_P11  32   // DATA12  (port 12)  was GPIO46
  #define PIN_P12  33   // DATA13  (port 13)  was GPIO47
  #define PIN_P13  46   // DATA14  (port 14)  was GPIO24 (USB DM)
  #define PIN_P14  47   // DATA15  (port 15)  was GPIO48
  #define PIN_P15  48   // DATA16  (port 16)  was GPIO25 (USB DP)
#else
  // ---- HW1 (original board) ----
  #define PIN_P11  46   // DATA12
  #define PIN_P12  47   // DATA13
  #define PIN_P13  24   // DATA14  (USB DM — dead on HW1)
  #define PIN_P14  48   // DATA15
  #define PIN_P15  25   // DATA16  (USB DP — dead on HW1)
#endif
#endif // HW_VERSION == 3

// ── Ethernet PHY (IP101GRI on Waveshare ESP32-P4-ETH) ─────────────────────────
#define ETH_PHY_TYPE    ETH_PHY_IP101
#define ETH_PHY_ADDR    1
#define ETH_PHY_MDC     31
#define ETH_PHY_MDIO    52
#define ETH_PHY_POWER   51      // PHY reset / power-enable
#define ETH_CLK_MODE    EMAC_CLK_EXT_IN  // 50 MHz ext crystal → GPIO50

// ── OLED (SSD1306 128×64, I2C) ───────────────────────────────────────────────
// Uses the Waveshare board's default I2C bus.
#define OLED_SDA    7
#define OLED_SCL    8
#define OLED_ADDR   0x3C
#define OLED_W      128
#define OLED_H      64

// ── microSD (SDIO 4-bit, on the ESP32-P4-ETH module) ──────────────────────────
// Card slot lives on the Waveshare module, not the SBPixel16 PCB. SDMMC signals:
#define SD_CLK_PIN  43
#define SD_CMD_PIN  44
#define SD_D0_PIN   39
#define SD_D1_PIN   40
#define SD_D2_PIN   41
#define SD_D3_PIN   42
#define SD_PWR_PIN  45      // Q1 high-side P-FET: drive LOW to power the card
#define FSEQ_DIR    "/sequences"   // sequences played in a loop from here
#define SD_CONFIG_FILE "/config.json"   // optional config override, SD card root
#define SD_CONFIG_USED "/config_old.json"  // ...renamed to this once applied

// ── ADC inputs ────────────────────────────────────────────────────────────────
#define VIN1_PIN    20   // VIN1_ADC
#define VIN2_PIN    21   // VIN2_ADC
#define ADC_SAMPLES  8   // oversampling count for noise reduction
// VIN sense divider (per schematic): VINx --[10k]-- node --[680]-- GND,
// node --[100]-- ADC pin. Actual VIN = pin_mV * (10000+680)/680.
#define VIN_DIV_NUM  10680
#define VIN_DIV_DEN  680

// ── Buttons ───────────────────────────────────────────────────────────────────
#define BTN1_PIN    26   // test-cycle button (active LOW, internal pull-up)
#define BTN2_PIN    27   // test-stop  button (active LOW, internal pull-up)
#define BTN_DEBOUNCE_MS  50
#define LONGPRESS_MS    1500   // hold BTN1 this long to open the OLED network menu
#define REPEAT_DELAY_MS  500   // hold-to-repeat: delay before auto-repeat starts
#define REPEAT_RATE_MS   120   // hold-to-repeat: interval between repeats

// ── Trigger inputs (J19 "GPIO" header: pin 1 = GPIO23, pin 3 = GPIO22, 2/4 GND)
// Active LOW with the internal pull-up: a switch or relay contact to GND fires
// the input's action when it closes.
#define TRIG_COUNT        2
#define TRIG1_PIN        22   // J19 pin 3
#define TRIG2_PIN        23   // J19 pin 1
#define TRIG_DEBOUNCE_MS 30
#define TRIG_NONE         0   // do nothing
#define TRIG_FSEQ         1   // play an FSEQ file from the SD card once
#define TRIG_PRESET       2   // tell FPP to run a Command Preset slot
#define TRIG_PLAYLIST     3   // play a named playlist from the SD card once (or looping, per its own file)

// ── Pixel output limits ───────────────────────────────────────────────────────
#define MAX_NULL_PIXELS  50    // max null/sacrificial pixels per port
#define MAX_GROUPING      8    // max physical LEDs per logical channel group

// ── Color order (wire order of the physical LED) ──────────────────────────────
// FastLED NEOPIXEL sends bytes as G,R,B. These constants drive the permutation
// that makes each physical LED type receive the correct byte sequence.
#define CO_GRB  0   // WS2812 / WS2811 default
#define CO_RGB  1
#define CO_BGR  2
#define CO_RBG  3
#define CO_GBR  4
#define CO_BRG  5

// ── Input protocol ────────────────────────────────────────────────────────────
#define PROTO_E131  0
#define PROTO_DDP   1
#define PROTO_FSEQ  2   // play FSEQ files from microSD in an endless loop
#define PROTO_FPP   3   // FPP remote: play FSEQ files from microSD in sync with an FPP player

// ── Wi-Fi (HW3 only, see wifi_net.h) ─────────────────────────────────────────
#define WIFI_NET_OFF   0
#define WIFI_NET_JOIN  1   // join an existing network
#define WIFI_NET_AP    2   // make our own

// ── Config structs ────────────────────────────────────────────────────────────

typedef struct {
    uint16_t pixelCount;    // logical pixel count (unique channel groups)
    uint32_t startChannel;  // absolute 1-based channel index
    uint8_t  colorOrder;    // CO_GRB … CO_BRG (default CO_GRB = 0)
    uint8_t  nullPixels;    // sacrificial pixels sent before data (0–MAX_NULL_PIXELS)
    uint8_t  grouping;      // physical LEDs per logical pixel (1 = no grouping)
    uint8_t  brightness;    // per-port output brightness, percent (0-100)
} PortConfig;

typedef struct {
    bool     dhcp      = false;
    String   ip        = "192.168.1.200";
    String   subnet    = "255.255.255.0";
    String   gateway   = "192.168.1.1";
    // Wi-Fi, HW3 only. The password is kept in NVS, never in config.json.
    uint8_t  wifiMode  = WIFI_NET_OFF;
    String   wifiSsid;                  // own network: "" = the board's name
    String   wifiPass;
    uint8_t  protocol  = PROTO_E131;
    uint16_t uniStart  = 1;
    uint16_t uniSize   = 510;
    PortConfig ports[NUM_PORTS];
    // DMX output
    bool     dmxEnabled  = false;
    uint32_t dmxStartCh  = 1;
    uint16_t dmxChannels = 512;
    // FSEQ (play) mode schedule; ignored in E1.31/DDP mode. Off = loop
    // forever, the original behavior, which needs no clock.
    bool     schedEnabled = false;
    uint16_t schedStart   = 17 * 60;  // minutes after midnight, local time
    uint16_t schedEnd     = 23 * 60;  // == start: all day
    uint8_t  schedDays    = 0x7F;     // bit 0 = Sunday ... bit 6 = Saturday
    bool     playNoTime   = true;     // play while the time is unknown
    // Clock (see show_clock.h)
    String   tz        = "EST5EDT,M3.2.0,M11.1.0"; // POSIX TZ (US Eastern)
    String   ntpServer = "pool.ntp.org";           // "" = no network time
    String   rtcType   = "DS3231";                 // DS3231 / PCF8523 / DS1307 / none
    // Trigger inputs (see TRIG1_PIN): what each does, and the FPP to tell.
    struct {
        uint8_t action = TRIG_NONE;  // TRIG_NONE / TRIG_FSEQ / TRIG_PRESET / TRIG_PLAYLIST
        String  fseq;                // TRIG_FSEQ: SD path, e.g. "/sequences/door.fseq"
        uint8_t slot   = 1;          // TRIG_PRESET: FPP Command Preset slot, 1-255
        String  playlist;            // TRIG_PLAYLIST: name under /playlists, e.g. "halloween.json"
    } triggers[TRIG_COUNT];
    String   fppHost   = "";        // FPP's IP or host name (optionally :port)

#if HW_VERSION == 3
#define DMX_TX_PIN 47      // GPIO54 resets the NANO's Wi-Fi chip
#else
#define DMX_TX_PIN 54
#endif
} AppConfig;

// ── Runtime stats (updated in loop) ──────────────────────────────────────────
extern uint32_t g_e131Packets;
extern uint32_t g_ddpPackets;
extern uint32_t g_fps;
extern uint32_t g_lastPacket;

// ADC readings (millivolts, updated every 500 ms)
extern uint32_t g_vin1_mv;
extern uint32_t g_vin2_mv;

// Test mode: 0=off 1=red 2=green 3=blue 4=rainbow 5=port-cycle
extern uint8_t  g_testMode;
extern uint8_t  g_testPort;   // active port (0-based) in the port-cycle test
extern uint8_t  g_testSinglePort;  // port (0-based) lit by test mode 7
extern uint32_t g_testColor;       // 0xRRGGBB for test mode 7
#define TEST_MODE_COUNT 10         // OFF RED GREEN BLUE RAINBOW PORTS WHITE PORT COUNT CYCLE1S

// True if the PARLIO WS2812 driver initialized OK (else pixel output is dead).
extern bool g_parlioOk;

// Diagnostics surfaced in /api/status for remote debugging.
extern volatile bool     g_menuActive;   // OLED network menu currently open
extern volatile uint32_t g_b1HeldMs;     // how long BTN1 has been held (0 = up)

// OTA in progress: loop() suspends pixel rendering so the async web-server
// task gets the CPU and an uncontended flash bus (fixes slow/failing uploads).
extern volatile bool     g_otaActive;
extern volatile uint32_t g_otaLastMs;
extern volatile uint32_t g_otaFlashMs;   // duration of the last PSRAM->flash write
extern volatile uint8_t  g_otaMode;      // last OTA buffer path: 0=idle 1=psram 2=stream

// microSD / FSEQ playback status (surfaced on OLED + web dashboard)
extern bool     g_sdMounted;
extern uint32_t g_sdSizeMB;
extern uint16_t g_fseqCount;    // playable sequences found in FSEQ_DIR
extern char     g_sdError[24];  // SD mount result: 4bit/1bit/no card/unformatted/err 0x..
enum SdFormatState : uint8_t { SDFMT_IDLE = 0, SDFMT_RUNNING, SDFMT_OK, SDFMT_FAILED };
extern volatile uint8_t g_sdFormatState;  // POST /api/sd/format progress
extern char     g_sdDeletePath[72];       // POST /api/sd/delete: file loop() deletes
extern volatile bool g_sdDeletePending;   //   ...set once g_sdDeletePath is filled
extern uint32_t g_fseqFrame;    // current frame of the playing sequence
extern uint32_t g_fseqFrames;   // total frames in the playing sequence
extern char     g_fseqName[32]; // file name currently playing
extern char     g_fppMissing[64]; // sequence the FPP player asked for that can't be played ("" = none)
extern char     g_hostname[24]; // "SBPixel16-A1B2" (last MAC bytes): hostname, mDNS, discovery
extern char     g_macStr[18];
extern char     g_trigStatus[96];  // last trigger input event, for /api/status   // Ethernet MAC "AA:BB:CC:DD:EE:FF"

// ── Global config ─────────────────────────────────────────────────────────────
extern AppConfig cfg;
