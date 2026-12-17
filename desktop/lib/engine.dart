import 'dart:convert';
import 'dart:io';
import 'editor.dart';
import 'src/rust/api.dart' as api;
export 'src/rust/api.dart' show Recording, Cue, TimedWord, Update, Usage;

enum LibrarySort {
  newest('Newest first'),
  oldest('Oldest first'),
  az('Title A–Z'),
  za('Title Z–A'),
  captions('Most captions');

  const LibrarySort(this.label);
  final String label;
  int compare(api.Recording a, api.Recording b) {
    int date() => (DateTime.tryParse(a.created)?.millisecondsSinceEpoch ?? 0)
        .compareTo(DateTime.tryParse(b.created)?.millisecondsSinceEpoch ?? 0);
    final value = switch (this) {
      newest => -date(),
      oldest => date(),
      az => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      za => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
      captions => b.cues.length.compareTo(a.cues.length),
    };
    return value != 0 ? value : a.path.compareTo(b.path);
  }
}

class Engine {
  LibrarySort order = LibrarySort.newest;
  Engine(this.root);
  final String root;
  String savedModel = '';
  bool analytics = false;
  final models = <String>{};
  static const multilingual = 'sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8';
  static const english =
      'sherpa-onnx-nemo-parakeet_tdt_transducer_110m-en-36000-int8';
  static const omnilingual =
      'sherpa-onnx-omnilingual-asr-1600-languages-300M-ctc-v2-int8-2026-02-05';
  static const omniLarge =
      'sherpa-onnx-omnilingual-asr-1600-languages-1B-ctc-v2-int8-2026-02-05';
  static const whisper = 'sherpa-onnx-whisper-small';
  static const whisperEnglish = 'sherpa-onnx-whisper-small.en';
  static const zipformer = 'sherpa-onnx-zipformer-small-en-2023-06-26';
  static const integrated = [
    multilingual,
    english,
    omnilingual,
    omniLarge,
    whisper,
    whisperEnglish,
    zipformer,
  ];
  static const languages = {
    'auto': 'Automatic',
    'en': 'English',
    'ml': 'Malayalam',
    'hi': 'Hindi',
    'ta': 'Tamil',
  };
  String language = 'auto';
  String? languageFor(String path) => path.endsWith(whisper) ? language : null;

  static Future<bool> installed(String path) async {
    Future<bool> present(String name) async {
      final info = await File('$path/$name').stat();
      return info.type == FileSystemEntityType.file && info.size > 0;
    }

    Future<bool> component(String name) async =>
        await present('$name.int8.onnx') || await present('$name.onnx');
    for (final prefix in ['small', 'small.en']) {
      if (await present('$prefix-tokens.txt')) {
        return await component('$prefix-encoder') &&
            await component('$prefix-decoder');
      }
    }
    if (!await present('tokens.txt')) return false;
    if (await component('model')) return true;
    if (await component('encoder-epoch-99-avg-1')) {
      return await component('decoder-epoch-99-avg-1') &&
          await component('joiner-epoch-99-avg-1');
    }
    return await component('encoder') &&
        await component('decoder') &&
        await component('joiner');
  }

  static String modelName(String path) {
    if (path.isEmpty) return 'Choose model';
    final name = Directory(
      path,
    ).uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return switch (name) {
      multilingual => 'Parakeet v3',
      english => 'Parakeet 110M',
      omnilingual => 'Omnilingual 300M',
      omniLarge => 'Omnilingual 1B',
      whisper => 'Whisper Small',
      whisperEnglish => 'Whisper Small.en',
      zipformer => 'Zipformer Small',
      _ => name ?? path,
    };
  }

  static String description(String path) {
    if (path.endsWith(omniLarge)) return 'Multilingual · Larger CTC v2';
    if (path.endsWith(omnilingual)) return 'Multilingual · CTC v2';
    if (path.endsWith(english)) return 'English · Small';
    if (path.endsWith(multilingual)) return 'Multilingual · 600M';
    if (path.endsWith(whisper)) return 'Multilingual · Experimental';
    if (path.endsWith(whisperEnglish)) return 'English · Phrase timing';
    if (path.endsWith(zipformer)) return 'English · Lightweight';
    return 'Local model';
  }

  String modelRoot = '';
  LocalEditor createEditor() => LocalEditor(
    modelRoot.isNotEmpty ? modelRoot : Directory(savedModel).parent.path,
  );
  Future<String> discover(String? override, String base) async {
    modelRoot = base;
    final preferred = override ?? savedModel;
    if (preferred.isNotEmpty) models.add(preferred);
    for (final folder in {
      if (base.isNotEmpty) base,
      if (preferred.isNotEmpty) Directory(preferred).parent.path,
    }) {
      for (final name in integrated) {
        final candidate = Directory(folder).uri.resolve('$name/').toFilePath();
        final path = candidate.substring(0, candidate.length - 1);
        models.add(path);
      }
    }
    for (final path in models.toList()) {
      if (!await installed(path)) models.remove(path);
    }
    return models.contains(preferred) ? preferred : models.firstOrNull ?? '';
  }

  Future<void> deleteRecording(String path, bool keepText) =>
      api.deleteRecording(root: root, path: path, keepText: keepText);
  Future<List<double>> waveform(String path) => api.waveform(path: path);

  File get settings => File('$root/.desktop.json');

  Future<void> loadSettings() async {
    try {
      final data = jsonDecode(await settings.readAsString());
      savedModel = data['model'] as String;
      if (languages.containsKey(data['language'])) {
        language = data['language'] as String;
      }
      analytics = data['analytics'] as bool;
      order =
          LibrarySort.values
              .where((v) => v.name == data['order'])
              .firstOrNull ??
          LibrarySort.newest;
      if (data['models'] is List) {
        models.addAll((data['models'] as List).whereType<String>());
      }
    } on FileSystemException {
      // New library.
    } on FormatException {
      // Ignore interrupted writes.
    } on TypeError {
      // Older settings.
    }
  }

  Future<void> saveSettings() async {
    await settings.parent.create(recursive: true);
    await settings.writeAsString(
      jsonEncode({
        'model': savedModel,
        'language': language,
        'order': order.name,
        'analytics': analytics,
        'models': models.toList(),
      }),
    );
  }

  Future<List<String>> devices() => api.devices();
  Future<void> prepare(String model) =>
      api.prepare(model: model, language: languageFor(model));
  Future<String?> pickModel() => api.pickModel();
  Future<String?> pickAudio() => api.pickAudio();
  Future<bool> export(String path) => api.exportSrt(path: path);
  Future<double> duration(String path) => api.duration(path: path);
  Future<api.Usage?> usage() => api.usage();
  Future<List<api.Recording>> search(String query) =>
      api.search(root: root, query: query);
  Stream<api.Update> transcribe(String model, String device, String input) =>
      api.transcribe(
        root: root,
        model: model,
        language: languageFor(model),
        device: device,
        input: input,
      );
  Stream<api.Update> play(String path, double start, double speed) =>
      api.play(path: path, start: start, speed: speed);
  Future<void> control(bool paused, {double? seek, double? speed}) =>
      api.control(paused: paused, seek: seek, speed: speed);
  Future<void> stop() => api.stop();
}
