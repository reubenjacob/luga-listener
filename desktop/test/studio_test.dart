import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luga_listener/engine.dart';
import 'package:luga_listener/editor.dart';
import 'package:luga_listener/studio.dart';

class FakeEditor extends LocalEditor {
  FakeEditor() : super('');
  @override
  Future<String> correct(String text) async => 'Edited: $text';
}

class Fixture extends Engine {
  @override
  LocalEditor createEditor() => FakeEditor();

  Fixture() : super('test') {
    analytics = true;
    models.addAll(Engine.integrated);
  }
  bool? kept;
  String? loaded;
  @override
  Future<List<double>> waveform(String path) async => List.filled(512, .4);
  @override
  Future<void> deleteRecording(String path, bool keepText) async {
    kept = keepText;
  }

  final events = StreamController<Update>();
  bool paused = false;
  double? seek;
  String? exported;
  @override
  Future<void> prepare(String model) async {
    loaded = model;
  }

  @override
  Future<void> saveSettings() async {}
  @override
  Future<Usage?> usage() async => const Usage(cpu: 12, memory: 123);
  @override
  Future<double> duration(String path) async => 4;
  @override
  Future<List<String>> devices() async => ['USB'];
  @override
  Future<List<Recording>> search(String query) async => [
    const Recording(
      hasAudio: true,
      title: 'Interview',
      created: '2026-12-01T12:00:00Z',
      path: 'test',
      cues: [
        Cue(
          start: 0,
          end: 1,
          text: 'Hello',
          words: [TimedWord(text: 'Hello', start: 0, end: 1)],
        ),
        Cue(start: 2, end: 3, text: 'World', words: []),
      ],
    ),
  ];
  @override
  Stream<Update> transcribe(String model, String device, String input) =>
      events.stream;
  @override
  Stream<Update> play(String path, double start, double speed) => events.stream;
  @override
  Future<void> control(bool paused, {double? seek, double? speed}) async {
    this.paused = paused;
    this.seek = seek;
  }

  @override
  Future<bool> export(String path) async {
    exported = path;
    return true;
  }

  @override
  Future<void> stop() => events.close();
  void emit(double t, {String text = '', bool draft = false}) => events.add(
    Update(
      text: text,
      draft: draft,
      inference: .08,
      seconds: t,
      delay: .2,
      error: '',
    ),
  );
}

class LibraryFixture extends Fixture {
  final deleted = <String, bool>{};
  @override
  Future<List<Recording>> search(String query) async =>
      [
            const Recording(
              hasAudio: true,
              title: 'Zulu',
              created: '2026-12-03T00:00:00Z',
              path: 'z',
              cues: [],
            ),
            const Recording(
              hasAudio: true,
              title: 'Alpha',
              created: '2026-12-02T00:00:00Z',
              path: 'a',
              cues: [],
            ),
            const Recording(
              hasAudio: false,
              title: 'Notes',
              created: '2026-12-01T00:00:00Z',
              path: 'n',
              cues: [],
            ),
          ]
          .where((e) => query.isEmpty || e.title.toLowerCase().contains(query))
          .toList();
  @override
  Future<void> deleteRecording(String path, bool keepText) async {
    deleted[path] = keepText;
  }
}

