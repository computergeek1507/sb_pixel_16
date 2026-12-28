#!/usr/bin/env python3
"""Build the SBPixel16 firmware and flash it to the controller over USB serial.

Works on Windows and Linux. From a release download it flashes the firmware in
the firmware/ folder and needs only Python 3.10+; the first run downloads
esptool into a .venv folder beside this script. From the git repository it
builds the firmware first, which needs arduino-cli (bundled with the Arduino
IDE on Windows) and the esp32 board package.

Builds for the chip revision it finds: ESP32-P4 v3.x and earlier chips need
different firmware, and the wrong one never gets past the bootloader.

Writes the bootloader, partition table, OTA selector and app. The LittleFS
partition (web UI + saved settings) is left alone unless --web is given.
Resetting the OTA selector makes the controller boot the app just flashed,
even if it was last updated over the air.

  python flash.py               flash an HW1 board
  python flash.py --hw 2        revised board (ports 12-16 rerouted)
  python flash.py --hw 3        24-port board (shift registers)
  python flash.py --web         also update the web UI, keeping saved settings
  python flash.py --port COM6   choose the port (Linux: --port /dev/ttyACM0)
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

CORE_VERSION = "3.3.13"     # same as .github/workflows/build-firmware.yml
FQBN = "esp32:esp32:esp32p4:PSRAM=enabled"
# ESP32-P4 v3.x silicon can't run firmware built for earlier chips, or vice versa.
CHIP_VARIANT = {"pre3": "prev3", "v3": "postv3"}
# Flash layout per board revision: Arduino board options, flash size, and where
# "spiffs" (the web UI and settings) sits. HW3 has Wi-Fi, which doesn't fit the 4MB one.
LAYOUT_4MB = ("", "4MB", "0x290000", "0x160000")
LAYOUT_8MB = (",FlashSize=8M,PartitionScheme=default_8MB", "8MB", "0x670000", "0x180000")
LAYOUT = {1: LAYOUT_4MB, 2: LAYOUT_4MB, 3: LAYOUT_8MB}
RELEASE_DEPS = ["esptool==5.7.0", "littlefs-python==0.19.2"]
FS_ARGS = ["-b", "4096", "-p", "256", "-s"]     # then the size
USB_VIDS = {0x1A86, 0x10C4, 0x0403, 0x303A}  # CH34x, CP210x, FTDI, Espressif

WINDOWS = os.name == "nt"
EXE = ".exe" if WINDOWS else ""
HOME = Path.home()
ROOT = Path(__file__).resolve().parent
SKETCH = ROOT / "firmware" / "SBPixel16"
RELEASE = not SKETCH.exists()       # a release download: prebuilt, no sources
if WINDOWS:
    LOCAL = Path(os.environ.get("LOCALAPPDATA", HOME / "AppData/Local"))
    ESP = LOCAL / "Arduino15/packages/esp32"
else:
    ESP = HOME / ".arduino15/packages/esp32"


class FlashError(Exception):
    pass


def say(msg):
    print(msg, flush=True)   # keep order with the tools' own output


def run(cmd):
    cmd = [str(c) for c in cmd]
    code = subprocess.run(cmd).returncode
    if code:
        name = "esptool" if "esptool" in cmd else Path(cmd[0]).name
        raise FlashError(f"{name} failed (exit code {code}).")


def enter_venv():
    """Release mode: rerun this script in a private venv that has esptool."""
    venv = ROOT / ".venv"
    python = venv / ("Scripts/python.exe" if WINDOWS else "bin/python")
    if Path(sys.prefix).resolve() == venv.resolve():
        return
    if sys.version_info < (3, 10):
        raise FlashError("Python 3.10 or newer is needed.")
    ready = venv / "ready.txt"
    if not ready.exists() or ready.read_text() != " ".join(RELEASE_DEPS):
        say("First run: downloading esptool...")
        try:
            run([sys.executable, "-m", "venv", "--clear", venv])
        except FlashError:
            raise FlashError("Could not create a Python venv. On Kubuntu/Ubuntu run:\n"
                             "  sudo apt install python3-venv")
        run([python, "-m", "pip", "install", "--quiet", "--disable-pip-version-check",
             *RELEASE_DEPS])
        ready.write_text(" ".join(RELEASE_DEPS))
    sys.exit(subprocess.run([str(python), __file__, *sys.argv[1:]]).returncode)


def run_esptool(esptool, serial, baud, args):
    """Run esptool, retrying at lower speeds. Starting a read or write over is safe."""
    speeds = [baud] + [b for b in (460800, 230400, 115200) if b < baud]
    for i, speed in enumerate(speeds):
        try:
            return run([*esptool, *serial, "--baud", speed, *args])
        except FlashError:
            if i + 1 == len(speeds):
                raise
            say(f"\nFailed at {speed} baud; trying again at {speeds[i + 1]}...")
            time.sleep(1)


def find_tool(pattern):
    hits = sorted(ESP.glob(pattern), key=lambda p: p.stat().st_mtime)
    if not hits:
        raise FlashError(f"{ESP / pattern} not found. Install the esp32 board package:\n"
                         f"  arduino-cli core install esp32:esp32@{CORE_VERSION}")
    return hits[-1]


def find_arduino_cli():
    found = shutil.which("arduino-cli")
    if found:
        return found
    if WINDOWS:
        ide = "Arduino IDE/resources/app/lib/backend/resources/arduino-cli.exe"
        places = [Path(os.environ.get("ProgramFiles", "C:/Program Files")) / ide,
                  LOCAL / "Programs" / ide]
    else:
        places = [HOME / ".local/bin/arduino-cli", HOME / "bin/arduino-cli"]
    for p in places:
        if p.exists():
            return p
    raise FlashError("arduino-cli not found. Install it from "
                     "https://arduino.github.io/arduino-cli/ and put it on your PATH.")


def cli_config():
    """Use the Arduino IDE's settings, if any, to find the same libraries."""
    cfg = HOME / ".arduinoIDE/arduino-cli.yaml"
    return ["--config-file", cfg] if cfg.exists() else []


