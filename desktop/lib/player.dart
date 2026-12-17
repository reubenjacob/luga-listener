part of 'studio.dart';

class Player extends StatefulWidget {
  const Player({
    super.key,
    required this.engine,
    required this.item,
    required this.message,
  });
  final Engine engine;
  final Recording item;
  final void Function(Object) message;
  @override
  State<Player> createState() => _PlayerState();
}

class _PlayerState extends State<Player> {
  List<double> peaks = const [];
  final scroll = ScrollController();
  double position = 0, duration = 0, speed = 1;
  bool paused = false, dragging = false;
  Future<void>? playback;
  int active = -1;
  List<Cue> get cues => widget.item.cues;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(Player oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.path != widget.item.path ||
        oldWidget.item.hasAudio != widget.item.hasAudio) {
      load();
    }
  }

  void load() async {
    final path = widget.item.path;
    position = 0;
    active = -1;
    duration = cues.lastOrNull?.end ?? 0;
    peaks = const [];
    if (scroll.hasClients) scroll.jumpTo(0);
    if (!widget.item.hasAudio) return;
    loadWaveform(path);
    try {
      final length = await widget.engine.duration(path);
      if (mounted &&
          widget.item.path == path &&
          length.isFinite &&
          length > 0) {
        setState(() => duration = length);
      }
    } catch (_) {
      /* The last subtitle provides a fallback for older files. */
    }
  }

  Future<void> loadWaveform(String path) async {
    try {
      final values = await widget.engine.waveform(path);
      if (mounted && widget.item.path == path && widget.item.hasAudio) {
        setState(() => peaks = values);
      }
    } catch (_) {
      /* Seeking is still available for files without a waveform. */
    }
  }

  Future<void> stop() async {
    final current = playback;
    if (current == null) return;
    await widget.engine.stop();
    await current;
  }

  @override
  void dispose() {
    if (playback != null) widget.engine.stop();
    scroll.dispose();
    super.dispose();
  }

  void move(double time) {
    int low = 0, high = cues.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (cues[mid].start <= time) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final index = low > 0 && time < cues[low - 1].end ? low - 1 : -1;
    if (index != active && index >= 0 && scroll.hasClients) {
      final target = (index * 84 + 42 - scroll.position.viewportDimension / 2)
          .clamp(0.0, scroll.position.maxScrollExtent);
      scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
    setState(() {
      position = time;
      active = index;
    });
  }

  void seek(double time) {
    move(time);
    if (playback != null) widget.engine.control(paused, seek: time);
  }

  void toggle() {
    if (playback != null) {
      setState(() => paused = !paused);
      widget.engine.control(paused);
      return;
    }
    if (position >= duration) move(0);
    setState(() {
      paused = false;
      playback = listen();
    });
  }

  Future<void> listen() async {
    try {
      await for (final e in widget.engine.play(
        widget.item.path,
        position,
        speed,
      )) {
        if (!mounted) return;
        if (e.error.isNotEmpty) throw e.error;
        if (!dragging && !paused) move(e.seconds);
      }
    } catch (e) {
      if (mounted) widget.message(e);
    } finally {
      if (mounted) {
        setState(() {
          playback = null;
          paused = false;
        });
        move(0);
      }
    }
  }

  Future<void> export() async {
    try {
      if (await widget.engine.export(widget.item.path) && mounted) {
        widget.message('Subtitles exported');
      }
    } catch (e) {
      if (mounted) widget.message(e);
    }
  }

  Widget highlight(Cue c, bool current, {bool preview = false}) {
    final style = TextStyle(
      fontSize: preview ? 22 : 14,
      height: 1.35,
      fontWeight: preview ? FontWeight.w500 : FontWeight.normal,
    );
    final word = current
        ? c.words.lastIndexWhere((w) => w.start <= position)
        : -1;
    if (word < 0 ||
        position >= math.max(c.words[word].end, c.words[word].start + .15)) {
      return Text(
        c.text,
        style: style,
        maxLines: preview ? null : 3,
        overflow: preview ? null : TextOverflow.ellipsis,
        textAlign: preview ? TextAlign.center : null,
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          for (int i = 0; i < c.words.length; i++) ...[
            if (i > 0) const TextSpan(text: ' '),
            TextSpan(
              text: c.words[i].text,
              style: i == word
                  ? const TextStyle(
                      backgroundColor: Color(0xffffdf74),
                      color: Colors.black,
                    )
                  : null,
            ),
          ],
        ],
      ),
      style: style,
      maxLines: preview ? null : 3,
      overflow: preview ? null : TextOverflow.ellipsis,
      textAlign: preview ? TextAlign.center : null,
    );
  }

  Future<void> copyText() async {
    await Clipboard.setData(
      ClipboardData(text: cues.map((c) => c.text).join('\n')),
    );
    if (mounted) widget.message('Transcript copied');
  }

  Widget timeline(bool compact) => Container(
    margin: EdgeInsets.fromLTRB(20, compact ? 10 : 18, 20, 10),
    padding: EdgeInsets.fromLTRB(15, compact ? 6 : 13, 15, 8),
    decoration: BoxDecoration(
      color: const Color(0xfff6f6fd),
      border: Border.all(color: const Color(0xffe7e6f4)),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Column(
      children: [
        SizedBox(
          height: compact ? 44 : 74,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (peaks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: CustomPaint(
                    painter: _Waveform(
                      peaks,
                      duration > 0 ? (position / duration).clamp(0, 1) : 0,
                    ),
                  ),
                ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: peaks.isEmpty ? 3 : 1,
                  activeTrackColor: peaks.isEmpty ? blue : Colors.transparent,
                  inactiveTrackColor: peaks.isEmpty ? null : Colors.transparent,
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 5,
                  ),
                ),
                child: Slider(
                  value: position.clamp(0.0, duration),
                  max: math.max(duration, .001),
                  semanticFormatterCallback: clock,
                  onChangeStart: (_) => dragging = true,
                  onChanged: duration > 0 ? move : null,
                  onChangeEnd: (v) {
                    dragging = false;
                    seek(v);
                  },
                ),
              ),
            ],
          ),
        ),
        Row(
          children: [
            IconButton.filled(
              tooltip: playback != null && !paused ? 'Pause' : 'Play recording',
              onPressed: toggle,
              icon: Icon(
                playback != null && !paused
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
              ),
            ),
            if (playback != null)
              IconButton(
                tooltip: 'Stop playback',
                onPressed: stop,
                icon: const Icon(Icons.stop_rounded),
              ),
            IconButton(
              tooltip: 'Back 10 seconds',
              onPressed: () => seek(math.max(0, position - 10)),
              icon: const Icon(Icons.replay_10_rounded, size: 21),
            ),
            IconButton(
              tooltip: 'Forward 10 seconds',
              onPressed: () => seek(math.min(duration, position + 10)),
              icon: const Icon(Icons.forward_10_rounded, size: 21),
            ),
            const SizedBox(width: 8),
            Text(
              clock(position),
              style: digits.copyWith(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            Text(
              '  /  ${clock(duration)}',
              style: digits.copyWith(color: muted, fontSize: 13),
            ),
            const Spacer(),
            DropdownButton<double>(
              value: speed,
              isDense: true,
              underline: const SizedBox(),
              style: const TextStyle(
                color: blue,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
              items: [
                for (final rate in <double>[.5, .75, 1, 1.25, 1.5, 1.75, 2])
                  DropdownMenuItem(
                    value: rate,
                    child: Text(
                      '${rate.toString().replaceFirst(RegExp(r"\.0$"), "")}×',
                    ),
                  ),
              ],
              onChanged: (v) {
                setState(() => speed = v!);
                if (playback != null) {
                  widget.engine.control(paused, speed: speed);
                }
              },
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, limits) {
      final compact = limits.maxHeight < 440;
      return Column(
        children: [
          if (widget.item.hasAudio) timeline(compact),
          if (playback != null && !compact)
            SizedBox(
              height: 78,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: active >= 0
                      ? highlight(cues[active], true, preview: true)
                      : const SizedBox(),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 20, 5),
            child: Row(
              children: [
                const Text(
                  'Transcript',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 8),
                if (!widget.item.hasAudio)
                  const Icon(Icons.notes_rounded, size: 18, color: muted),
                const Spacer(),
                IconButton(
                  tooltip: 'Copy transcript',
                  onPressed: cues.isEmpty ? null : copyText,
                  icon: const Icon(
                    Icons.copy_all_rounded,
                    size: 19,
                    color: muted,
                  ),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: export,
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('Export SRT'),
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: cues.isEmpty
                ? const Center(
                    child: Text('No subtitle cues available', style: small),
                  )
                : _TranscriptPanes(
                    key: ValueKey(widget.item.path),
                    engine: widget.engine,
                    lines: cues.map((c) => c.text).toList(),
                    original: Scrollbar(
                      controller: scroll,
                      child: ListView.builder(
                        controller: scroll,
                        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                        itemExtent: 84,
                        itemCount: cues.length,
                        itemBuilder: (_, i) {
                          final c = cues[i];
                          return Center(
                            child: ListTile(
                              selected: i == active,
                              selectedTileColor: pale,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              leading: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: i == active
                                      ? Colors.white
                                      : const Color(0xfff3f3f8),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  clock(c.start),
                                  style: digits.copyWith(
                                    color: i == active ? blue : muted,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              title: highlight(c, i == active),
                              onTap: widget.item.hasAudio
                                  ? () => seek(c.start)
                                  : null,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
          ),
        ],
      );
    },
  );
}

class _Waveform extends CustomPainter {
  _Waveform(this.peaks, this.progress);
  final List<double> peaks;
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(1, (size.width / 4).floor());
    final step = size.width / count;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.4;
    for (int i = 0; i < count; i++) {
      final x = (i + .5) * step;
      double amplitude = 0;
      for (
        int j = i * peaks.length ~/ count;
        j < (i + 1) * peaks.length / count;
        j++
      ) {
        amplitude = math.max(amplitude, peaks[j]);
      }
      final half = math.max(.65, (size.height / 2 - 4) * amplitude);
      paint.color = x <= size.width * progress ? blue : const Color(0xffa49de0);
      canvas.drawLine(
        Offset(x, size.height / 2 - half),
        Offset(x, size.height / 2 + half),
        paint,
      );
    }
    final x = size.width * progress;
    canvas.drawLine(
      Offset(x, 2),
      Offset(x, size.height - 2),
      paint
        ..color = blue
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(_Waveform old) =>
      progress != old.progress || peaks != old.peaks;
}
