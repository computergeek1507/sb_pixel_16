# Ethernet reference: Waveshare ESP32-P4-ETH (IP101GRI)

Notes for putting Ethernet on a carrier board with a bare ESP32-P4 module
(e.g. Waveshare ESP32-P4-Core or ESP32-P4-Module), which have no PHY. This
is the Ethernet section of the Waveshare ESP32-P4-ETH board the SB Pixel 16
plugs in today, read from Waveshare's schematic:

- Resources page: <https://docs.waveshare.com/ESP32-P4-ETH/Resources-And-Documents>
- Schematic: <https://files.waveshare.com/wiki/ESP32-P4-ETH/ESP32-P4-ETH-datasheet.pdf>

Copying it exactly keeps the GPIOs, PHY address and clock mode the firmware
already uses (`SBPixel16.h`: `ETH_PHY_IP101`, address 1, MDC 31, MDIO 52,
reset 51, `EMAC_CLK_EXT_IN` on GPIO50), so **no firmware change** is needed.
The RMII data pins are the Arduino core's ESP32-P4 defaults (`ETH.h`).

## Clocking

The IP101 makes the 50 MHz RMII clock itself from a **25 MHz crystal**: its
clock output (pin 14, 50M_CLKO) is tied to its own clock input (pin 10,
50M_CLKI) and to **GPIO50**. There is no separate 50 MHz oscillator. The P4
takes the clock in, which is why the firmware uses `EMAC_CLK_EXT_IN`.

## IP101GRI (U10) pin by pin

| Pin | Name | Net |
|---|---|---|
| 1 | TXER/FXSD | TXER (strap) |
| 2 / 3 | X1 / X2 | 25M_XI / 25M_XO (crystal) |
| 4 | COL/RMII | COL (strap) |
| 5 | TXEN | **GPIO49** |
| 6 / 7 | TXD3 / TXD2 | not connected |
| 8 | TXD1 | **GPIO35** |
| 9 | TXD0 | **GPIO34** |
| 10 | 50M_CLKI/TXCLK | **GPIO50** |
| 11 | PHY_AD0/LED0 | PHY_AD0 (strap and LED) |
| 12 | PHY_AD3/LED3 | PHY_AD3 (strap and LED) |
| 13 | VDD | PHY_3V3, with C114 10 µF and C115 0.1 µF |
| 14 | 50M_CLKO/RXCLK | **GPIO50**, tied to pin 10 |
| 15 / 16 | RXD3 / RXD2 | not connected |
| 17 | RXD1 | **GPIO30** |
| 18 | RXD0 | **GPIO29** |
| 19 | FX_HEN/CRS_DV/RXDV | **GPIO28** |
| 20 | LEDMOD/CRS | CRS (strap) |
| 21 | INTR_32/RXER | RXER (strap) |
| 22 | MDC | **GPIO31** |
| 23 | MDIO | **GPIO52** |
| 24 | TEST_ON | PHY_TESTON |
| 25 | ISET | R64 **6.2 kΩ 1%** to GND |
| 26 / 27 | MDI_RN / MDI_RP | RD_N / RD_P |
| 28 | REGOUT | C73 0.1 µF and C75 10 µF to GND |
| 29 / 30 | MDI_TN / MDI_TP | TD_N / TD_P |
| 31 | AVDD33 | PHY_3V3, with C71 0.1 µF and C72 10 µF |
| 32 | RESET | **GPIO51** |
| 33 | EP (exposed pad) | GND |

- There are **no series resistors** on the RMII lines; they go straight to the P4.
- PHY_3V3 comes from ESP_3V3 through **R71 0 Ω** (a place for a ferrite bead).

## Strap resistors

All 5.1 kΩ unless noted. "NC" = footprint present, not fitted.

| Net | Pull-up to PHY_3V3 | Pull-down to GND | Result |
|---|---|---|---|
| COL | R49 5.1k | R54 NC | RMII mode |
| RXER | R50 5.1k | R55 NC | |
| CRS | R51 5.1k | R56 NC | |
| TXER | R52 NC | R57 5.1k | |
| PHY_AD0 | R65 5.1k | | address bit 0 = 1 |
| PHY_AD3 | | R63 5.1k | address bit 3 = 0, so **PHY address 1** |
| PHY_TESTON | R66 NC | | |
| GPIO51 (reset) | R67 10k NC | R70 10k NC | no pull either way |
| MDIO (GPIO52) | R59 **1.5 kΩ** | | |
| MDC (GPIO31) | R60 1.5k NC | | |

## 25 MHz crystal

- Y3: 25 MHz, 3.2 × 2.5 mm, 4-pad.
- C113 and C120: 20 pF from each side to GND.
- R72: 10 MΩ across the crystal, not fitted.

## RJ45 (J4) and protection

- **Jack:** a 14-pin magjack with built-in magnetics and two LEDs. The
  schematic doesn't give its part number; check your jack's datasheet before
  using these pin numbers.
  - TD_P / TD_N → jack pins 1 / 2; RD_P / RD_N → pins 3 / 6.
  - Both center taps (pins 4 and 7, net RJ45_CT) → **C1 22 nF** → GND.
  - Pins 5, 8, 10, 9 (nets RJ12, RJ36, RJ45, RJ78) go to header **H7** with
    VCC1_5V and GND: the PoE module connector. Optional.
- **LEDs:**
  - Green: PHY_AD3 → jack pin 11; pin 12 → **R6 1 kΩ** → GND.
  - Yellow: PHY_3V3 → pin 13; pin 14 → **R3 1 kΩ** → PHY_AD0.
  - Each LED's resistor also sets that address strap, which is why AD0 and
    AD3 are wired opposite ways.
- **ESD:** **RClamp0524PATCT** (D1) on TD_P, TD_N, RD_P, RD_N.

## Parts list to copy

- IP101GRI
- 25 MHz crystal (3225, 4-pad) + 2 × 20 pF
- 6.2 kΩ 1% (ISET)
- 6 × 5.1 kΩ straps (R49 COL, R50 RXER, R51 CRS, R65 AD0 up; R57 TXER, R63 AD3 down)
- 1.5 kΩ MDIO pull-up
- 2 × 1 kΩ LED resistors
- 3 × (0.1 µF + 10 µF) decoupling (VDD, AVDD33, REGOUT)
- 22 nF center-tap capacitor
- RClamp0524PATCT
- 0 Ω (or ferrite) from 3.3 V to PHY_3V3
- 14-pin magjack with LEDs, same pinout

## Layout notes

- **The 50 MHz clock net is the critical trace:** pin 14 → pin 10 → GPIO50.
  Keep it as short as possible, no vias if you can, away from the pixel
  outputs and their drivers.
- Put the IP101 close to the module and the magjack close to the IP101.
- Keep the RMII lines short (roughly under 50 mm) over solid ground.
- Route TD± and RD± as 100 Ω differential pairs, matched in length, with no
  other signals between them. Follow the jack datasheet for the ground
  clearance under its cable side.
- 0.1 µF caps right at each PHY power pin, plus the 10 µF bulk caps.
- Keep the 5 V / 12 V pixel power away from the Ethernet area.
- **GPIO35** is TXD1 and also the P4's BOOT pin. Waveshare leaves it with no
  strap; don't add one, and make sure nothing holds it low at reset.
- **GPIO51** (PHY reset) has no pull fitted on the Waveshare board; the
  firmware drives it.
