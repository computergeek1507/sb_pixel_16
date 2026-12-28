# HW3 outputs: 24 ports from 6 GPIOs

> Proof of concept. The signal is tested in simulation (`tests/shift595_test.cpp`)
> and the firmware compiles, but none of this has run on hardware yet.

Ports 1-16 are ordinary 5 V pixel outputs. Ports 17-24 are differential, four to
an RJ45, for receivers near the props.

The schematic is the KiCad 10 project `HW3/SB_Pixel_24.kicad_pro`; part numbers
here are the ones in it.

```
             ┌─ U6 74AHCT595 ── 33 Ω ── ports 1-8
NANO, 6 wires┼─ U4 74AHCT595 ── 33 Ω ── ports 9-16
             └─ U3 74AHCT595 ─┬─ U8 AM26C31 ── J23: ports 17-20
                              └─ U9 AM26C31 ── J24: ports 21-24
```

## From the module

The board takes a Waveshare **ESP32-P4-NANO**, on its two 2×13 headers P1 and P2.

| Signal | GPIO | NANO header | Goes to |
| --- | --- | --- | --- |
| DATA1 | 2 | P2-11 | U6 pin 14 (SER) |
| DATA2 | 3 | P2-9 | U4 pin 14 (SER) |
| DATA3 | 4 | P1-12 | U3 pin 14 (SER) |
| LATCH | 5 | P1-11 | pin 12 (RCLK) of U6, U4, U3 |
| CLK | 32 | P1-23 | pin 11 (SRCLK) of U6, U4, U3: 20 MHz |
| OE | 33 | P1-24 | pin 13 (OE) of U6, U4, U3, with 10 kΩ to **3.3 V** |

The rest of the board:

| Signal | GPIO | NANO header |
| --- | --- | --- |
| DMX | 47 | P2-15 |
| OLED and RTC SDA, SCL | 7, 8 | P1-3, P1-5 (2.2 kΩ pull-ups on the NANO) |
| VIN1, VIN2 | 20, 21 | P1-13, P1-15 |
| Trigger 1, 2 | 22, 23 | P1-16, P1-7 |
| Button 1, 2 | 26, 27 | P1-21, P1-22 |
| 5 V in | | P1-2, P1-4, P2-1 |
| 3.3 V out | | P1-1, P1-17, P2-5 |
| Ground | | P1-6, 9, 14, 20, 25; P2-3, 4, 7, 10, 18, 25, 26 |
| Spare | 46, 48 | P2-17, P2-16 |

Leave everything else on the headers open. GPIO6 and 54 go to the Wi-Fi chip, 45
switches the SD card, 0 and 1 have a crystal, 24 and 25 are USB, 36-38 are read at
boot. The pin numbers match Waveshare's pin definition picture.

### Mounting the NANO

Its header pins point up, on the same side as the Ethernet and USB-A jacks, so it
plugs into the carrier **face down**. USB-C, the SD slot and the buttons stay
reachable. From Waveshare's drawing of 2026-03-31, seen from above the carrier with
USB-C at the top:

- P1 (the speaker side) is on the right, P2 (the microphone side) on the left. Pin 1 of both is at the USB-C end.
- P2 pin 1 is 44.50 mm left of P1 pin 1, on the same line.
- The four holes are 2.7 mm, 45.1 × 45.1 mm apart.
- The Ethernet jack is 13.6 mm high and the USB-A jack 14.4 mm. Ordinary 8.5 mm
  sockets leave about 11 mm, so the carrier needs a cutout under both: 25.2 mm wide,
  from 4.2 mm past the middle of the NANO to the board edge. The USB-A jack then
  sticks out about 2 mm below a 1.6 mm board, so use longer standoffs.

The NANO is one part in the schematic, U1, with pins named by header (`P1_1` is pin 1
of P1). Its footprint, `ESP32-P4-NANO_OnTop_UpsideDown`, has both sockets, the holes,
the outline, the cutout on Dwgs.User (copy it to Edge.Cuts) and a no-copper area under
the Wi-Fi antenna. Put it at the carrier's edge with the jacks outward. Print it 1:1
and lay the NANO on it before ordering.

`HW3/libraries/ESP32-P4-NANO` also has `ESP32-P4-NANO_UnderPCB`, for a NANO hanging
under the carrier with the sockets on the bottom. It's the mirror image: this
schematic works with either, a finished board doesn't.

