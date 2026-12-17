import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'src/rust/frb_generated.dart';
import 'engine.dart';
import 'studio.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  final home = env['USERPROFILE'] ?? env['HOME'] ?? Directory.current.path;
  final folder = File(Platform.resolvedExecutable).parent.path;
  final library = Platform.isWindows
      ? 'parakeet_native.dll'
      : Platform.isMacOS
      ? 'libparakeet_native.dylib'
      : 'libparakeet_native.so';
  try {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(
        env['STUDIO_LIBRARY'] ?? '$folder/$library',
      ),
    );
    final engine = Engine(
      env['STUDIO_ROOT'] ?? '$home/Documents/ParakeetStudio',
    );
    await engine.loadSettings();
    final model = await engine.discover(
      env['STUDIO_MODEL'],
      env['STUDIO_MODELS_DIR'] ??
          const String.fromEnvironment('STUDIO_MODELS_DIR'),
    );
    runApp(Studio(engine, model));
  } catch (e) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SelectableText('Cannot start the local engine. $e'),
          ),
        ),
      ),
    );
  }
}
