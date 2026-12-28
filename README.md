# SBPixel16

[![Build Firmware](https://github.com/computergeek1507/sb_pixel_16/actions/workflows/build-firmware.yml/badge.svg)](https://github.com/computergeek1507/sb_pixel_16/actions/workflows/build-firmware.yml)
[![KiCad Export](https://github.com/computergeek1507/sb_pixel_16/actions/workflows/kicad-export.yml/badge.svg)](https://github.com/computergeek1507/sb_pixel_16/actions/workflows/kicad-export.yml)
[![Build SB Show Builder](https://github.com/computergeek1507/sb_show_builder/actions/workflows/build.yml/badge.svg)](https://github.com/computergeek1507/sb_show_builder/actions/workflows/build.yml)

A 16-port WS2812 pixel controller built on the **ESP32-P4**. It drives all 16 LED
strips simultaneously using the ESP32-P4's PARLIO peripheral for glitch-free parallel
DMA output. Pixel data comes from Ethernet (E1.31/sACN or DDP) or from **FSEQ
sequences played off a microSD card** in a standalone loop.

> **⚠️ WIP — Do not use.** Both the hardware and firmware are under active
> development and have not been fully validated.

This repository contains both the open-source **hardware** (KiCad 10) and the
**firmware** (Arduino / ESP-IDF).

---

## Features

- **16 parallel pixel outputs** — all strips clocked out together via PARLIO DMA,
  no RMT channel juggling.
- **Network input** — E1.31 (sACN, UDP 5568) or DDP (UDP 4048), selectable at runtime.
- **Standalone FSEQ playback** — plays uncompressed FSEQ v2 sequences (full or sparse)
  from a microSD card, looping the whole `/sequences` folder forever. No network needed.
- **FPP remote mode** — plays its SD card sequences in sync with an FPP player
  (MultiSync), and shows up in FPP's MultiSync page and xLights' discovery.
- **Single-universe DMX512 output** — optional, generated on UART1 (250 kbaud, 8N2).
- **Web UI + REST API** — configure network, protocol, and per-port settings from a
  browser; config persists in LittleFS as `/config.json`.
- **On-OLED network setup** — set DHCP / static IP / gateway from the front-panel
  buttons, no computer required.
- **Over-the-air updates** — firmware and filesystem images can be flashed from the web UI.
- **Per-port configuration** — pixel count, start channel, color order, brightness,
  null/sacrificial pixels, and pixel grouping.
- **On-board 128×64 SSD1306 OLED** — shows IP, protocol, FPS, packet count, input
  voltages, SD status, and the currently playing sequence.
- **Two input-voltage monitors** — oversampled ADC readings (V1/V2) shown on the OLED.
- **Built-in test patterns** — cycle red / green / blue / rainbow with the on-board
  buttons; power-up RGB self-test on every boot.

---

## Repository layout

```
.
├── firmware/SBPixel16/     Arduino sketch (ESP32-P4)
│   ├── SBPixel16.ino        main app: setup/loop, config, Ethernet, parsers
│   ├── SBPixel16.h          board pin map & config structs
│   ├── parlio_ws2812.h      PARLIO parallel WS2812 DMA driver
│   ├── dmx_output.h         single-universe DMX512 output
│   ├── fseq_player.h        microSD FSEQ v2 player (uncompressed/sparse)
│   ├── fpp_sync.h           FPP MultiSync discovery + remote mode
│   ├── net_menu.h           two-button OLED network editor
│   ├── data/                web UI source (packed into the LittleFS image)
│   └── page_*.h             web UI pages + REST API handlers
├── hardware/                KiCad 10 project (schematics, PCB, libraries)
│   └── ESP32-P4_16.*        board design files
└── LICENSE                  CC BY-NC 4.0 (firmware)
```

---

## Firmware

### Target

- **Board:** ESP32-P4 (Arduino-ESP32 3.x), e.g. Waveshare ESP32-P4-ETH
- **Ethernet PHY:** IP101GRI (RMII)
- **microSD:** the module's SDIO slot (4-bit) — used for FSEQ playback
- **Partition:** Default 4MB with SPIFFS (1.2 MB app / 1.5 MB filesystem)

### Required libraries

Install via the Arduino Library Manager:

| Library | Source |
| --- | --- |
| ESPAsyncWebServer | github.com/ESP32Async/ESPAsyncWebServer |
| AsyncTCP | github.com/ESP32Async/AsyncTCP |
| ArduinoJson | arduinojson.org |
| Adafruit GFX + Adafruit SSD1306 | Adafruit (OLED display) |
| RTClib | Adafruit (RTC module) |

### Build & flash

1. Install the ESP32 board package (Arduino-ESP32 **3.x**) and select an **ESP32-P4** board.
2. **Enable PSRAM** (Tools → PSRAM → *Enabled* = `-DBOARD_HAS_PSRAM`). The module has
   PSRAM but the board default is *Disabled*, which leaves it uninitialized.
3. Set the partition scheme to **Default 4MB with SPIFFS** (HW3: Flash Size **8MB** and
   **8M with spiffs**, because the Wi-Fi code needs the room).
4. Open `firmware/SBPixel16/SBPixel16.ino`, compile, and upload.
5. Upload the web UI: flash the LittleFS filesystem image — a prebuilt
   `SBPixel16.littlefs.bin` is provided, or re-flash it over the air from the web UI.

**No build tools?** Download the zip from the repo's **Releases** page, unzip it and run
`python flash.py --web` in it (Windows or Linux, Python 3.10+).

**Or use the script** from the repo (Windows and Linux, Python 3.8+): `python flash.py` builds and flashes
over USB (`python3` on Linux). It needs `arduino-cli` (bundled with the Arduino IDE on Windows; on
Linux install it on your PATH), the esp32 3.3.13 core and the libraries above. It builds for the
chip revision it finds (in the IDE, set Tools → Chip Variant to match). Add `--hw 2` for an
HW2 board, `--web` to update the web UI too (saved settings are kept), `--help` for the rest.

**SD card:** must be **FAT32** (or FAT16) — exFAT is compiled out of ESP-IDF's FatFs.
Most cards over 32 GB ship as exFAT; `/api/status` then reports `"sdError":"unformatted"`
and the OLED shows *SD: not FAT32*. Use the **Format SD** button on the **SD Card** page to fix it.

On first boot with no `/config.json`, the firmware writes sensible defaults
(DHCP on, E1.31, 100 pixels/port, RGB order, 30% brightness).

**Board revisions:** the default build targets **HW1** (original pin map). Build for
the revised **HW2** board (pixel ports 12–16 rerouted off the USB pins onto
GPIO32/33/46/47/48) with `-DHW_VERSION=2`.

**HW3 (24 ports, proof of concept):** `-DHW_VERSION=3` or `flash.py --hw 3` drives 24 ports through
three 74AHCT595 shift registers from 6 GPIOs. Ports 17–24 are differential, on two RJ45 jacks. It is
made for the Waveshare ESP32-P4-NANO. The schematic is in [hardware/HW3](hardware/HW3) ([PDF](hardware/HW3/SB_Pixel_24.pdf)), there is no PCB yet. See [hardware/HW3_OUTPUTS.md](hardware/HW3_OUTPUTS.md) for the wiring and how to try it.

**HW3 Wi-Fi:** the NANO's Wi-Fi chip can join a network, or make its own (then open
`http://192.168.4.1`). Off by default; set it up on the **Network** page and reboot.

- With the cable plugged in, Ethernet is preferred. Don't connect both to the same network.
- For pixel data Ethernet is the better choice: Wi-Fi drops and delays packets. Web pages, FPP
  remote mode and FSEQ playback from SD need far less.
- The password is kept outside `config.json`, so exports and `/config.json` don't show it. A
  `config.json` on the SD card can set it: `"wifi":{"mode":1,"ssid":"…","password":"…"}`
  (mode 0 off, 1 join, 2 own network). The card keeps that file as `config_old.json`.
- If the Wi-Fi chip doesn't answer, the board restarts up to twice, then runs without Wi-Fi until
  the next power cycle.
- The Network page shows the Wi-Fi chip's own firmware version. If it differs from the expected
  one and Wi-Fi misbehaves, update the chip with the core's *ESP_HostedOTA* example.

**Prebuilt binaries:** every push builds the firmware (HW1/HW2/HW3, each for `pre3` and `v3` ESP32-P4 chips) and the KiCad fabrication
outputs in CI — download them from the repo's **Actions** tab. When flashing over
serial after an OTA, use `flash.py` (below), or first run `esptool.py erase-region
0xe000 0x2000`, otherwise the bootloader keeps booting the previous OTA partition.

### Flashing a prebuilt binary manually (without `flash.py`)

`flash.py --web` (above) already does this; use these steps only without Python, or
for manual control. Each release zip / `Actions` artifact has, per board + chip variant:

| File | Contents | Flash offset |
| --- | --- | --- |
| `SBPixel16.ino.bootloader.bin` | second-stage bootloader | `0x2000` |
| `SBPixel16.ino.partitions.bin` | partition table | `0x8000` |
| `boot_app0.bin` | tells the bootloader which OTA slot to boot | `0xe000` |
| `SBPixel16.ino.bin` | the app | `0x10000` |
| `web.littlefs.bin` (release zip) / `SBPixel16.littlefs.bin` (repo) | web UI filesystem (LittleFS) | `0x290000` (HW3: `0x670000`) |

1. Install [esptool](https://docs.espressif.com/projects/esptool/en/latest/esp32/): `pip install esptool`.
2. Connect the board over USB and note its serial port (e.g. `COM5` on Windows, `/dev/ttyUSB0` on Linux). Most ESP32-P4 boards auto-reset into the bootloader; if flashing doesn't start, hold **BOOT**, tap **RESET**, then release **BOOT**.
3. Flash everything at its offset in one command (paths below match the release zip's `firmware/HW1-v3/` folder — adjust for your board/chip):

   ```
   esptool.py --chip esp32p4 --port COM5 write_flash \
     0x2000   SBPixel16.ino.bootloader.bin \
     0x8000   SBPixel16.ino.partitions.bin \
     0xe000   boot_app0.bin \
     0x10000  SBPixel16.ino.bin \
     0x290000 web.littlefs.bin
   ```

   Drop the last line to leave the existing web UI/`/config.json` alone (e.g. when
   re-flashing just a firmware update).
4. Power-cycle or reset the board; it boots straight into the new firmware.

On a board that's already flashed, it's usually easier to update it from the **OTA**
page in the web UI (or `POST /api/ota/firmware` / `/api/ota/filesystem`) instead of
reflashing over serial.

**Making a release:** push a tag `v<FW_VERSION>-b<FW_BUILD>` matching `SBPixel16.h`, e.g.
`v1.0.0-b31`. CI builds everything and publishes the zip with `flash.py`.

### REST API

| Method | Endpoint | Purpose |
| --- | --- | --- |
| GET | `/api/status` | Runtime stats (FPS, packet counts, voltages, SD/FSEQ status, `uptime` in seconds since boot) |
| GET | `/api/config` | Current configuration as JSON |
| POST | `/api/config` | Update configuration |
| GET | `/api/wifi` | HW3: Wi-Fi state, address, signal and chip firmware version |
| POST | `/api/reboot` | Reboot the controller |
| POST | `/api/ota/firmware` | Upload a firmware image |
| POST | `/api/ota/filesystem` | Upload a filesystem (web UI) image |
| POST | `/api/files?path=…[&offset=N&total=T]` | Write one file to the SD card (multipart): `/config.json` (applied once at the next boot, then renamed `config_old.json`) or `/sequences/<name>.fseq`. Written to `<path>.part` and swapped in when complete (closed first if it's the sequence playing); the playlist is rescanned, no reboot needed. Pixel output pauses meanwhile. With `offset`/`total` the request is one piece of the file starting at byte `offset` (409 if that isn't where the `.part` ends); the piece reaching `total` installs it. Large files must be sent in pieces or paced (no TCP backpressure): the **Upload** button on the **SD Card** page sends 32 KB pieces one at a time, [SB Show Builder](https://github.com/computergeek1507/sb_show_builder) sends 256 KB/s |
| POST | `/api/sd/format?confirm=yes` | Erase the SD card and format it FAT32 (MBR, 32 KB clusters). Runs in the background; poll `/api/status` → `sdFormat` (`running` → `ok`/`failed`). Also the **Format SD** button on the **SD Card** page |
| GET | `/api/sd/files` | SD card contents: free space, `config.json`, and each file in `/sequences` with FSEQ details (frames, frame time, length, channels) and whether it plays. Shown on the **SD Card** page |
| GET | `/api/sd/download?path=…` | Download one file in `/sequences/` or the card root, as an attachment. Also the **Download** links on the **SD Card** page |
| POST | `/api/sd/delete?path=…` | Delete one file in `/sequences/` or the card root (sequence, leftover `.part`, `config.json`). If it's the sequence playing, playback stops first; the playlist is rescanned, no reboot needed. Also the **Delete** buttons on the **SD Card** page |
| POST | `/api/test?mode=N[&port=P][&color=RRGGBB]` | Test pattern: 0 off, 1 red, 2 green, 3 blue, 4 rainbow, 5 port cycle (2s, red/blue by odd/even), 6 white, 7 one port `P` (1-16) in `color`, 8 port *N* lights its first *N* pixels white (count them to read the port number), 9 port cycle (1s, port 1 blue, every other port red). Overrides input until off. Also the **Test** page |
| POST | `/api/trigger?input=1\|2` | Fire trigger input 1 (GPIO22) or 2 (GPIO23) as if it closed. The result shows as `trigger` in `/api/status`. Also the **Test** buttons on the **Inputs** page |
| POST | `/api/play` | Body `{"file":"name.fseq"}` — plays one sequence from `/sequences` once, over whatever is showing; it resumes once the file ends. Same body as SB Player's own `/api/play` |
| POST | `/api/stop` | Ends a sequence started by `/api/play` (or a trigger) early. No effect otherwise |
| POST | `/api/time?epoch=N` | Set the clock (and the RTC, if fitted) to unix time `N`. The **Schedule** page's *Set from this computer* uses it, for a network with no time server |

### Show schedule (FSEQ mode)

In FSEQ mode (playing sequences from the SD card) the controller either **loops forever**, the default, which needs no clock, or plays **on a schedule**: a start and end time on chosen days of the week. Set it on the **Schedule** page, or in `config.json`:

```json
"schedule": { "enabled": true, "start": "17:00", "end": "23:00", "days": 127, "playNoTime": true },
"clock":    { "tz": "EST5EDT,M3.2.0,M11.1.0", "ntp": "pool.ntp.org", "rtc": "DS3231" }
```

- `days` is a bit mask, bit 0 = Sunday … bit 6 = Saturday (127 = every day). An end before the start runs past midnight and belongs to the day it starts on; start = end plays all day.
- Outside the window the outputs are dark, and each window starts again at the first sequence.
- **Play with no time** (`playNoTime`): what to do while the clock isn't set — play anyway (default) or stay dark.
- The schedule is ignored in E1.31, DDP and FPP remote mode.

The time comes from, best first: **network time** (`ntp`, re-synced hourly) in the POSIX time zone `tz` (daylight saving included); an **RTC module** (`rtc`: DS3231, PCF8523, DS1307 or `none`) wired to the OLED's I2C pins (GPIO7 SDA / GPIO8 SCL), read at boot and set whenever network time or the web page sets the clock, so the schedule survives power cuts with no network; or **Set from this computer** on the Schedule page. The clock also survives a software restart (reboot, OTA). `/api/status` reports `localTime`, `timeSource` (`ntp`, `rtc`, `manual`, `kept`, `none`), `rtc` (found), `schedule` and `show` (`always`, `on`, `off`, `no time, playing`, `no time, dark`). The OLED shows a spinner next to the playing sequence, and a line with the time and schedule: "Fri 12:25  Loop", "12:25 on til 23:00" or "12:25 off til 17:00".

### Trigger inputs (GPIO22 / GPIO23)

The 4-pin **GPIO** header J19 has two trigger inputs: pin 3 = GPIO22 (input 1), pin 1 = GPIO23 (input 2), pins 2 and 4 = GND. They are active low with internal pull-ups, so wire a button, PIR or relay contact from an input to GND. An input fires when it closes (debounced, once per press). On the **Inputs** page, or in `config.json`, each input can:

- **play a sequence** from the SD card once (`action` 1, `fseq`). It plays over whatever is showing (the SD playlist, E1.31 or DDP; network data is dropped meanwhile), even outside the schedule, then the show carries on. In FSEQ mode the sequence it interrupted starts again from its top. Firing again while it plays starts it over.
- **run an FPP preset slot** (`action` 2, `slot` 1-255): `POST http://<fppHost>/api/command` with FPP's *Trigger Command Preset Slot* command, which runs the Command Preset with that **Preset Slot** number (FPP: Content Setup > Command Presets).
- **start a playlist** (`action` 3, `playlist`): plays a named list of sequences from the SD card, once in order or looping forever (per the playlist file's own `repeat`), the same way a single sequence does — over whatever is showing, then the show carries on. The playlist is a JSON file at `/playlists/<name>.json` (upload it via `POST /api/files?path=/playlists/<name>.json`), in the same format [SB Player](https://github.com/computergeek1507/sb_player_esp) uses:
  ```json
  { "repeat": true, "entries": ["show1.fseq", "show2.fseq"] }
  ```
  `entries` are file names under `/sequences` (not full paths).

```json
"triggers": { "fppHost": "192.168.1.50",
              "inputs": [ { "action": 1, "fseq": "/sequences/door.fseq", "slot": 1, "playlist": "" },
                          { "action": 3, "fseq": "", "slot": 1, "playlist": "halloween.json" } ] }
```

`/api/status` reports `inputs` (`[true, false]` = input 1 closed) and `trigger`, the last event, such as "GPIO23: FPP 192.168.1.50 preset slot 3: Preset Triggered".

### Discovery

Each board names itself `SBPixel16-A1B2` from the last two bytes of its Ethernet MAC (shown at the top of the OLED), and [SB Show Builder](https://github.com/computergeek1507/sb_show_builder)'s **Discover** button finds it:

- **UDP**: send the 10 bytes `SBDISCOVER` to port **48950** (broadcast is fine). The board answers the sender with one JSON datagram: `{"sb":1,"type":"sbpixel16","name":"SBPixel16-A1B2","mac":"…","version":"1.0.0","build":22,"port":80}`. Its IP is the reply's source address.
- **mDNS**: `http://sbpixel16-a1b2.local/`, services `_http._tcp` and `_sbshow._tcp` (TXT: `type`, `mac`, `version`, `build`).

`firmware/SBPixel16/sb_discovery.h` is shared with the SB Player firmware (keep the copies the same). `/api/status` also reports `name` and `mac`.

**FPP and xLights** find the board too, in every input mode: it answers FPP MultiSync pings (UDP **32320**; multicast 239.70.80.80, broadcast or unicast) and announces itself at power-up, when the input protocol changes and once an hour. FPP has no system type for this board, so it is listed as an *other* system (type `0xC0`), model `SBPixel16`, with its channel ranges and mode (remote, player for FSEQ, bridge for E1.31/DDP). xLights' FPP Connect doesn't upload to that type; use the **SD Card** page or SB Show Builder.

### FPP remote mode

Set the input protocol to **FPP Remote** (Network page, or `protocol: 3`) and the board follows an FPP player, playing its own copy of each sequence from the SD card:

1. On the player, turn on **Send MultiSync Packets** (multicast or broadcast; with unicast, add this board's IP to the remotes).
2. Put every sequence in `/sequences` on this board's card, with the **same file name** as on the player. It must be **uncompressed** FSEQ v2, even if the player's copy is compressed. The frame rate may differ: the board follows the player's time, not its frame numbers.

The board starts, stops and seeks with the player, joins in the middle of a sequence if it was off when it started, and is dark when the player is stopped. Between packets it keeps its own time, so if the player disappears the sequence plays to its end. A trigger input's sequence plays over the show, which is then picked up again at the right place. Only sequence sync is used: no audio/video and no FPP commands.

The dashboard and OLED show the player followed, the sequence, and any the board can't play. `/api/status` reports `fppPackets`, `fppMaster` and `fppMissing` (the sequence that is missing from the card or won't play; the SD Card page says why).

### Key defaults

- Refresh rate: ~40 fps (25 ms frame interval)
- Max pixels per port: 340 (configurable in `SBPixel16.h`)
- Input protocols: `0` = E1.31, `1` = DDP, `2` = FSEQ (SD card), `3` = FPP remote (SD card)
- Data timeout: outputs blank after 1 s with no packets
- E1.31 UDP port 5568 · DDP UDP port 4048 · HTTP port 80
- DDP: standard v1 header (offset in bytes 4–7, length in 8–9, optional
  timecode). Every data packet is applied, not only the one with PUSH set, and
  data type 0 (what xLights and FPP send), 0x01 or 0x0B is accepted.

### Front-panel controls (two buttons)

| Button | Action |
| --- | --- |
| **BTN1** tap | Cycle test pattern: Off → Red → Green → Blue → Rainbow → Off |
| **BTN2** tap | Stop the test pattern |
| **BTN2** hold (~1.5 s) | Open the `NETWORK SETUP` menu on the OLED |

**In the network menu:** **BTN1** changes the value under the cursor (hold to
auto-repeat), **BTN2** advances to the next field. Order: DHCP on/off → IP →
gateway → *Save & reboot*. Saving writes the config and reboots; 30 s of inactivity
cancels. Lets you set a static IP without a computer.

### FSEQ playback (microSD)

The microSD card is mounted at boot in every mode — its status shows on the OLED
(a card icon in the header) and the web dashboard. Set the input protocol to **FSEQ**
(Network page, or `protocol: 2`) to play from it: the controller scans **`/sequences`**
for `*.fseq` files, plays them alphabetically, and loops the whole folder forever — no
network connection required.

- **Format:** FSEQ v2, **uncompressed only** (full or sparse frames). Export from
  xLights / FPP with *No Compression*. Compressed files are skipped.
- **Channel mapping:** frame channels map to ports by each port's **Start Ch.**, exactly
  like E1.31/DDP — so brightness, color order, and grouping all still apply.
- The OLED and the web dashboard show the mounted card and the sequence now playing.
- **`config.json` on the card** (written by SB Show Builder, or by hand) is merged over
  the saved settings at the next boot, saved, then renamed to **`config_old.json`**, so it
  is applied once: changes made later on the web pages (e.g. switching to E1.31) stay until
  a new `config.json` is written. The SD Card page shows it as *Applied*.
  If the board boots with no saved settings (or only the factory defaults), it restores
  them from `config_old.json`. Flashing a new filesystem image over OTA keeps the
  running settings.

### SB Show Builder

[SB Show Builder](https://github.com/computergeek1507/sb_show_builder) (its own repo) is a Flutter app (Windows/macOS/Linux/web)
that builds a looping show for this controller without xLights: pick props from the xLights
vendor catalog or local `.xmodel` files, assign ports, choose a WLED-style effect (or an
image/GIF/video) per prop, set a schedule, and write `config.json` + `sequences/*.fseq`
straight to the SD card or upload them over the network. Its **xLights** page converts an
xLights show's sequences for this controller, and **Set up an SB Pixel 16…** sends the
port settings of a controller in an xLights show (protocol, universes, pixel counts, start
channels, nulls, grouping, brightness, color order) straight to the board.
**Try it in the browser:** https://computergeek1507.github.io/sb_show_builder/ ·
**Windows:** [latest build](https://github.com/computergeek1507/sb_show_builder/releases/tag/show-builder-latest)
(or a versioned release from its **Releases** page).

---

## Hardware

The board is a KiCad 10 open-hardware design (`hardware/ESP32-P4_16.*`) with 16 buffered
pixel outputs, dual power inputs with voltage monitoring, an SSD1306 OLED, two buttons,
and RMII Ethernet.

Design files, interactive BOM, and part list are published on the upstream project:

- **Interactive BOM:** https://computergeek1507.github.io/PB_16/ESP32-P4_16/bom/ibom
- **Part BOM (.ods):** https://github.com/computergeek1507/PB_16/raw/master/ESP32-P4_16/ESP32-P4_16_BOM.ods

![ESP32-P4 16 board](hardware/ESP32-P4_16.png)

---

## Licensing

Both the **firmware** and the **hardware** are licensed under **CC BY-NC 4.0**
(see [LICENSE](LICENSE)) — free to share and adapt for non-commercial use with
attribution.

Copyright © 2025 Scott Hanson.
