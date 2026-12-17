import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A conservative gate for short ASR passages. Leave other scripts untouched.
bool likelyEnglish(String text) {
  if (RegExp(r'[^\x00-\x7F\u2000-\u206f]', unicode: true).hasMatch(text)) {
    return false;
  }
  return RegExp(
    r"\b(the|a|an|are|and|or|for|hello|this|that|can|could|would|will|should|i|my|we|they|you|your|our|he|she|it|is|am|was|were|to|in|of|with|have|has|do|did|what|where|how|please|good|thank|thanks)\b",
    caseSensitive: false,
  ).hasMatch(text);
}

class LocalEditor {
  static const filename = 'qwen2.5-1.5b-instruct-q4_k_m.gguf';
  LocalEditor(this.folder);
  final String folder;
  Process? _active;
  bool _cancelled = false;
  void cancel() {
    _cancelled = true;
    _active?.kill();
  }

  Future<String> correct(String text) async {
    if (_cancelled || !likelyEnglish(text)) return text;
    final model = File('$folder/$filename');
    if (!await model.exists()) {
      throw StateError('Install Qwen using scripts/download_editor.py.');
    }
    final command =
        Platform.environment['LUGA_LLAMA'] ??
        (Platform.isMacOS &&
                File('/opt/homebrew/bin/llama-completion').existsSync()
            ? '/opt/homebrew/bin/llama-completion'
            : 'llama-completion');
    final prompt =
        '''<|im_start|>system
Correct English transcript punctuation, casing, spelling and grammar. Preserve meaning and names. Return only corrected text.<|im_end|>
<|im_start|>user
${text.replaceAll('<|', '< |')}<|im_end|>
<|im_start|>assistant
''';
    Directory? temporary;
    try {
      var path = '/dev/stdin';
      if (Platform.isWindows) {
        temporary = await Directory.systemTemp.createTemp('luga-editor-');
        path = '${temporary.path}/input.txt';
        await File(path).writeAsString(prompt);
      }
      if (_cancelled) return text;
      final child = await Process.start(command, [
        '-m',
        model.path,
        '--temp',
        '0',
        '-c',
        '2048',
        '-n',
        '512',
        '--no-conversation',
        '--no-display-prompt',
        '--no-escape',
        '-f',
        path,
        if (Platform.environment['LUGA_EDITOR_CPU'] == '1') ...[
          '--device',
          'none',
          '-ngl',
          '0',
        ],
      ]);
      _active = child;
      if (_cancelled) child.kill();
      final output = child.stdout.transform(utf8.decoder).join();
      unawaited(child.stderr.drain<void>());
      if (!Platform.isWindows && !_cancelled) {
        child.stdin.add(utf8.encode(prompt));
      }
      await child.stdin.close();
      final code = await child.exitCode.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          child.kill();
          return -1;
        },
      );
      final result = (await output)
          .replaceFirst(RegExp(r'\s*\[end of text\]\s*$'), '')
          .trim();
      if (code != 0 || result.isEmpty) {
        throw StateError(
          'Local correction failed. Check llama.cpp and the model.',
        );
      }
      return safeEdit(text, result) ? result : text;
    } on ProcessException {
      throw StateError(
        'Install llama.cpp with llama-completion or set LUGA_LLAMA.',
      );
    } finally {
      _active?.kill();
      _active = null;
      await temporary?.delete(recursive: true);
    }
  }
}

bool safeEdit(String source, String edit) {
  String numbers(String s) =>
      RegExp(r'\d+').allMatches(s).map((m) => m[0]).join('|');
  if (numbers(source) != numbers(edit) ||
      edit.length > source.length * 1.5 + 8 ||
      edit.length < source.length * .65) {
    return false;
  }
  Set<String> words(String s) =>
      RegExp(r'[a-z]+').allMatches(s.toLowerCase()).map((m) => m[0]!).toSet();
  final original = words(source);
  return original.intersection(words(edit)).length >= original.length * .6;
}
