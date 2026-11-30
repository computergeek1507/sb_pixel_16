/// Platform file access: desktop writes the SD card folder directly, the web
/// build downloads files instead.
library;

export 'platform_web.dart' if (dart.library.io) 'platform_io.dart';
