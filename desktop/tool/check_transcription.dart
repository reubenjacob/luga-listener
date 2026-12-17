import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:luga_listener/src/rust/api.dart' as api;
import 'package:luga_listener/src/rust/frb_generated.dart';

/// Check the packaged native library with the v3 English sample.
Future<void> main(List<String> args) async {
  if (args.length != 3) {
    throw ArgumentError('Expected native library, model directory and en.wav');
  }
  await RustLib.init(externalLibrary: ExternalLibrary.open(args[0]));
  final root = await Directory.systemTemp.createTemp('studio-test-');
  try {
    final stream = api.transcribe(
      root: root.path,
      model: args[1],
      input: args[2],
      device: '',
    );
    final updates = await stream.timeout(const Duration(minutes: 1)).toList();
    for (final update in updates) {
      if (update.error.isNotEmpty) throw StateError(update.error);
    }
    final text = updates.map((e) => e.text).join(' ');
    final entry = (await api.search(root: root.path, query: 'country')).single;
    final cue = entry.cues.single;
    if (!text.toLowerCase().contains('ask not what your country') ||
        cue.text != text ||
        cue.start < 0 ||
        cue.end <= cue.start ||
        cue.end > updates.last.seconds ||
        !await File(entry.path).exists()) {
      throw StateError('Unexpected result for English sample: $text');
    }
    stdout.writeln('${cue.start}–${cue.end} s  $text');
  } finally {
    RustLib.dispose();
    await root.delete(recursive: true);
  }
}
