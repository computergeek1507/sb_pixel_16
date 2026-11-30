import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:web/web.dart' as web;

import 'card_folder.dart';

export 'card_folder.dart';

/// Chrome and Edge can write into a folder the user picks; other browsers
/// download a ZIP instead.
bool get canWriteFolder => (web.window as JSObject).has('showDirectoryPicker');

Future<String?> saveBytes(
  String suggestedName,
  Uint8List bytes,
  XTypeGroup type,
) async {
  final blob = web.Blob(
    [bytes.toJS].toJS,
    web.BlobPropertyBag(type: 'application/octet-stream'),
  );
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = suggestedName;
  web.document.body!.append(a);
  a.click();
  a.remove();
  web.URL.revokeObjectURL(url);
  return suggestedName;
}

/// Opens a folder for writing with the File System Access API. Returns null
/// if the user cancels or the browser refuses.
Future<CardFolder?> pickCardFolder() async {
  if (!canWriteFolder) return null;
  final opts = JSObject()
    ..['mode'] = 'readwrite'.toJS
    ..['id'] = 'sbcard'.toJS;
  try {
    final h = await (web.window as JSObject)
        .callMethod<JSPromise<web.FileSystemDirectoryHandle>>(
          'showDirectoryPicker'.toJS,
          opts,
        )
        .toDart;
    return _WebCard(h);
  } catch (_) {
    return null;
  }
}

class _WebCard implements CardFolder {
  _WebCard(this.root);
  final web.FileSystemDirectoryHandle root;

  @override
  String get label => root.name;

  Future<web.FileSystemDirectoryHandle?> _dir(
    web.FileSystemDirectoryHandle parent,
    String name, {
    bool create = false,
  }) async {
    try {
      return await parent
          .getDirectoryHandle(
            name,
            web.FileSystemGetDirectoryOptions(create: create),
          )
          .toDart;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<String>> otherSequences(String keep) async {
    final seq = await _dir(root, 'sequences');
    if (seq == null) return [];
    final names = <String>[];
    final it = (seq as JSObject).callMethod<JSObject>('values'.toJS);
    while (true) {
      final r = await it.callMethod<JSPromise<JSObject>>('next'.toJS).toDart;
      if ((r['done'] as JSBoolean).toDart) break;
      final e = r['value'] as web.FileSystemHandle;
      final n = e.name;
      if (e.kind == 'file' &&
          n.toLowerCase().endsWith('.fseq') &&
          n.toLowerCase() != keep.toLowerCase()) {
        names.add(n);
      }
    }
    return names;
  }

  @override
  Future<void> write(
    Map<String, Uint8List> files, {
    List<String> delete = const [],
  }) async {
    if (delete.isNotEmpty) {
      final seq = await _dir(root, 'sequences');
      for (final name in delete) {
        try {
          await seq?.removeEntry(name).toDart;
        } catch (_) {
          // already gone
        }
      }
    }
    for (final MapEntry(:key, :value) in files.entries) {
      final parts = key.split('/');
      var dir = root;
      for (final p in parts.take(parts.length - 1)) {
        dir = (await _dir(dir, p, create: true))!;
      }
      final fh = await dir
          .getFileHandle(parts.last, web.FileSystemGetFileOptions(create: true))
          .toDart;
      // The browser writes to a swap file and only replaces the target on close().
      final w = await fh.createWritable().toDart;
      try {
        await w.write(value.toJS).toDart;
        await w.close().toDart;
      } catch (_) {
        try {
          await w.abort().toDart;
        } catch (_) {}
        rethrow;
      }
    }
  }
}

Future<String?> storeGet(String key) async =>
    web.window.localStorage.getItem('sbshow.$key');

Future<void> storeSet(String key, String value) async {
  try {
    web.window.localStorage.setItem('sbshow.$key', value);
  } catch (_) {
    // Quota exceeded (large vendor catalogs): skip caching.
  }
}

const canDecodeVideo = false;

Future<Uint8List> videoToPngStream(
  String path, {
  required double seconds,
  required int fps,
  required int maxDim,
}) => throw UnsupportedError(
  'Video is only available in the desktop app (it uses ffmpeg). Images and GIFs work here.',
);
