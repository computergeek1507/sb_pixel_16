# HW3 outputs: 24 ports from 6 GPIOs

> Proof of concept. The signal is tested in simulation (`tests/shift595_test.cpp`)
> and the firmware compiles, but none of this has run on hardware yet.

Ports 1-16 are ordinary 5 V pixel outputs. Ports 17-24 are differential, four to
an RJ45, for receivers near the props.

```
             ┌─ U1 74AHCT595 ── 33 Ω ── ports 1-8
NANO, 6 wires┼─ U2 74AHCT595 ── 33 Ω ── ports 9-16
             └─ U3 74AHCT595 ─┬─ U4 AM26C31 ── RJ45 A: ports 17-20
                              └─ U5 AM26C31 ── RJ45 B: ports 21-24
```

## From the module

The board takes a Waveshare **ESP32-P4-NANO**, on its two 2×13 headers P1 and P2.

| Signal | GPIO | NANO header | Goes to |
| --- | --- | --- | --- |
| DATA1 | 2 | P2-11 | U1 pin 14 (SER) |
| DATA2 | 3 | P2-9 | U2 pin 14 (SER) |
| DATA3 | 4 | P1-12 | U3 pin 14 (SER) |
| LATCH | 5 | P1-11 | pin 12 (RCLK) of U1, U2, U3 |
| CLK | 32 | P1-23 | pin 11 (SRCLK) of U1, U2, U3: 20 MHz |
| OE | 33 | P1-24 | pin 13 (OE) of U1, U2, U3, with 10 kΩ to **3.3 V** |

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
boot. The header positions come from a pin table on espboards.dev: check them
against the module before ordering boards.

Put 33 Ω in series with each, at the NANO. CLK gets one resistor and one trace per
chip, split before the resistors. Keep CLK and LATCH short, over a ground plane,
and away from the pixel power.

## Shift registers (U1, U2, U3)

74**AHCT**595 powered from 5 V: it reads the P4's 3.3 V signals and puts out 5 V,
so the 74HCT541 buffers are gone. A 74HC595 is not a replacement.

- Pin 16 to 5 V, pin 8 to ground, 0.1 µF at each chip
- Pin 10 (SRCLR) to 5 V, pin 9 (QH') open

| Output | QA | QB | QC | QD | QE | QF | QG | QH |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Pin | 15 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| U1 port | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
| U2 port | 9 | 10 | 11 | 12 | 13 | 14 | 15 | 16 |
| U3 port | 17 | 18 | 19 | 20 | 21 | 22 | 23 | 24 |

Give every output 10 kΩ to ground. The chips hold random data at power up, so
OE keeps them off until the firmware has cleared them, and the resistors keep
the lines low meanwhile.

## Differential ports (U4, U5)

AM26C31 quad RS-422 line driver, powered from 5 V, 0.1 µF at each. Pin 4 (G) to
5 V and pin 12 (G̅) to ground: always on, so the pairs have a defined low while
the shift registers are off.

| Port | U3 output | Driver input | + output | − output | RJ45 + | RJ45 − |
| --- | --- | --- | --- | --- | --- | --- |
| 17 | QA | U4 pin 1 | 2 | 3 | A pin 1 | A pin 2 |
| 18 | QB | U4 pin 7 | 6 | 5 | A pin 3 | A pin 6 |
| 19 | QC | U4 pin 9 | 10 | 11 | A pin 5 | A pin 4 |
| 20 | QD | U4 pin 15 | 14 | 13 | A pin 7 | A pin 8 |
| 21 | QE | U5 pin 1 | 2 | 3 | B pin 1 | B pin 2 |
| 22 | QF | U5 pin 7 | 6 | 5 | B pin 3 | B pin 6 |
| 23 | QG | U5 pin 9 | 10 | 11 | B pin 5 | B pin 4 |
| 24 | QH | U5 pin 15 | 14 | 13 | B pin 7 | B pin 8 |

The jack is wired as on Falcon and Kulp controllers. Notes:

- Standard receivers, or smart ones set to standard mode (dial at 0). Chaining
  smart receivers needs a protocol this firmware does not have.
- Check chip pin numbers against the data sheet of the part you buy.
- **These are not network jacks.** Label them, and use unshielded black ones so
  nobody plugs in a switch. ESD protection on all 8 lines is a good idea.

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
