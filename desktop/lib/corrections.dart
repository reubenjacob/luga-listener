part of 'studio.dart';

class _TranscriptPanes extends StatefulWidget {
  const _TranscriptPanes({
    super.key,
    required this.original,
    required this.engine,
    required this.lines,
    this.live = false,
  });
  final Widget original;
  final Engine engine;
  final List<String> lines;
  final bool live;
  @override
  State<_TranscriptPanes> createState() => _TranscriptPanesState();
}

class _TranscriptPanesState extends State<_TranscriptPanes> {
  LocalEditor? editor;
  int next = 0;
  bool busy = false, show = true;
  String? error;
  final paragraphs = <String>[];
  final scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    process();
  }

  @override
  void didUpdateWidget(_TranscriptPanes old) {
    super.didUpdateWidget(old);
    process();
  }

  @override
  void dispose() {
    editor?.cancel();
    scroll.dispose();
    super.dispose();
  }

  Future<void> process() async {
    if (busy || !show || error != null || next >= widget.lines.length) return;
    busy = true;
    final worker = editor ??= widget.engine.createEditor();
    try {
      while (mounted && worker == editor && next < widget.lines.length) {
        var end = next + 1;
        var chunk = widget.lines[next];
        while (end < widget.lines.length &&
            chunk.length + widget.lines[end].length < 650) {
          chunk += ' ${widget.lines[end++]}';
        }
        final result = await worker.correct(chunk);
        if (!mounted || worker != editor) return;
        setState(() {
          paragraphs.add(result);
          next = end;
        });
        if (widget.live) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && scroll.hasClients) {
              scroll.jumpTo(scroll.position.maxScrollExtent);
            }
          });
        }
      }
    } catch (e) {
      if (mounted && worker == editor) {
        error = e is StateError ? e.message : 'Unable to run local correction.';
      }
    } finally {
      if (mounted && worker == editor) setState(() => busy = false);
    }
  }

  void toggle() {
    setState(() {
      show = !show;
      if (!show) {
        editor?.cancel();
        editor = null;
        busy = false;
      } else {
        error = null;
        process();
      }
    });
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(flex: 11, child: widget.original),
      const VerticalDivider(width: 1),
      if (!show)
        Align(
          alignment: Alignment.topCenter,
          child: IconButton(
            tooltip: 'Show English corrections',
            icon: const Icon(Icons.auto_fix_high_outlined),
            onPressed: toggle,
          ),
        )
      else
        Expanded(
          flex: 10,
          child: ColoredBox(
            color: const Color(0xfff8f8fe),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 16, right: 4),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'English corrections',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy corrections',
                        icon: const Icon(Icons.copy_rounded, size: 17),
                        onPressed: paragraphs.isEmpty || busy || error != null
                            ? null
                            : () async {
                                await Clipboard.setData(
                                  ClipboardData(text: paragraphs.join('\n\n')),
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Corrections copied'),
                                    ),
                                  );
                                }
                              },
                      ),
                      IconButton(
                        tooltip: 'Hide corrections',
                        icon: const Icon(Icons.last_page, size: 18),
                        onPressed: toggle,
                      ),
                    ],
                  ),
                ),
                if (busy)
                  const LinearProgressIndicator(minHeight: 2)
                else
                  const Divider(height: 2),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scroll,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Qwen2.5 1.5B · Local draft', style: small),
                        const SizedBox(height: 10),
                        if (paragraphs.isNotEmpty)
                          SelectableText(
                            paragraphs.join('\n\n'),
                            style: const TextStyle(fontSize: 15, height: 1.55),
                          ),
                        if (error != null) ...[
                          Text(error!, style: small),
                          TextButton(
                            onPressed: () {
                              setState(() => error = null);
                              process();
                            },
                            child: const Text('Retry'),
                          ),
                        ] else if (paragraphs.isEmpty)
                          Text(
                            busy
                                ? 'Reviewing English…'
                                : 'Waiting for finalized speech…',
                            style: small,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}
