import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import 'card_folder.dart';

export 'card_folder.dart';

/// True when the app can write straight into a folder (an SD card).
bool get canWriteFolder => true;

/// Asks for a save location and writes [bytes] there. Returns the path, or
/// null if the user cancelled.
Future<String?> saveBytes(
  String suggestedName,
  Uint8List bytes,
  XTypeGroup type,
) async {
  final loc = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: [type],
  );
  if (loc == null) return null;
  var path = loc.path;
  final ext = type.extensions?.firstOrNull;
  if (ext != null && !path.toLowerCase().endsWith('.$ext')) path = '$path.$ext';
  await File(path).writeAsBytes(bytes, flush: true);
  return path;
}

Future<CardFolder?> pickCardFolder() async {
  final path = await getDirectoryPath(confirmButtonText: 'Use this SD card');
  return path == null ? null : _IoCard(path);
}

class _IoCard implements CardFolder {
  _IoCard(this.label);
  @override
  final String label;
  String get _sep => Platform.pathSeparator;

  @override
  Future<List<String>> otherSequences(String keep) async {
    final dir = Directory('$label${_sep}sequences');
    if (!await dir.exists()) return [];
    return [
      await for (final e in dir.list())
        if (e is File &&
            e.path.toLowerCase().endsWith('.fseq') &&
            e.uri.pathSegments.last.toLowerCase() != keep.toLowerCase())
          e.uri.pathSegments.last,
    ];
  }

  @override
  Future<void> write(
    Map<String, Uint8List> files, {
    List<String> delete = const [],
  }) async {
    for (final name in delete) {
      final f = File('$label${_sep}sequences$_sep$name');
      if (await f.exists()) await f.delete();
    }
    for (final MapEntry(:key, :value) in files.entries) {
      final f = File('$label$_sep${key.replaceAll('/', _sep)}');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(value, flush: true);
    }
  }
}

// ── small key/value store (autosave, vendor catalog cache) ──────────────────

Directory _storeDir() {
  final env = Platform.environment;
  final String base;
  if (Platform.isWindows) {
    base = env['APPDATA'] ?? env['USERPROFILE'] ?? '.';
  } else if (Platform.isMacOS) {
    base = '${env['HOME']}/Library/Application Support';
  } else {
    base = env['XDG_DATA_HOME'] ?? '${env['HOME']}/.local/share';
  }
  return Directory('$base${Platform.pathSeparator}sb_show_builder');
}

String _keyFile(String key) {
  var h = 0xcbf29ce484222325; // FNV-1a 64
  for (final c in key.codeUnits) {
    h = (h ^ c) * 0x100000001b3;
  }
  final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final head = safe.length > 40 ? safe.substring(0, 40) : safe;
  String hex32(int v) => (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  return '${_storeDir().path}${Platform.pathSeparator}${head}_${hex32(h >> 32)}${hex32(h)}.txt';
}

Future<String?> storeGet(String key) async {
  final f = File(_keyFile(key));
  try {
    return await f.exists() ? await f.readAsString() : null;
  } on FileSystemException {
    return null;
  }
}

Future<void> storeSet(String key, String value) async {
  try {
    await _storeDir().create(recursive: true);
    await File(_keyFile(key)).writeAsString(value, flush: true);
  } on FileSystemException {
    // A cache/autosave that can't be written is not worth interrupting the user.
  }
}

// ── video via ffmpeg ─────────────────────────────────────────────────────────

const canDecodeVideo = true;

/// Runs ffmpeg to turn the first [seconds] of a video into small PNG frames at
/// [fps], concatenated (split them with splitPngStream). Throws a
/// readable message if ffmpeg isn't installed or can't read the file.
Future<Uint8List> videoToPngStream(
  String path, {
  required double seconds,
  required int fps,
  required int maxDim,
}) async {
  final Process proc;
  try {
    proc = await Process.start('ffmpeg', [
      '-hide_banner', '-loglevel', 'error', //
      '-i', path,
      '-t', seconds.toStringAsFixed(2),
      '-vf',
      'fps=$fps,scale=w=$maxDim:h=$maxDim:force_original_aspect_ratio=decrease',
      '-f', 'image2pipe', '-vcodec', 'png', '-',
    ]);
  } on ProcessException {
    throw Exception(
      'Video needs ffmpeg. Install it (for example "winget install ffmpeg") so that '
      '"ffmpeg" runs from a command prompt, then restart this app. '
      'Images and GIFs work without it.',
    );
  }
  final out = BytesBuilder(copy: false);
  final err = StringBuffer();
  await Future.wait([
    proc.stdout.forEach(out.add),
    proc.stderr.transform(const SystemEncoding().decoder).forEach(err.write),
  ]);
  final code = await proc.exitCode;
  if (code != 0 && out.isEmpty) {
    throw Exception('ffmpeg could not read the video:\n$err');
  }
  return out.takeBytes();
}
