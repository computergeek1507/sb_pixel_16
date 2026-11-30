import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/setup_sheet.dart';
import '../core/show.dart';
import '../io/platform.dart' as io;

const _textType = XTypeGroup(label: 'Text', extensions: ['txt']);

/// Shows [cp]'s setup sheet as it would be written to the card, with Copy
/// and Save as.
Future<void> showSetupSheetDialog(
  BuildContext context, {
  required ControllerPlan cp,
  required String fileName,
  required String sequence,
}) {
  final text = buildSetupSheet(cp, sequence: sequence);
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Setup sheet: ${cp.controller.name}'),
      content: SizedBox(
        width: 760,
        height: 520,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).dividerColor),
            borderRadius: BorderRadius.circular(4),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                text,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontFamilyFallback: ['Consolas', 'Courier New', 'Courier'],
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Setup sheet copied.')),
              );
            }
          },
        ),
        TextButton.icon(
          icon: const Icon(Icons.save_alt, size: 18),
          label: const Text('Save as…'),
          onPressed: () =>
              io.saveBytes('$fileName.txt', utf8.encode(text), _textType),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
