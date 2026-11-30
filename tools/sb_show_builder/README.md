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
   intensity, 3 colours, a palette, and a direction (wiring order, left to
   right, bottom to top, or centre outwards). **Apply this effect to all
   models** copies one effect to every prop. Effects are timed so the loop
   repeats without a jump.
4. **Export**: **Write to SD card…** (desktop, Chrome, Edge) or **Save as
   ZIP…** (anywhere), then put the card in the controller.

The layout plays every effect live at the show's frame rate. Drag a model to
move it, and scroll over the selected one to resize it.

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

Used ports are packed end to end in the FSEQ frame, in port order. Unused ports
get 1 pixel at 0% brightness, so they stay dark.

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
- Vendor sites don't send CORS headers, so the vendor catalog goes through the
  same proxy as xmodel_wiring_viewer (`lib/services/web_cors_proxy.dart`).
  **Import .xmodel file** needs no proxy.

The icon is drawn by `assets/icon/make_icon.py` (Pillow). Regenerate the
platform icons with `dart run flutter_launcher_icons`.