The 3D model in that library is Waveshare's own STEP file.

Parts carry their LCSC number for JLCPCB assembly. The two NANO sockets are LCSC
C64320, soldered by hand. Fit either U7 or U2: both feed the 5 V rail.

Put 33 Ω in series with each, at the NANO. CLK gets one resistor and one trace per
chip, split before the resistors. Keep CLK and LATCH short, over a ground plane,
and away from the pixel power.

## Shift registers (U6, U4, U3)

74**AHCT**595 powered from 5 V: it reads the P4's 3.3 V signals and puts out 5 V,
so the 74HCT541 buffers are gone. A 74HC595 is not a replacement.

- Pin 16 to 5 V, pin 8 to ground, 0.1 µF at each chip
- Pin 10 (SRCLR) to 5 V, pin 9 (QH') open

| Output | QA | QB | QC | QD | QE | QF | QG | QH |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Pin | 15 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| U6 port | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
| U4 port | 9 | 10 | 11 | 12 | 13 | 14 | 15 | 16 |
| U3 port | 17 | 18 | 19 | 20 | 21 | 22 | 23 | 24 |

Give every output 10 kΩ to ground. The chips hold random data at power up, so
OE keeps them off until the firmware has cleared them, and the resistors keep
the lines low meanwhile.

## Differential ports (U8, U9)

AM26C31 quad RS-422 line driver, powered from 5 V, 0.1 µF at each. Pin 4 (G) to
5 V and pin 12 (G̅) to ground: always on, so the pairs have a defined low while
the shift registers are off.

| Port | U3 output | Driver input | + output | − output | RJ45 + | RJ45 − |
| --- | --- | --- | --- | --- | --- | --- |
| 17 | QA | U8 pin 1 | 2 | 3 | J23 pin 1 | J23 pin 2 |
| 18 | QB | U8 pin 7 | 6 | 5 | J23 pin 3 | J23 pin 6 |
| 19 | QC | U8 pin 9 | 10 | 11 | J23 pin 5 | J23 pin 4 |
| 20 | QD | U8 pin 15 | 14 | 13 | J23 pin 7 | J23 pin 8 |
| 21 | QE | U9 pin 1 | 2 | 3 | J24 pin 1 | J24 pin 2 |
| 22 | QF | U9 pin 7 | 6 | 5 | J24 pin 3 | J24 pin 6 |
| 23 | QG | U9 pin 9 | 10 | 11 | J24 pin 5 | J24 pin 4 |
| 24 | QH | U9 pin 15 | 14 | 13 | J24 pin 7 | J24 pin 8 |

The jack is wired as on Falcon and Kulp controllers. Notes:

- Standard receivers, or smart ones set to standard mode (dial at 0). Chaining
  smart receivers needs a protocol this firmware does not have.
- Check chip pin numbers against the data sheet of the part you buy.
- **These are not network jacks.** Label them, and use unshielded black ones so
  nobody plugs in a switch. ESD protection on all 8 lines is a good idea.

## Wi-Fi

The NANO's ESP32-C6 needs nothing on the carrier board except that GPIO 6 and
14-19 and 54 stay unused, and space without copper around its antenna. The
settings are described in the README.

## Trying it without a new board

Both the NANO and the ESP32-P4-ETH of the 16-port boards have these six pins, so
either runs this firmware. Wire one 74AHCT595 on a breadboard, with wires under
10 cm and a ground wire along CLK. One chip on DATA1 is enough: the test page
lights ports 1-8.

Use the bare module, out of its 16-port board: there, some of these pins also
drive the board's outputs. Take 5 V for the chip from a 5 V supply.

## Limits

| Longest port, including null pixels and grouping | DMA buffer | Pieces |
| --- | --- | --- |
| up to 224 pixels | 65 KB | 1 |
| 340 | 99 KB | 2 |
| 800 | 231 KB | 4 |

PARLIO sends at most 64 KB at a time with the Arduino core 3.3.13, on both chip
versions. Longer frames go out in pieces, cut where all outputs are low. The pause
between two pieces should be a few microseconds. Some pixels take a long enough
low for the end of the frame, so look for flicker beyond pixel 226, and
measure the pause with a scope there.
