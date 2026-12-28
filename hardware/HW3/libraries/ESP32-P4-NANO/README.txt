Waveshare ESP32-P4-NANO, KiCad library (KiCad 7 and newer)

Two footprints for the same symbol:

  ESP32-P4-NANO_OnTop_UpsideDown   NANO above your board, upside down.
                                   Solder the two sockets on the TOP side.
  ESP32-P4-NANO_UnderPCB           NANO below your board, face up, pins going up.
                                   Solder the two sockets on the BOTTOM side.

They are mirror images, so they can't be swapped after the board is made. Place either
one on the front (F.Cu) and don't flip it. The sockets are 2x13, 2.54 mm, 8.5 mm high.

Install
1. Copy the ESP32-P4-NANO folder into your project's "libraries" folder.
2. Preferences > Manage Symbol Libraries > Project: add
   ${KIPRJMOD}/libraries/ESP32-P4-NANO/ESP32-P4-NANO.kicad_sym
3. Preferences > Manage Footprint Libraries > Project: add
   ${KIPRJMOD}/libraries/ESP32-P4-NANO/ESP32-P4-NANO.pretty
Name both ESP32-P4-NANO. In another folder, correct the 3D model's path in the footprint.

Use
- Pins are named header_pin: P1_1 is pin 1 of P1, the header on the speaker side.
- Put the footprint at your board's edge, jacks outward. Copy the cutout from
  Dwgs.User to Edge.Cuts and join it to the board outline.
- The USB-A jack sticks out about 2 mm through a 1.6 mm board: below it when the NANO
  is on top, above it when the NANO is underneath.
- The area under the Wi-Fi antenna is a no-copper zone.
- Print the footprint 1:1 and lay the module on it before ordering boards.

Used on the module itself: GPIO6 and 54 (Wi-Fi chip), 45 (SD power), 0 and 1 (crystal),
24 and 25 (USB), 36-38 (boot, USB serial). GPIO7 and 8 have 2.2k pull-ups.

Dimensions, pinout and 3D model are Waveshare's (files dated 2026-03-31).