void main() {
  test('leave Indic scripts and changed numbers alone', () {
    expect(likelyEnglish('This is an English transcript.'), isTrue);
    for (final line in ['മലയാളം', 'यह ठीक है', 'தமிழ்', 'Hello தமிழ்']) {
      expect(likelyEnglish(line), isFalse);
    }
    expect(safeEdit('Meet at 8', 'Meet at 9.'), isFalse);
    expect(safeEdit('meet at 8', 'Meet at 8.'), isTrue);
    expect(safeEdit('Meet at 8', 'Dinner by 8'), isFalse);
  });
  testWidgets('correction pane is independent of original text', (t) async {
    await t.pumpWidget(Studio(Fixture(), 'model'));
    await t.pumpAndSettle();
    expect(find.text('Edited: Hello World'), findsOneWidget);
    await t.tap(find.byTooltip('Hide corrections'));
    await t.pumpAndSettle();
    expect(find.text('Edited: Hello World'), findsNothing);
    expect(find.text('World'), findsOneWidget);
    await t.tap(find.byTooltip('Show English corrections'));
    await t.pumpAndSettle();
    expect(find.text('Edited: Hello World'), findsOneWidget);
  });

  testWidgets('filter, select all, sort and delete only matching audio', (
    t,
  ) async {
    final engine = LibraryFixture();
    await t.pumpWidget(Studio(engine, 'model'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'l');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.tap(find.text('Select'));
    await t.pumpAndSettle();
    await t.tap(find.text('Select all'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Sort library'));
    await t.pumpAndSettle();
    await t.tapAt(t.getCenter(find.text('Title A–Z')));
    await t.pumpAndSettle();
    expect(engine.order, LibrarySort.az);
    expect(
      t.getTopLeft(find.text('Alpha')).dy,
      lessThan(
        t
            .getTopLeft(
              find.descendant(
                of: find.byType(ListView),
                matching: find.text('Zulu'),
              ),
            )
            .dy,
      ),
    );
    await t.tap(find.text('Delete selected (2)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(engine.deleted, isEmpty);
    await t.tap(find.text('Delete selected (2)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Move to Trash'));
    await t.pumpAndSettle();
    expect(engine.deleted, {'a': true, 'z': true});
  });
  testWidgets('mixed multi-selection keeps existing transcripts by default', (
    t,
  ) async {
    final engine = LibraryFixture();
    await t.pumpWidget(Studio(engine, 'model'));
    await t.pumpAndSettle();
    await t.tap(find.text('Select'));
    await t.pumpAndSettle();
    await t.tap(find.text('Select all'));
    await t.pumpAndSettle();
    await t.tap(find.text('Alpha'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete selected (2)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Move to Trash'));
    await t.pumpAndSettle();
    expect(engine.deleted, {'z': true});
  });
  testWidgets('model menu changes the active model and persists selection', (
    t,
  ) async {
    final engine = Fixture();
    await t.pumpWidget(Studio(engine, Engine.multilingual));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Switch model'));
    await t.pumpAndSettle();
    expect(find.text('Omnilingual 1B'), findsOneWidget);
    expect(find.text('Parakeet 110M'), findsOneWidget);
    expect(find.text('Malayalam, Hindi, Tamil & more'), findsOneWidget);
    await t.tap(find.text('Omnilingual 300M'));
    await t.pumpAndSettle();
    expect(engine.loaded, Engine.omnilingual);
    expect(engine.savedModel, Engine.omnilingual);
    await t.tap(find.byTooltip('Switch model'));
    await t.pumpAndSettle();
    await t.tap(find.text('Parakeet 110M'));
    await t.pumpAndSettle();
    expect(engine.loaded, Engine.english);
    expect(engine.savedModel, Engine.english);
    await t.tap(find.byTooltip('Switch model'));
    await t.pumpAndSettle();
    expect(find.text('Whisper Small.en'), findsOneWidget);
    expect(find.text('Zipformer Small'), findsOneWidget);
    await t.tap(find.text('Whisper Small'));
    await t.pumpAndSettle();
    await t.tap(find.text('Automatic').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Hindi').last);
    await t.pumpAndSettle();
    expect(engine.languageFor(engine.loaded!), 'hi');
    expect(engine.languageFor(Engine.omnilingual), isNull);
  });
  testWidgets('delete requires confirmation and defaults to keeping text', (
    t,
  ) async {
    final engine = Fixture();
    await t.pumpWidget(Studio(engine, 'model'));
    await t.pumpAndSettle();
    for (final action in ['Cancel', 'Move to Trash', 'Move to Trash']) {
      await t.tap(find.byTooltip('Delete recording'));
      await t.pumpAndSettle();
      final previous = engine.kept;
      if (previous == true) await t.tap(find.byType(Checkbox));
      await t.tap(find.text(action));
      await t.pumpAndSettle();
      expect(engine.kept, action == 'Cancel' ? null : previous != true);
    }
  });
  testWidgets('draft revisions replace each other and stop saves the session', (
    t,
  ) async {
    final engine = Fixture();
    await t.pumpWidget(Studio(engine, 'model'));
    await t.pumpAndSettle();
    await t.tap(find.text('Record'));
    await t.pump();
    engine.emit(.5, text: 'Wel', draft: true);
    await t.pumpAndSettle();
    expect(find.text('Wel'), findsOneWidget);
    engine.emit(1, text: 'Welcome', draft: true);
    await t.pumpAndSettle();
    expect(find.text('Wel'), findsNothing);
    engine.emit(4, text: 'Welcome');
    await t.pumpAndSettle();
    expect(find.text('Welcome'), findsOneWidget);
    expect(find.text('80 ms'), findsOneWidget);
    await t.tap(find.text('Stop & save'));
    await t.pumpAndSettle();
    expect(find.text('Export SRT'), findsOneWidget);
  });
  testWidgets(
    'playback highlights only active cues, pauses, seeks and exports',
    (t) async {
      final engine = Fixture();
      await t.pumpWidget(Studio(engine, 'model'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Play recording'));
      await t.pump();
      for (final time in [.5, 1.0]) {
        engine.emit(time);
        await t.pumpAndSettle();
        expect(
          t.widget<ListTile>(find.byType(ListTile).first).selected,
          time < 1,
        );
      }
      await t.tap(find.byTooltip('Pause'));
      await t.pump();
      expect(engine.paused, isTrue);
      await t.ensureVisible(find.text('World'));
      await t.tap(find.text('World'));
      await t.pumpAndSettle();
      expect(engine.seek, 2);
      await t.tap(find.text('Export SRT'));
      await t.pump();
      expect(engine.exported, 'test');
      await t.tap(find.byTooltip('Stop playback'));
      await t.pumpAndSettle();
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(find.text('App CPU'), findsNothing);
    },
  );
}
