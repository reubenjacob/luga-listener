part of 'studio.dart';

String recordingInfo(BuildContext context, Recording item) {
  final date = DateTime.tryParse(item.created)?.toLocal();
  return [
    if (date != null) MaterialLocalizations.of(context).formatMediumDate(date),
    if (date != null) TimeOfDay.fromDateTime(date).format(context),
    if (!item.hasAudio) 'Transcript only',
    '${item.cues.length} captions',
  ].join('   ·   ');
}

extension _LibraryControls on _WorkspaceState {
  Widget modelPicker() => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: Color(0xffe1e1eb)),
    ),
    child: PopupMenuButton<String>(
      enabled: !recording && !preparing,
      tooltip: 'Switch model',
      constraints: const BoxConstraints(minWidth: 275, maxWidth: 340),
      position: PopupMenuPosition.over,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: (path) {
        if (path.isEmpty) {
          changeModel();
        } else if (path != model || !ready) {
          prepare(path);
        }
      },
      itemBuilder: (_) => [
        for (final path in engine.models)
          PopupMenuItem(
            value: path,
            height: 62,
            child: Row(
              children: [
                Icon(
                  path == model && ready
                      ? Icons.check_circle
                      : Icons.memory_rounded,
                  size: 18,
                  color: path == model ? blue : muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Tooltip(
                    message: path,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          Engine.modelName(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          path.endsWith(Engine.omnilingual)
                              ? 'Malayalam, Hindi, Tamil & more'
                              : Engine.description(path),
                          style: small,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: '',
          child: Row(
            children: [
              Icon(Icons.create_new_folder_outlined, size: 18),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Add model folder…',
                  style: TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(
          children: [
            if (preparing)
              const SizedBox.square(
                dimension: 17,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              const Icon(Icons.memory_rounded, size: 19, color: blue),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preparing ? 'Loading model…' : Engine.modelName(model),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    ready ? Engine.description(model) : 'Local model',
                    style: small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const Icon(Icons.unfold_more_rounded, size: 17, color: muted),
          ],
        ),
      ),
    ),
  );

  Future<bool?> confirmDelete(List<Recording> items) {
    final audio = items.where((item) => item.hasAudio).length;
    final single = items.length == 1;
    var keep = audio > 0;
    return showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          title: Text(
            single
                ? (audio > 0 ? 'Delete recording?' : 'Delete transcript?')
                : 'Delete ${items.length} selected items?',
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final item in items.take(4)) ...[
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(recordingInfo(context, item), style: small),
                  ],
                  if (items.length > 4)
                    Text('and ${items.length - 4} more', style: small),
                  const SizedBox(height: 14),
                  Text(
                    keep
                        ? 'Move audio and imported audio copies from $audio recording${audio == 1 ? "" : "s"} to Trash. All transcripts and subtitles will stay in the library.'
                        : 'Move ${single ? "the entire session folder" : "all ${items.length} session folders"} to Trash, including audio, transcripts, subtitles and metrics.',
                  ),
                  if (audio > 0)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('Keep transcripts and subtitles'),
                      value: keep,
                      onChanged: (v) => change(() => keep = v!),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xffbc3244),
              ),
              onPressed: () => Navigator.pop(context, keep),
              child: const Text('Move to Trash'),
            ),
          ],
        ),
      ),
    );
  }
}