def usb_ports():
    if RELEASE:
        from serial.tools import list_ports     # installed with esptool
        return [p.device for p in list_ports.comports() if p.vid in USB_VIDS]
    cmd = [str(c) for c in [find_arduino_cli(), "board", "list", "--json", *cli_config()]]
    res = subprocess.run(cmd, stdout=subprocess.PIPE)
    if res.returncode:
        raise FlashError("Could not list the serial ports; pass --port.")
    ports = []
    for entry in json.loads(res.stdout).get("detected_ports") or []:
        port = entry.get("port", {})
        vid = port.get("properties", {}).get("vid")
        if vid and int(vid, 16) in USB_VIDS:
            ports.append(port["address"])
    return ports


def find_port():
    ports = usb_ports()
    if not ports:
        raise FlashError("No USB serial adapter found. Plug in the controller, or pass --port.")
    if len(ports) > 1:
        raise FlashError("Several USB serial adapters found; choose one with --port: "
                         + ", ".join(ports))
    return ports[0]


def detect_chip(esptool, port):
    say(f"Checking the chip on {port}...")
    res = subprocess.run([*map(str, esptool), "--chip", "esp32p4", "--port", port, "--no-stub",
                          "chip-id"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    text = res.stdout.decode(errors="replace")
    m = re.search(r"revision v(\d+)\.(\d+)", text)
    if res.returncode or not m:
        raise FlashError(f"{text.strip()}\nCould not identify the chip. Close any serial monitor, "
                         "or hold BOOT, tap RESET and retry.")
    say(f"Found an ESP32-P4 v{m[1]}.{m[2]}")
    return "v3" if int(m[1]) >= 3 else "pre3"


def fresh_dir(path):
    if path.exists():
        shutil.rmtree(path)


def open_image(path):
    from littlefs import LittleFS
    data = path.read_bytes()
    fs = LittleFS(block_size=4096, block_count=len(data) // 4096, read_size=256,
                  prog_size=256, mount=False)
    fs.context.buffer = bytearray(data)
    fs.mount()
    return fs


def unpack_config(image, work, fs_size):
    """Return (config.json or None, whether the image holds the web UI)."""
    if RELEASE:
        from littlefs import LittleFSError
        try:
            fs = open_image(image)
            names = fs.listdir("/")
            config = None
            if "config.json" in names:
                with fs.open("/config.json", "rb") as f:
                    config = f.read()
            return config, "index.html" in names
        except LittleFSError:
            return None, False
    old = work / "old"
    fresh_dir(old)
    # mklittlefs needs forward slashes to create the folder, and exits 0 even
    # on a corrupt image, so check for the files themselves.
    mklfs = find_tool(f"tools/mklittlefs/*/mklittlefs{EXE}")
    subprocess.run([str(c) for c in [mklfs, "-u", old.as_posix(), *FS_ARGS, fs_size, image]],
                   stdout=subprocess.DEVNULL)
    config = old / "config.json"
    return config.read_bytes() if config.exists() else None, (old / "index.html").exists()


def make_web_image(config, work, image, fs_size):
    """Build the web UI image, with the saved settings in it if there are any."""
    if RELEASE:
        # Add to the image from the release, so its on-disk format stays as built.
        fs = open_image(ROOT / "firmware" / "web.littlefs.bin")
        if config:
            with fs.open("/config.json", "wb") as f:
                f.write(config)
        fs.unmount()
        image.write_bytes(fs.context.buffer)
        return
    stage = work / "web"
    fresh_dir(stage)
    shutil.copytree(SKETCH / "data", stage)
    if config:
        (stage / "config.json").write_bytes(config)
    run([find_tool(f"tools/mklittlefs/*/mklittlefs{EXE}"), "-c", stage, *FS_ARGS, fs_size, image])


def fetch_config(esptool, serial, baud, work, fs_offset, fs_size):
    """Read the saved settings back from the controller; None if there are none."""
    say("Reading the saved settings from the controller...")
    old_bin = work / "old.littlefs.bin"
    run_esptool(esptool, serial, baud, ["read-flash", fs_offset, fs_size, old_bin])

    # A never-used partition is all 0xFF, including the two superblocks.
    if not old_bin.read_bytes()[:8192].strip(b"\xff"):
        say("The filesystem is blank: no settings to keep.")
        return None
    config, has_web = unpack_config(old_bin, work, fs_size)
    if config is None and has_web:
        say("The controller has a web UI but no saved settings: nothing to keep.")
        return None
    try:
        json.loads(config or b"")
    except ValueError:
        raise FlashError("Could not read config.json from the controller. Nothing was "
                         "flashed. Use --reset-config to go ahead with default settings.")
    backup = work / time.strftime("config-%Y%m%d-%H%M%S.json")
    backup.write_bytes(config)
    say(f"Settings kept; backup: {backup}")
    return config


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hw", type=int, choices=(1, 2, 3), default=1, help="board revision (default 1)")
    ap.add_argument("--chip-rev", choices=tuple(CHIP_VARIANT),
                    help="chip revision, before v3.0 or not (default: ask the chip)")
    ap.add_argument("--port", help="serial port (default: find the USB adapter)")
    ap.add_argument("--baud", type=int,
                    help="first speed to try (default 921600, or 460800 for v3 chips); "
                         "retries go slower")
    ap.add_argument("--web", action="store_true", help="also flash the web UI from data/")
    ap.add_argument("--reset-config", action="store_true",
                    help="with --web: discard the saved settings")
    ap.add_argument("--skip-build", action="store_true",
                    help="flash the last build made by this script (repository only)")
    ap.add_argument("--dry-run", action="store_true",
                    help="do everything but read or write the controller's flash")
    args = ap.parse_args()
    if args.reset_config and not args.web:
        ap.error("--reset-config needs --web")

    fqbn_opts, flash_size, fs_offset, fs_size = LAYOUT[args.hw]
    if RELEASE:
        enter_venv()
        esptool = [sys.executable, "-m", "esptool"]
        boot_app = ROOT / "firmware" / "boot_app0.bin"
    else:
        esptool = [find_tool(f"tools/esptool_py/*/esptool{EXE}")]
        boot_app = find_tool(f"hardware/esp32/{CORE_VERSION}/tools/partitions/boot_app0.bin")

    port = args.port or find_port()
    if not WINDOWS and os.path.exists(port) and not os.access(port, os.R_OK | os.W_OK):
        raise FlashError(f"No permission to use {port}. Run this, then log out and back in:\n"
                         "  sudo usermod -aG dialout $USER")
    chip = args.chip_rev or detect_chip(esptool, port)
    if RELEASE:
        out, work = ROOT / "firmware" / f"HW{args.hw}-{chip}", ROOT / "work"
        work.mkdir(exist_ok=True)
    else:
        # gitignored; one folder per kind of board
        out = work = SKETCH / "build" / f"flash-HW{args.hw}-{chip}"

    if not RELEASE and not args.skip_build:
        say(f"Building for HW{args.hw}, chip {chip}...")
        run([find_arduino_cli(), "compile", "--fqbn",
             f"{FQBN},ChipVariant={CHIP_VARIANT[chip]}{fqbn_opts}", "--build-path", out,
             "--build-property", f"compiler.cpp.extra_flags=-DHW_VERSION={args.hw}",
             *cli_config(), SKETCH])

    images = [("0x2000", out / "SBPixel16.ino.bootloader.bin"),
              ("0x8000", out / "SBPixel16.ino.partitions.bin"),
              ("0xe000", boot_app),
              ("0x10000", out / "SBPixel16.ino.bin")]
    for _, f in images:
        if not f.exists():
            raise FlashError(f"Missing {f}. " + ("Unzip the whole release." if RELEASE
                                                 else "Run without --skip-build first."))

    serial = ["--chip", "esp32p4", "--port", port]
    baud = args.baud or (460800 if chip == "v3" else 921600)
    if chip == "v3" and not RELEASE:
        serial.append("--no-stub")   # the core's esptool 5.2.0 crashes v3.2 chips

    if args.web:
        # Settings live in the same partition as the web pages.
        fs_bin, config = work / "web.littlefs.bin", None
        if args.reset_config:
            say("The saved settings will be discarded.")
        elif args.dry_run:
            say("Dry run: the saved settings would be read from the controller and kept.")
        else:
            config = fetch_config(esptool, serial, baud, work, fs_offset, fs_size)
        make_web_image(config, work, fs_bin, fs_size)
        images.append((fs_offset, fs_bin))

    cmd = ["write-flash", "--flash-mode", "dio", "--flash-freq", "80m", "--flash-size", flash_size]
    for offset, f in images:
        cmd += [offset, f]

    if args.dry_run:
        say("Dry run, not flashing:\n" + " ".join(
            str(c) for c in [*esptool, *serial, "--baud", baud, *cmd]))
        return
    say(f"Flashing HW{args.hw} firmware on {port}...")
    try:
        run_esptool(esptool, serial, baud, cmd)
    except FlashError as e:
        raise FlashError(f"{e}\nIf it could not connect: close any serial monitor, or hold BOOT, "
                         "tap RESET and retry.\nIf it failed partway, try another USB cable or port.")
    say("Done. The controller is restarting.")


if __name__ == "__main__":
    try:
        main()
    except FlashError as e:
        sys.exit(f"Error: {e}")
    except KeyboardInterrupt:
        sys.exit("\nStopped.")
