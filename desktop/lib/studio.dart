import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'engine.dart';
import 'package:flutter/services.dart';
import 'editor.dart';
part 'corrections.dart';
part 'player.dart';
part 'library_controls.dart';

const blue = Color(0xff5145cb);
const muted = Color(0xff606d80);
const pale = Color(0xffe8e7fb);
const small = TextStyle(fontSize: 12, color: muted);
const label = TextStyle(
  fontSize: 10.5,
  fontWeight: FontWeight.w700,
  letterSpacing: 1.2,
  color: muted,
);
const digits = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
String clock(double t) =>
    '${(t ~/ 60).toString().padLeft(2, '0')}:${(t.toInt() % 60).toString().padLeft(2, '0')}';

class Studio extends StatelessWidget {
  const Studio(this.engine, this.model, {super.key});
  final Engine engine;
  final String model;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Luga Listener',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      scaffoldBackgroundColor: Colors.white,
      colorScheme: ColorScheme.fromSeed(seedColor: blue).copyWith(
        primary: blue,
        surface: Colors.white,
        onSurface: const Color(0xff202137),
      ),
      dividerTheme: const DividerThemeData(space: 1, color: Color(0xffe2e7ef)),
      visualDensity: VisualDensity.compact,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          side: const BorderSide(color: Color(0xffccd6e5)),
        ),
      ),
    ),
    home: Workspace(engine, model),
  );
}

class Workspace extends StatefulWidget {
  const Workspace(this.engine, this.model, {super.key});
  final Engine engine;
  final String model;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  Engine get engine => widget.engine;
  late String model = widget.model;
  final searchFocus = FocusNode();
  final search = TextEditingController();
  final captions = ScrollController();
  final player = GlobalKey<_PlayerState>();
  List<String> devices = [];
  List<Recording> entries = [];
  Recording? selected;
  final marked = <String>{};
  bool selecting = false, deleting = false;
  String? anchor;
  void exitSelection() {
    selecting = false;
    marked.clear();
    anchor = null;
  }

  void mark(Recording item) {
    setState(() {
      selecting = true;
      final index = entries.indexWhere((r) => r.path == anchor);
      if (HardwareKeyboard.instance.isShiftPressed && index >= 0) {
        final end = entries.indexOf(item);
        marked.addAll(
          entries
              .getRange(math.min(index, end), math.max(index, end) + 1)
              .map((e) => e.path),
        );
      } else {
        if (!marked.add(item.path)) marked.remove(item.path);
        anchor = item.path;
      }
    });
  }

  void sortBy(LibrarySort order) {
    setState(() {
      engine.order = order;
      entries.sort(order.compare);
    });
    save();
  }

  void selectAll() {
    setState(() {
      if (marked.length == entries.length) {
        marked.clear();
      } else {
        marked.addAll(entries.map((r) => r.path));
      }
      anchor = null;
    });
  }

