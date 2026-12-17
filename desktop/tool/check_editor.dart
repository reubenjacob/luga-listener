import 'dart:io';
import 'package:luga_listener/editor.dart';

Future<void> main(List<String> args) async {
  final editor = LocalEditor(args.single);
  const input = 'i went too the store yesterday it was closed';
  final result = await editor.correct(input);
  stdout.writeln(result);
  if (!result.startsWith('I went to the store') ||
      !result.endsWith('closed.')) {
    throw StateError('Unexpected correction');
  }
}
