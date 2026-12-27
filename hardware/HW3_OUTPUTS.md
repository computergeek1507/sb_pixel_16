# HW3 outputs: 24 ports from 5 GPIOs

> Proof of concept. The signal is tested in simulation (`tests/shift595_test.cpp`)
> and the firmware compiles, but none of this has run on hardware yet.

Ports 1-16 are ordinary 5 V pixel outputs. Ports 17-24 are differential, four to
an RJ45, for receivers near the props.

```
             ┌─ U1 74AHCT595 ── 33 Ω ── ports 1-8
P4 ─ 5 wires ┼─ U2 74AHCT595 ── 33 Ω ── ports 9-16
             └─ U3 74AHCT595 ─┬─ U4 AM26C31 ── RJ45 A: ports 17-20
                              └─ U5 AM26C31 ── RJ45 B: ports 21-24
```

## From the P4

| Signal | GPIO | Goes to |
| --- | --- | --- |
| DATA1 | 19 | U1 pin 14 (SER) |
| DATA2 | 18 | U2 pin 14 (SER) |
| DATA3 | 17 | U3 pin 14 (SER) |
| LATCH | 16 | pin 12 (RCLK) of U1, U2, U3 |
| CLK | 15 | pin 11 (SRCLK) of U1, U2, U3: 20 MHz |
| OE | 14 | pin 13 (OE) of U1, U2, U3, with 10 kΩ to **3.3 V** |

Put 33 Ω in series with each at the P4. Keep CLK and LATCH short, over a ground
plane, and away from the pixel power.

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

An HW1 or HW2 board with this firmware puts the five signals and OE, at 5 V, on
the data terminals of ports 1-6 (DATA1, DATA2, DATA3, LATCH, CLK, OE). Wire
those and ground to a 74AHCT595 on a breadboard, with wires as short as
possible.

**Take 5 V for the chip from a 5 V supply. The + terminals of the ports carry the
pixel voltage, which may be 12 V. Connect no pixels to ports 1-6.**

One chip on DATA1 is enough to start: the test page lights ports 1-8.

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
