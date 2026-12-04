# SB Show Builder

Builds a standalone, looping light show for the **SB Pixel 16** without xLights.
Place props on a layout, wire them to ports, pick a WLED-style effect for each,
and write an SD card. The controller plays it forever on power-up, with no
network needed.

## What it does

1. **Add models**
   - **Vendor catalog**: browse the props in xLights'
     [`xlights_vendors.xml`](https://github.com/xLightsSequencer/xLights/blob/master/download/xlights_vendors.xml)
     and download the `.xmodel`.
   - **Import .xmodel file**: load models from your own disk (vendor downloads
     or xLights *Export Model*).
   - **Strip / matrix**: plain props with no xmodel.

   Custom models are fully supported. Matrix, Single Line, Arches, Tree,
   Circle, Star and Spinner models also import. The model parser comes from
   [xmodel_wiring_viewer](https://github.com/computergeek1507/xmodel_wiring_viewer).
2. **Wire it**: for each model set the start port, number of ports and pixels
   per port (max 340, the firmware's `MAX_PIXELS`). "Auto" splits the nodes
   evenly. You can also set color order, brightness and null pixels. The port
   bar at the bottom shows what is on each of the 16 ports, and port clashes
   are flagged.
3. **Pick an effect**: Solid, Blink, Strobe, Breathe, Fade, Color Wipe, Scanner,
   Colorloop, Rainbow, Palette, Theater Chase, Running Lights, Twinkle,
   Sparkle, Dissolve, Fire 2012, Meteor, Sinelon, Juggle, Lightning, Candle,
   Plasma, Color Waves, and **Image / GIF / Video**. Each effect has speed,
   intensity, 3 colors, a palette, and a direction (wiring order, left to
   right, bottom to top, or center outwards). **Apply this effect to all
   models** copies one effect to every prop. Effects are timed so the loop
   repeats without a jump.
4. **Export**: **Write to SD card…** (desktop, Chrome, Edge) or **Save as
   ZIP…** (anywhere), then put the card in the controller.

The layout plays every effect live at the show's frame rate. Drag a model to
move it, and scroll over the selected one to resize it.

Keyboard shortcuts for the selected model (Cmd instead of Ctrl on macOS; not
while typing in a field):

| Key | Does |
|---|---|
| Delete / Backspace | Remove it (the snackbar has **Undo**) |
| Ctrl+C / Ctrl+X | Copy / cut it |
| Ctrl+V | Paste a copy on the next free ports, a little to the right each time. Works across projects; a model's image/GIF/video comes with it |
| Ctrl+D | Duplicate it |
| Esc | Clear the selection |

## What goes on the card

```
/config.json            protocol 2 (FSEQ) + all 16 port settings
/sequences/<name>.fseq  uncompressed FSEQ v2, 30 s default, 40 fps
/<name>.sbshow          copy of the project, to reopen later
```

At boot the firmware merges `/config.json` from the card
(`loadConfigFromSD()`), switches to FSEQ input, and loops every `.fseq` in
`/sequences`. If the port pixel counts changed it reboots once first to resize
the output buffers. The network settings are not touched. The config is read
on every boot, so delete `config.json` from the card to go back to E1.31/DDP.

**Schedule** (the clock button in the bottom bar, saved with the project):
*Loop forever* (the default, no clock needed) or *On a schedule*: a start and
end time, the days, *Play with no time* (play or stay dark before the clock is
set) and the time zone. An end before the start runs past midnight; start =
end plays all day. It goes into the SB Pixel 16's `config.json` (`schedule`
and `clock.tz`) or the SB Player's `schedule.json` (one window; the boot
playlist covers the time before the clock is set; needs SB Player build 4).
*Upload to devices* also sets the SB Player's time zone. The device needs
network time or an RTC, or *Set from this computer* on its web page.

Used ports are packed end to end in the FSEQ frame, in port order. Unused ports
get 1 pixel at 0% brightness, so they stay dark.

## Playing from an SB Player

Instead of putting the card in the controller, you can have an
[SB Player](https://github.com/computergeek1507/sb_player_esp) stream the show
to the controllers over E1.31 or DDP. Set the export target to **Card for SB
Player**, then open **Controllers…** in the bottom bar to add the controllers
and set each one's type and IP. The card is then laid out for the player:

```
/outputs.json               one unicast E1.31 or DDP output per controller
/playlists/<name>.json      the sequence, repeated forever
/schedule.json              boot_playlist = <name>.json, no time windows
/sequences/<name>.fseq      same FSEQ as above
/sb_pixel_16/<controller>/config.json   each SB Pixel 16's setup, not for the player
/setup/<controller>.txt     setup sheet for every controller
/<name>.sbshow              copy of the project
```

### Controllers

| Type | Ports | Pixels per port | Set up by |
|---|---|---|---|
| SB Pixel 16 | 16 | 340 | Upload to devices, or its `config.json` |
| Falcon F16V4 / F16V5 | 16, or 32 with expansion | 1024 | Upload to devices |
| Falcon F48V4 / F48V5 | 48 | 704 | Upload to devices |
| Genius Pixel 8 / Pixel 16 / Pro 16 / Pro 32 | 8 / 16 / 16 / 32 | 2000 | Upload to devices |
| Falcon F16V3 / F48 (V3) | 16, 32 / 48 | 680 | Setup sheet |
| HinksPix EasyLights Pix16 / PRO V1/V2 / PRO V3 | 16 / 48 / 80 | 680 / 680 / 1024 | Setup sheet |
| Other E1.31 / DDP controller | you choose | you choose | Setup sheet |

Limits come from xLights' controller definitions (local pixel ports only, no
smart receivers). Pick a model's controller in its properties, and switch the
port bar between controllers with the drop-down on its left.

In the FSEQ frame the controllers are placed one after another, in list order,
and inside each one its used ports end to end. Controllers with no models are
left out. Each used controller needs its own IP, and no two can share one. The
player has 8 E1.31 and 8 DDP outputs, so up to 8 controllers of each.

Next to each IP (and the SB Player's), **Controllers…** shows whether the device
is **Online** (with its response time) or **Offline**, re-checked every 5 s. It
checks over HTTP, since a desktop app can't send a real ping: an SB Pixel 16 or
SB Player answers `/api/status` (hover the badge for its firmware build); other
controllers count as online when their web page answers. The badge is hidden in
the browser version, which can't reach devices (they send no CORS headers).

**Discover** (in **Controllers…**) finds SB Pixel 16s and SB Players on the
local network (a UDP broadcast on port 48950; SB Pixel 16 build 22+, SB Player
build 2+). For each one it shows the name, IP, firmware and MAC: **Use for…**
puts an SB Pixel 16 on an existing controller or adds a new one, and **Use as SB
Player** sets the player's IP. The show remembers each board's MAC, so when
DHCP gives it a new address Discover shows the old IP and offers **Update IP**.
Typing an IP by hand forgets the MAC. Discover doesn't cross routers, and isn't
in the browser version.

- **E1.31**: each controller gets its own run of universes. Set its **Start
  universe** and **Universe size** (1-512, default 510) in **Controllers…**;
  with the start left blank it numbers on from the previous E1.31 controller
  (the first starts at 1). Its ports count from its own first channel
  (start universe, channel 1). Two controllers may share universes only when
  each has its own IP (you get a warning); with multicast that is an error.
  The SB Pixel 16 does not join multicast groups, so it always needs its IP.
  Other controllers on E1.31 with no IP are sent multicast.
  Tick **Universe per port** on a controller to start each of its used
  ports on a new universe, at channel 1. The channels left between ports are
  sent as unused (black) in the sequence, and the setup sheet gets a
  "Universe per port" table (start universe, universes and channels for each
  port) for controllers that are set up that way.
- **DDP**: the player sends offsets counted from the start of the FSEQ frame,
  so a DDP controller numbers its channels from its place in the frame (what
  xLights calls "keep channel numbers"). DDP needs SB Player firmware with the
  standard DDP header (see below).

A **Card for SB Pixel 16** still holds a single SB Pixel 16, so it refuses a
show whose models are on several controllers or on another brand.

### Setup sheets

Every controller on an SB Player card gets `setup/<controller>.txt`. It holds
the IP, the input mode (E1.31 universes and size, or the DDP start channel),
and one row per port: model, pixels, start channel, universe:channel, color
order, brightness and null pixels, plus the list of unused ports. For
HinksPix, Falcon V3 and other controllers this is the way to set them up:
type the values into the controller's web page.

### Upload to devices

**Upload to devices…** (desktop app only; the devices send no CORS headers,
so a browser can't talk to them) does the setup over the network:

1. Each controller is configured:
   - **SB Pixel 16**: `POST /api/config`, the same config written to its SD
     card as `/config.json` (it would otherwise override the saved config at
     boot), then a reboot.
   - **Falcon V4/V5**: board mode and input (`BM`), E1.31 universes (`IN`),
     then one string per port (`SP`), through `PUT /api` as xLights does. The
     bank's pixel protocol and each port's gamma are kept. A board-mode change
     reboots the controller; the upload waits for it.
   - **Genius**: reads `/api/config`, sets the input mode, universes or DDP
     start channel, and each local output's start channel and pixel count,
     and writes it back. Long-range outputs are left alone.
   - Other types are skipped with a pointer to their setup sheet.
2. The sequence, playlist, schedule and `outputs.json` go to the SB Player's
   SD card through `POST /api/files`, and the player reboots and starts the
   show. Enter the player's IP in **Controllers…**.

With **Card for SB Pixel 16** it sends the sequence and `config.json` to the
controller's SD card instead, saves the config and reboots it. Any other
`.fseq` files already on that card still play in turn.

Uploads to SB devices are paced to 256 KB/s, because their web server has no
backpressure and a full-speed upload can exhaust the heap
(`sbUploadBytesPerSecond` in `lib/services/device_upload.dart`). A 30 s,
16-port show (about 20 MB) takes roughly 80 s.

Firmware needed:

- **SB Pixel 16**: this repository's firmware with `POST /api/files`
  (`firmware/SBPixel16/page_files.h`) and the DDP fixes.
- **SB Player**: sb_player_esp with `POST /api/files` and the standard DDP
  header. Older players can still be set up with a card, over E1.31.

### Setting up by hand

1. Set up each controller: copy an SB Pixel 16's `sb_pixel_16/<controller>/config.json`
   to the root of its own SD card and power it up (it keeps the setting after
   the card is removed), or enter the values from `setup/<controller>.txt`.
2. Put the card in the **player** and power it up. It imports `outputs.json`
   (renaming it to `outputs.imported.json`) and starts the playlist at once,
   without waiting for a clock.

`schedule.json` replaces any schedule already on the card. Add time windows in
the player's web UI if the show should only run at certain hours.

## Images, GIFs and video

Choose **Image / GIF / Video** as the effect, then **Load image / GIF / video…**.
Media is shrunk to 96 px on its longest side and stored inside the project.
**Fit** can be stretch, fit, fill, or **across whole layout**: give every
model the same clip with that fit and the picture spans all of them.

- PNG, JPG, GIF (animated), BMP and WebP work everywhere.
- Video (mp4, mov, mkv, webm, ...) needs [ffmpeg](https://ffmpeg.org) on the
  PATH (`winget install ffmpeg`) and works in the desktop app only. The first
  30 s are used, at 20 fps.

## Projects

**Save project** writes a `.sbshow` file (JSON, including any media).
**Open project** loads one. The current project is also autosaved and reopens
on the next launch.

## Run / build

```
flutter run -d windows        # desktop (also macos / linux)
flutter run -d chrome         # web
flutter build windows         # -> build\windows\x64\runner\Release\
flutter build web --release   # -> build\web\
flutter test                  # SB_NETWORK=1 also runs the live vendor test
```

### CI

`.github/workflows/build-show-builder.yml` analyzes and tests the app, then
builds the Windows and web versions as downloadable artifacts. On pushes to
`main` it also publishes the web app to
https://computergeek1507.github.io/sb_pixel_16/. GitHub Pages must be set to
**Source: GitHub Actions** (repo Settings → Pages) once for this to work.

Releases:

- Every push to `main` that changes the app replaces the
  [`show-builder-latest`](https://github.com/computergeek1507/sb_pixel_16/releases/tag/show-builder-latest)
  pre-release with fresh `SBShowBuilder-windows.zip` and `SBShowBuilder-web.zip` files.
- Pushing a tag such as `show-builder-v1.0.0` (`git tag show-builder-v1.0.0 &&
  git push origin show-builder-v1.0.0`) creates a permanent release. The exe
  is stamped with version 1.0.0.

### Web build differences

- **Write to SD card…** works in Chrome and Edge, which can write into a folder
  you pick (File System Access API). The browser asks for permission the
  first time. In Firefox and Safari, use **Save as ZIP…** and unzip it to the
  card.
- Video is not available. Images and GIFs work.
- **Upload to devices…** is not available: controllers and players send no
  CORS headers, so the browser can't read their replies. Use the desktop app.
- Vendor sites don't send CORS headers, so the vendor catalog goes through the
  same proxy as xmodel_wiring_viewer (`lib/services/web_cors_proxy.dart`).
  **Import .xmodel file** needs no proxy.

The icon is drawn by `assets/icon/make_icon.py` (Pillow). Regenerate the
platform icons with `dart run flutter_launcher_icons`.
