import 'dart:typed_data';

/// An SD card (or any folder) the app can write the show into.
abstract class CardFolder {
  /// Shown to the user: a path on desktop, the folder name in the browser.
  String get label;

  /// .fseq files in /sequences other than [keep]; the controller plays these too.
  Future<List<String>> otherSequences(String keep);

  /// Writes card-relative [files] (paths use '/'), deleting the sequence
  /// files named in [delete] first.
  Future<void> write(
    Map<String, Uint8List> files, {
    List<String> delete = const [],
  });
}
