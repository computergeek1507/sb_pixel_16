#!/usr/bin/env python3
"""Build the SBPixel16 firmware and flash it to the controller over USB serial.

Works on Windows and Linux; needs only Python 3.8+, arduino-cli (bundled with
the Arduino IDE on Windows) and the esp32 board package.

Builds for the chip revision it finds: ESP32-P4 v3.x and earlier chips need
different firmware, and the wrong one never gets past the bootloader.

Writes the bootloader, partition table, OTA selector and app. The LittleFS
partition (web UI + saved settings) is left alone unless --web is given.
Resetting the OTA selector makes the controller boot the app just flashed,
even if it was last updated over the air.

  python flash.py               build and flash an HW1 board
  python flash.py --hw 2        revised board (ports 12-16 rerouted)
  python flash.py --web         also update the web UI, keeping saved settings
  python flash.py --skip-build --port COM6        (Linux: --port /dev/ttyACM0)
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

CORE_VERSION = "3.3.8"      # same as .github/workflows/build-firmware.yml
FQBN = "esp32:esp32:esp32p4:PSRAM=enabled"
# ESP32-P4 v3.x silicon can't run firmware built for earlier chips, or vice versa.
CHIP_VARIANT = {"pre3": "prev3", "v3": "postv3"}
FS_OFFSET = "0x290000"      # "spiffs" in the default 4MB partition table
FS_SIZE = "0x160000"
FS_ARGS = ["-b", "4096", "-p", "256", "-s", FS_SIZE]
USB_VIDS = {0x1A86, 0x10C4, 0x0403, 0x303A}  # CH34x, CP210x, FTDI, Espressif

WINDOWS = os.name == "nt"
EXE = ".exe" if WINDOWS else ""
HOME = Path.home()
SKETCH = Path(__file__).resolve().parent / "firmware" / "SBPixel16"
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
        raise FlashError(f"{Path(cmd[0]).name} failed (exit code {code}).")


def run_esptool(esptool, serial, baud, args):
    """Run esptool, retrying at lower speeds. Starting a read or write over is safe."""
    speeds = [baud] + [b for b in (460800, 230400, 115200) if b < baud]
    for i, speed in enumerate(speeds):
        try:
            return run([esptool, *serial, "--baud", speed, *args])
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


def find_port():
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
    if not ports:
        raise FlashError("No USB serial adapter found. Plug in the controller, or pass --port.")
    if len(ports) > 1:
        raise FlashError("Several USB serial adapters found; choose one with --port: "
                         + ", ".join(ports))
    return ports[0]


def detect_chip(esptool, port):
    say(f"Checking the chip on {port}...")
    res = subprocess.run([str(esptool), "--chip", "esp32p4", "--port", port, "--no-stub",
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


def fetch_config(esptool, serial, baud, mklfs, out, stage):
    """Copy the controller's saved settings into the new web UI image."""
    say("Reading the saved settings from the controller...")
    old_bin, old_dir = out / "old.littlefs.bin", out / "old"
    fresh_dir(old_dir)
    run_esptool(esptool, serial, baud, ["read-flash", FS_OFFSET, FS_SIZE, old_bin])

    # A never-used partition is all 0xFF, including the two superblocks.
    if not old_bin.read_bytes()[:8192].strip(b"\xff"):
        say("The filesystem is blank: no settings to keep.")
        return
    # mklittlefs needs forward slashes to create the folder, and exits 0 even
    # on a corrupt image, so check for the file itself.
    subprocess.run([str(c) for c in [mklfs, "-u", old_dir.as_posix(), *FS_ARGS, old_bin]],
                   stdout=subprocess.DEVNULL)
    config = old_dir / "config.json"
    if not config.exists() and (old_dir / "index.html").exists():
        say("The controller has a web UI but no saved settings: nothing to keep.")
        return
    try:
        json.loads(config.read_bytes())
    except (OSError, ValueError):
        raise FlashError("Could not read config.json from the controller. Nothing was "
                         "flashed. Use --reset-config to go ahead with default settings.")
    shutil.copy(config, stage)
    backup = out / time.strftime("config-%Y%m%d-%H%M%S.json")
    shutil.copy(config, backup)
    say(f"Settings kept; backup: {backup}")


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hw", type=int, choices=(1, 2), default=1, help="board revision (default 1)")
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
                    help="flash the last build made by this script")
    ap.add_argument("--dry-run", action="store_true",
                    help="build, then only show the flash command")
    args = ap.parse_args()
    if args.reset_config and not args.web:
        ap.error("--reset-config needs --web")

    esptool = find_tool(f"tools/esptool_py/*/esptool{EXE}")
    boot_app = find_tool(f"hardware/esp32/{CORE_VERSION}/tools/partitions/boot_app0.bin")

    port = args.port or find_port()
    if not WINDOWS and os.path.exists(port) and not os.access(port, os.R_OK | os.W_OK):
        raise FlashError(f"No permission to use {port}. Run this, then log out and back in:\n"
                         "  sudo usermod -aG dialout $USER")
    chip = args.chip_rev or detect_chip(esptool, port)
    # gitignored; one folder per kind of board
    out = SKETCH / "build" / f"flash-HW{args.hw}-{chip}"

    if not args.skip_build:
        say(f"Building for HW{args.hw}, chip {chip}...")
        run([find_arduino_cli(), "compile", "--fqbn",
             f"{FQBN},ChipVariant={CHIP_VARIANT[chip]}", "--build-path", out,
             "--build-property", f"compiler.cpp.extra_flags=-DHW_VERSION={args.hw}",
             *cli_config(), SKETCH])

    images = [("0x2000", out / "SBPixel16.ino.bootloader.bin"),
              ("0x8000", out / "SBPixel16.ino.partitions.bin"),
              ("0xe000", boot_app),
              ("0x10000", out / "SBPixel16.ino.bin")]
    for _, f in images:
        if not f.exists():
            raise FlashError(f"Missing {f}. Run without --skip-build first.")

    serial = ["--chip", "esp32p4", "--port", port]
    baud = args.baud or (460800 if chip == "v3" else 921600)
    if chip == "v3":
        serial.append("--no-stub")   # esptool 5.2.0's stub crashes on v3.2 chips

    if args.web:
        # Settings live in the same partition as the web pages.
        mklfs = find_tool(f"tools/mklittlefs/*/mklittlefs{EXE}")
        stage, fs_bin = out / "web", out / "web.littlefs.bin"
        fresh_dir(stage)
        shutil.copytree(SKETCH / "data", stage)
        if args.reset_config:
            say("The saved settings will be discarded.")
        elif args.dry_run:
            say("Dry run: the saved settings would be read from the controller and kept.")
        else:
            fetch_config(esptool, serial, baud, mklfs, out, stage)
        run([mklfs, "-c", stage, *FS_ARGS, fs_bin])
        images.append((FS_OFFSET, fs_bin))

    cmd = ["write-flash", "--flash-mode", "dio", "--flash-freq", "80m", "--flash-size", "4MB"]
    for offset, f in images:
        cmd += [offset, f]

    if args.dry_run:
        say("Dry run, not flashing:\n" + " ".join(
            str(c) for c in [esptool, *serial, "--baud", baud, *cmd]))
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
