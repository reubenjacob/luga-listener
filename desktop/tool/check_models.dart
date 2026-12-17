import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:luga_listener/engine.dart';
import 'package:luga_listener/src/rust/frb_generated.dart';

// Only the generated sessions inside this temporary library can reach Trash.
Future<void> main(List<String> args) async {
  if (args.length != 2 && !(args.length == 3 && args.last == '--trash')) {
    throw ArgumentError('Expected library and .models folder');
  }
  await RustLib.init(externalLibrary: ExternalLibrary.open(args.first));
  final temp = await Directory.systemTemp.createTemp('parakeet-model-check-');
  try {
    final engine = Engine(temp.path);
    await engine.discover(null, Directory(args[1]).absolute.path);
    if (engine.models.length != Engine.integrated.length) {
      throw StateError('Expected all seven local models');
    }
    stdout.writeln(engine.models.map(Engine.modelName).join(' · '));
    final input = '${args[1]}/${Engine.multilingual}/test_wavs/en.wav';
    for (final path in [
      ...engine.models,
      engine.models.singleWhere((p) => p.endsWith(Engine.whisper)),
      engine.models.first,
    ]) {
      await engine.prepare(path);
      final updates = await engine.transcribe(path, '', input).toList();
      final entry = (await engine.search('country')).single;
      if (!entry.hasAudio ||
          !updates.single.text.toLowerCase().startsWith('ask not') ||
          !(await engine.waveform(entry.path)).any((p) => p > 0)) {
        throw StateError('Recognition or waveform failed');
      }
      stdout.writeln(
        '${Engine.modelName(path)} ${updates.single.inference} s · ${updates.single.text}',
      );
      engine.language = 'en';
      if (args.contains('--trash')) {
        await engine.deleteRecording(entry.path, true);
        if ((await engine.search('country')).single.hasAudio ||
            !await File(
              '${File(entry.path).parent.path}/subtitles.srt',
            ).exists()) {
          throw StateError('Audio-only deletion failed');
        }
        await engine.deleteRecording(entry.path, false);
        if ((await engine.search('')).isNotEmpty) {
          throw StateError('Session removal failed');
        }
      } else {
        await File(entry.path).parent.delete(recursive: true);
      }
    }
    final omnis = engine.models.where(
      (p) => p.endsWith(Engine.omnilingual) || p.endsWith(Engine.omniLarge),
    );
    final samples = Directory('${args[1]}/feasibility');
    for (final omni in omnis) {
      if (!await samples.exists()) break;
      stdout.writeln(Engine.modelName(omni));
      await engine.prepare(omni);
      for (final lang in {
        'ml': RegExp(r'[ഀ-ൿ]'),
        'hi': RegExp(r'[ऀ-ॿ]'),
        'ta': RegExp(r'[஀-௿]'),
      }.entries) {
        final file = File('${samples.path}/${lang.key}0.wav');
        if (!await file.exists()) continue;
        final updates = await engine.transcribe(omni, '', file.path).toList();
        final text = updates
            .map((e) => e.text)
            .where((s) => s.isNotEmpty)
            .join(' ');
        final record = (await engine.search(
          '',
        )).firstWhere((e) => e.title == '${lang.key}0');
        final words = record.cues.expand((c) => c.words).toList();
        final srt = await File(
          '${File(record.path).parent.path}/subtitles.srt',
        ).readAsString();
        if (!lang.value.hasMatch(text) ||
            words.length < 2 ||
            words.any(
              (w) =>
                  w.start < 0 ||
                  w.start >= w.end ||
                  w.end > updates.last.seconds,
            ) ||
            record.cues.map((c) => c.text).join(' ') != text ||
            !srt.contains(words.first.text) ||
            (await engine.search(words.first.text)).isEmpty) {
          throw StateError('Invalid transcript or timings for ${lang.key}');
        }
        stdout.writeln(
          '${lang.key} · ${words.length} timed words · ${record.cues.length} subtitles',
        );
      }
    }
  } finally {
    RustLib.dispose();
    await temp.delete(recursive: true);
  }
}
