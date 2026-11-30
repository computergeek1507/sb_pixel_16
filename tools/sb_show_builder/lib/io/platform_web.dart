import 'dart:js_interop';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:web/web.dart' as web;

const canWriteFolder = false;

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

Future<String?> pickFolder() async => null;

Future<List<String>> otherSequences(String root, String keep) async => [];

Future<void> writeCard(
  String root,
  Map<String, Uint8List> files, {
  List<String> delete = const [],
}) => throw UnsupportedError(
  'Writing a folder is not available in the browser; download the ZIP.',
);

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
