/// Controllers the show can drive, with their port and pixel limits.
///
/// Limits come from xLights' controller definitions
/// (resources/controllers/*.xcontroller): local pixel ports only, no smart
/// receivers, and MaxPixelPortChannels / 3 pixels per port.
library;

/// How the app can configure a controller over the network.
enum AutoConfig {
  /// SB Pixel 16: POST /api/config (+ /api/files for the card).
  sbPixel16,

  /// Falcon V4/V5: PUT /api with {T,M,B,E,I,P} commands (xLights Falcon.cpp).
  falconV4,

  /// Genius: GET + PUT /api/config (xLights Experience.cpp).
  genius,

  /// No upload: use the setup sheet.
  none,
}

/// How the SB Player sends pixel data to a controller.
enum InputProtocol { e131, ddp }

class ControllerModel {
  const ControllerModel(
    this.id,
    this.brand,
    this.name,
    this.ports,
    this.maxPixels,
    this.autoConfig, {
    this.falconBoardMode,
    this.custom = false,
  });

  final String id;
  final String brand;
  final String name;
  final int ports;
  final int maxPixels;
  final AutoConfig autoConfig;

  /// Falcon V4 board configuration (BM "B"): 0 = 16 ports, 2 = 16+16,
  /// 6 = 16+16+16 (V4_BOARDCONFIG_* in xLights Falcon.cpp).
  final int? falconBoardMode;

  /// Port count and pixel limit are set by the user.
  final bool custom;

  String get label => brand == name ? name : '$brand $name';
}

const sbPixel16Id = 'sb_pixel_16';
const genericControllerId = 'generic';

const controllerModels = [
  ControllerModel(sbPixel16Id, 'SB', 'Pixel 16', 16, 340, AutoConfig.sbPixel16),
  // Falcon V4/V5: 1024 px/port (3072 ch) up to 32 ports, 704 px (2112 ch) at 48.
  ControllerModel(
    'falcon_f16v4',
    'Falcon',
    'F16V4',
    16,
    1024,
    AutoConfig.falconV4,
    falconBoardMode: 0,
  ),
  ControllerModel(
    'falcon_f16v4_x',
    'Falcon',
    'F16V4 + expansion (32 ports)',
    32,
    1024,
    AutoConfig.falconV4,
    falconBoardMode: 2,
  ),
  ControllerModel(
    'falcon_f48v4',
    'Falcon',
    'F48V4',
    48,
    704,
    AutoConfig.falconV4,
    falconBoardMode: 6,
  ),
  ControllerModel(
    'falcon_f16v5',
    'Falcon',
    'F16V5',
    16,
    1024,
    AutoConfig.falconV4,
    falconBoardMode: 0,
  ),
  ControllerModel(
    'falcon_f16v5_x',
    'Falcon',
    'F16V5 + expansion (32 ports)',
    32,
    1024,
    AutoConfig.falconV4,
    falconBoardMode: 2,
  ),
  ControllerModel(
    'falcon_f48v5',
    'Falcon',
    'F48V5',
    48,
    704,
    AutoConfig.falconV4,
    falconBoardMode: 6,
  ),
  // Falcon V3: 680 px/port (2040 ch); configured through its web pages.
  ControllerModel('falcon_f16v3', 'Falcon', 'F16V3', 16, 680, AutoConfig.none),
  ControllerModel(
    'falcon_f16v3_x',
    'Falcon',
    'F16V3 + expansion (32 ports)',
    32,
    680,
    AutoConfig.none,
  ),
  ControllerModel('falcon_f48', 'Falcon', 'F48 (V3)', 48, 680, AutoConfig.none),
  // Genius: 2000 px/port (6000 ch); local outputs only.
  ControllerModel('genius_p8', 'Genius', 'Pixel 8', 8, 2000, AutoConfig.genius),
  ControllerModel(
    'genius_p16',
    'Genius',
    'Pixel 16',
    16,
    2000,
    AutoConfig.genius,
  ),
  ControllerModel(
    'genius_pro16',
    'Genius',
    'Pro 16 Port',
    16,
    2000,
    AutoConfig.genius,
  ),
  ControllerModel(
    'genius_pro32',
    'Genius',
    'Pro 32 Port',
    32,
    2000,
    AutoConfig.genius,
  ),
  // HinksPix: setup sheet only for now.
  ControllerModel(
    'hinks_pix16',
    'HinksPix',
    'EasyLights Pix16',
    16,
    680,
    AutoConfig.none,
  ),
  ControllerModel(
    'hinks_pro',
    'HinksPix',
    'PRO V1/V2',
    48,
    680,
    AutoConfig.none,
  ),
  ControllerModel(
    'hinks_pro3',
    'HinksPix',
    'PRO V3',
    80,
    1024,
    AutoConfig.none,
  ),
  ControllerModel(
    genericControllerId,
    'Other',
    'Other E1.31 / DDP controller',
    16,
    680,
    AutoConfig.none,
    custom: true,
  ),
];

/// Most ports and pixels per port a custom controller may have.
const maxCustomPorts = 128;
const maxCustomPixels = 4096;

ControllerModel controllerModelById(String id) => controllerModels.firstWhere(
  (m) => m.id == id,
  orElse: () => controllerModels.first,
);