  Future<void> deleteItems(List<Recording> items) async {
    if (recording || deleting || items.isEmpty) return;
    final keep = await confirmDelete(items);
    if (keep == null || !mounted) return;
    setState(() => deleting = true);
    final failures = <String>[];
    var moved = 0;
    try {
      await player.currentState?.stop();
      for (final item in items) {
        if (keep && !item.hasAudio) continue;
        try {
          await engine.deleteRecording(item.path, keep);
          moved++;
        } catch (e) {
          failures.add('${item.title} · $e');
        }
      }
      if (!mounted) return;
      exitSelection();
      message('$moved moved to Trash${keep ? " · Transcripts kept" : ""}');
      await refresh();
      if (failures.isNotEmpty && mounted) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('${failures.length} could not be moved'),
            content: SingleChildScrollView(child: Text(failures.join('\n'))),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => deleting = false);
    }
  }

  String device = '', status = 'Preparing local model…', draft = '';
  bool ready = false,
      recording = false,
      importing = false,
      stopping = false,
      preparing = false;
  final live = <String>[];
  Update? update;
  int request = 0;
  Timer? debounce;

  @override
  void initState() {
    super.initState();
    refresh();
    inputs();
    prepare(model);
  }

  void message(Object value) {
    if (mounted) setState(() => status = value.toString());
  }

  Future<void> save() async {
    try {
      await engine.saveSettings();
    } catch (e) {
      message(e);
    }
  }

  Future<void> prepare(String path) async {
    if (path.isEmpty) {
      message('Choose a local model folder to start');
      return;
    }
    final previousReady = ready;
    setState(() {
      preparing = true;
      ready = false;
      status = 'Preparing local model…';
    });
    try {
      await engine.prepare(path);
      if (!mounted) return;
      setState(() {
        engine.models.add(path);
        model = path;
        ready = true;
        status = 'Ready';
      });
      if (engine.savedModel != path || path.endsWith(Engine.whisper)) {
        engine.savedModel = path;
        await save();
      }
    } catch (e) {
      ready = previousReady;
      message(e);
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> inputs() async {
    try {
      final names = await engine.devices();
      if (mounted) {
        setState(() {
          devices = names.toSet().toList();
          if (!devices.contains(device)) device = '';
        });
      }
    } catch (e) {
      message(e);
    }
  }

  Future<void> refresh({bool latest = false}) async {
    final id = ++request;
    try {
      final items = await engine.search(search.text);
      if (!mounted || id != request) return;
      final sorted = items.toList()..sort(engine.order.compare);
      final next = latest
          ? items.firstOrNull
          : items.where((s) => s.path == selected?.path).firstOrNull ??
                sorted.firstOrNull;
      if (next?.path != selected?.path) await player.currentState?.stop();
      if (mounted && id == request) {
        setState(() {
          entries = sorted;
          marked.retainAll(sorted.map((e) => e.path));
          selected = next;
        });
      }
    } catch (e) {
      message(e);
    }
  }

  Future<void> start([String input = '']) async {
    if (!ready || recording || selecting || deleting) return;
    final oldPlayer = player.currentState;
    final ended = oldPlayer?.stop();
    setState(() {
      recording = true;
      importing = input.isNotEmpty;
      live.clear();
      draft = '';
      update = null;
      status = importing ? 'Preparing audio…' : 'Starting microphone…';
    });
    try {
      await ended;
      if (!mounted) return;
      await for (final event in engine.transcribe(model, device, input)) {
        if (!mounted) return;
        if (event.error.isNotEmpty) throw event.error;
        setState(() {
          update = event;
          draft = event.draft ? event.text : '';
          if (!event.draft && event.text.isNotEmpty) live.add(event.text);
          if (!stopping) {
            status =
                '${importing ? "Transcribing" : "Recording"} · ${clock(event.seconds)}';
          }
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (captions.hasClients) {
            captions.jumpTo(captions.position.maxScrollExtent);
          }
        });
      }
      if (!mounted) return;
      search.clear();
      message('Audio and subtitles saved');
      await refresh(latest: true);
    } catch (e) {
      message(e);
    } finally {
      if (mounted) {
        setState(() {
          recording = false;
          stopping = false;
        });
      }
    }
  }

  Future<void> importFile() async {
    try {
      final path = await engine.pickAudio();
      if (mounted && path != null) await start(path);
    } catch (e) {
      message(e);
    }
  }

  Future<void> changeModel() async {
    try {
      final path = await engine.pickModel();
      if (mounted && path != null) await prepare(path);
    } catch (e) {
      message(e);
    }
  }

  @override
  void dispose() {
    if (recording) engine.stop();
    debounce?.cancel();
    searchFocus.dispose();
    search.dispose();
    captions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 960;
    final item = selected;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            searchFocus.requestFocus,
        if (selecting)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              setState(exitSelection),
        if (selecting)
          const SingleActivator(LogicalKeyboardKey.keyA, meta: true): selectAll,
        if (selecting)
          const SingleActivator(LogicalKeyboardKey.keyA, control: true):
              selectAll,
        const SingleActivator(LogicalKeyboardKey.space): () {
          if (!selecting &&
              !deleting &&
              !searchFocus.hasFocus &&
              item?.hasAudio == true) {
            player.currentState?.toggle();
          }
        },
      },
      child: AbsorbPointer(
        absorbing: deleting,
        child: Scaffold(
          body: Row(
            children: [
              SizedBox(width: compact ? 230 : 278, child: sidebar()),
              const VerticalDivider(width: 1),
              Expanded(
                child: Column(
                  children: [
                    header(compact),
                    const Divider(),

                    Expanded(
                      child: recording
                          ? _TranscriptPanes(
                              engine: engine,
                              lines: live,
                              live: true,
                              original: liveView(),
                            )
                          : item == null
                          ? empty()
                          : Player(
                              key: player,
                              engine: engine,
                              item: item,
                              message: message,
                            ),
                    ),
                    const Divider(),
                    if (engine.analytics) ...[
                      Analytics(engine, update),
                      const Divider(),
                    ],
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 5,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.circle,
                            size: 9,
                            color: recording
                                ? Colors.red
                                : ready
                                ? Colors.teal
                                : Colors.orange,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Tooltip(
                              message: status,
                              child: Text(
                                status,
                                style: small,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          if (!compact)
                            Text(
                              'On-device · ${Engine.modelName(model)}     ',
                              style: small,
                            ),
                          const Text('Analytics', style: small),
                          Transform.scale(
                            scale: .76,
                            child: Switch(
                              value: engine.analytics,
                              onChanged: (v) {
                                setState(() => engine.analytics = v);
                                save();
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget sidebar() => ColoredBox(
    color: const Color(0xfff5f5fa),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 22, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                Image.asset('assets/luga-listener.png', width: 42, height: 42),
                const SizedBox(width: 9),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Luga Listener',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'LOCAL TRANSCRIPTION',
                      style: TextStyle(
                        fontSize: 9,
                        color: muted,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'LIBRARY  ${entries.length}',
                  style: label,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              PopupMenuButton<LibrarySort>(
                tooltip: 'Sort library',
                initialValue: engine.order,
                onSelected: sortBy,
                icon: const Icon(Icons.sort_rounded, size: 20),
                itemBuilder: (_) => [
                  for (final order in LibrarySort.values)
                    CheckedPopupMenuItem(
                      value: order,
                      checked: order == engine.order,
                      child: Text(order.label),
                    ),
                ],
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: recording || (!selecting && entries.isEmpty)
                    ? null
                    : () {
                        searchFocus.unfocus();
                        setState(() {
                          if (selecting) {
                            exitSelection();
                          } else {
                            selecting = true;
                          }
                        });
                      },
                child: Text(
                  selecting ? 'Done' : 'Select',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          if (selecting)
            Row(
              children: [
                Checkbox(
                  tristate: true,
                  value: marked.isEmpty
                      ? false
                      : marked.length == entries.length
                      ? true
                      : null,
                  onChanged: (_) => selectAll(),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: selectAll,
                    child: Text(
                      marked.length == entries.length
                          ? 'Clear all'
                          : 'Select all',
                      style: small,
                    ),
                  ),
                ),
              ],
            )
          else
            TextField(
              controller: search,
              focusNode: searchFocus,
              enabled: !recording,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Search library',
                suffixIcon: search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          search.clear();
                          refresh();
                        },
                        icon: const Icon(Icons.close, size: 16),
                      ),
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(9),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (_) {
                debounce?.cancel();
                debounce = Timer(const Duration(milliseconds: 300), refresh);
              },
              onSubmitted: (_) => refresh(),
            ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.builder(
              itemCount: entries.length,
              itemBuilder: (context, i) {
                final item = entries[i];
                final date = DateTime.tryParse(item.created)?.toLocal();
                final active = selecting
                    ? marked.contains(item.path)
                    : item.path == selected?.path && !recording;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color: active ? pale : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: recording
                          ? null
                          : () async {
                              if (selecting ||
                                  HardwareKeyboard.instance.isMetaPressed ||
                                  HardwareKeyboard.instance.isControlPressed) {
                                mark(item);
                                return;
                              }
                              if (active) return;
                              await player.currentState?.stop();
                              if (mounted) {
                                setState(() {
                                  selected = item;
                                  status = 'Ready';
                                });
                              }
                            },
                      child: Padding(
                        padding: const EdgeInsets.all(11),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (selecting)
                                  SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: Checkbox(
                                      value: active,
                                      onChanged: (_) => mark(item),
                                    ),
                                  )
                                else
                                  Icon(
                                    item.hasAudio
                                        ? Icons.graphic_eq_rounded
                                        : Icons.notes_rounded,
                                    color: active ? blue : muted,
                                    size: 16,
                                  ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: active ? blue : null,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (date != null)
                              Text(
                                '${MaterialLocalizations.of(context).formatMediumDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}',
                                style: small,
                              ),
                            const SizedBox(height: 4),
                            Text(
                              item.cues.firstOrNull?.text ?? 'No transcript',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: small,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(),
          Row(
            children: [
              const Icon(Icons.mic_none_rounded, size: 17),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Microphone',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                onPressed: recording ? null : inputs,
                tooltip: 'Refresh devices',
                icon: const Icon(Icons.refresh, size: 18),
              ),
            ],
          ),
          DropdownButton<String>(
            value: device,
            isExpanded: true,
            isDense: true,
            style: const TextStyle(fontSize: 13, color: Color(0xff24344d)),
            items: [
              for (final d in ['', ...devices])
                DropdownMenuItem(
                  value: d,
                  child: Tooltip(
                    message: d.isEmpty
                        ? 'Highest sample rate, then up to two channels'
                        : d,
                    child: Text(
                      d.isEmpty ? 'Automatic · best quality' : d,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
            onChanged: recording ? null : (v) => setState(() => device = v!),
          ),
          const SizedBox(height: 10),
          modelPicker(),
          if (model.endsWith(Engine.whisper))
            DropdownButton<String>(
              isExpanded: true,
              value: engine.language,
              items: [
                for (final option in Engine.languages.entries)
                  DropdownMenuItem(
                    value: option.key,
                    child: Row(
                      children: [
                        const Icon(Icons.translate, size: 16),
                        const SizedBox(width: 8),
                        Text(option.value),
                      ],
                    ),
                  ),
              ],
              onChanged: recording || preparing
                  ? null
                  : (value) {
                      if (value == null || value == engine.language) return;
                      engine.language = value;
                      prepare(model);
                    },
            ),
        ],
      ),
    ),
  );
  Widget header(bool compact) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                recording
                    ? (importing ? 'Transcribing audio' : 'Live session')
                    : selected?.title ?? 'Your recordings',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (!compact)
                Text(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  recording
                      ? 'Audio and captions are saved locally'
                      : selected == null
                      ? 'Private, on-device transcription'
                      : recordingInfo(context, selected!),
                  style: small,
                ),
            ],
          ),
        ),
        if (deleting) ...[
          const Text('Moving to Trash…'),
        ] else if (selecting) ...[
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffbc3244),
            ),
            onPressed: marked.isEmpty
                ? null
                : () => deleteItems(
                    entries.where((r) => marked.contains(r.path)).toList(),
                  ),
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text('Delete selected (${marked.length})'),
          ),
        ] else if (recording) ...[
          if (!importing)
            const Text(
              '●  REC    ',
              style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
            ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffc13543),
            ),
            onPressed: stopping
                ? null
                : () {
                    setState(() {
                      stopping = true;
                      status = 'Saving…';
                    });
                    engine.stop();
                  },
            icon: const Icon(Icons.stop),
            label: const Text('Stop & save'),
          ),
        ] else ...[
          if (selected != null)
            IconButton(
              tooltip: 'Delete recording',
              onPressed: () => deleteItems([selected!]),
              icon: const Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: muted,
              ),
            ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: ready ? importFile : null,
            icon: const Icon(Icons.audio_file_outlined, size: 18),
            label: const Text('Import audio'),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: ready ? () => start() : null,
            icon: const Icon(Icons.radio_button_checked, size: 17),
            label: const Text('Record'),
          ),
        ],
      ],
    ),
  );
  Widget empty() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          const Icon(Icons.graphic_eq_rounded, color: blue, size: 56),
          const SizedBox(height: 16),
          Text(
            search.text.isEmpty
                ? 'Your private media library'
                : 'No matching recordings',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            'Audio and SRT subtitles are saved together in\n${engine.root}',
            textAlign: TextAlign.center,
            style: small,
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            children: [
              FilledButton.icon(
                onPressed: ready ? () => start() : null,
                icon: const Icon(Icons.mic),
                label: const Text('Record speech'),
              ),
              OutlinedButton.icon(
                onPressed: ready ? importFile : null,
                icon: const Icon(Icons.folder_open),
                label: const Text('Open audio'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  Widget liveView() => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(importing ? 'TRANSCRIPT' : 'LIVE CAPTIONS', style: label),
        const SizedBox(height: 16),
        Expanded(
          child: ListView.builder(
            controller: captions,
            itemCount: live.length + 1,
            itemBuilder: (_, i) {
              final partial = i == live.length;
              final text = partial
                  ? (draft.isEmpty && live.isEmpty
                        ? (importing ? 'Preparing audio…' : 'Start speaking…')
                        : draft)
                  : live[i];
              return Text(
                text,
                style: TextStyle(
                  fontSize: 20,
                  height: 1.5,
                  color: partial ? muted : null,
                ),
              );
            },
          ),
        ),
      ],
    ),
  );
}

class Analytics extends StatefulWidget {
  const Analytics(this.engine, this.update, {super.key});
  final Engine engine;
  final Update? update;
  @override
  State<Analytics> createState() => _AnalyticsState();
}

class _AnalyticsState extends State<Analytics> {
  Usage? usage;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    sample();
  }

  Future<void> sample() async {
    try {
      final next = await widget.engine.usage();
      if (mounted) setState(() => usage = next);
    } catch (_) {
      /* Process metrics are optional. */
    }
    if (mounted) timer = Timer(const Duration(seconds: 1), sample);
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String ms(double? v) => v == null ? '—' : '${(v * 1000).round()} ms';
    Widget metric(String name, String value, String hint) => Expanded(
      child: Tooltip(
        message: hint,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: small),
            const SizedBox(height: 3),
            Text(
              value,
              style: digits.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
    final e = widget.update;
    return Container(
      color: const Color(0xfffafbfd),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          metric(
            'Latest word',
            ms(e?.latest),
            'Estimated time from word end to first preview',
          ),
          metric(
            'Mean · 20 words',
            ms(e?.average),
            'Average delay for up to 20 recent words',
          ),
          metric('Inference', ms(e?.inference), 'Most recent recognition time'),
          metric(
            'App CPU',
            usage == null ? '—' : '${usage!.cpu.toStringAsFixed(1)}%',
            '100% represents one CPU core',
          ),
          metric(
            'App memory',
            usage == null ? '—' : '${usage!.memory.round()} MiB',
            'Resident memory',
          ),
        ],
      ),
    );
  }
}
