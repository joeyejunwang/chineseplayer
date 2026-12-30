import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'app_colors.dart';
import 'last_played.dart';
import 'library_models.dart';

class LibraryBackground extends StatelessWidget {
  const LibraryBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF080307), Colors.black, Color(0xFF12080F)]
              : const [Color(0xFFFFF8FB), Colors.white, Color(0xFFFFEEF5)],
        ),
      ),
    );
  }
}

class LibraryHeader extends StatelessWidget {
  const LibraryHeader({
    super.key,
    required this.title,
    required this.count,
    required this.folderView,
    required this.onBack,
    required this.onAddFolder,
    required this.onAddVideo,
    required this.onSettings,
  });

  final String title;
  final int count;
  final bool folderView;
  final VoidCallback? onBack;
  final VoidCallback onAddFolder;
  final VoidCallback onAddVideo;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final copy = Row(
      children: [
        if (onBack != null) ...[
          IconButton(
            onPressed: onBack,
            tooltip: 'Back to all videos',
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 29,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.8,
                  height: 1,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                count == 0
                    ? folderView
                          ? 'This folder contains no supported media files.'
                          : 'Add videos or video folders, then play anything in your library.'
                    : folderView
                    ? '$count media item${count == 1 ? '' : 's'} in this folder.'
                    : '$count media item${count == 1 ? '' : 's'} ready to play.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 13,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 9,
      runSpacing: 7,
      children: [
        OutlinedButton.icon(
          onPressed: onAddFolder,
          icon: const Icon(Icons.create_new_folder_outlined),
          label: const Text('Add Video Folder'),
          style: _buttonStyle(false),
        ),
        FilledButton.icon(
          onPressed: onAddVideo,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Add Video'),
          style: _buttonStyle(true),
        ),
        IconButton(
          onPressed: onSettings,
          tooltip: 'Settings',
          icon: const Icon(Icons.settings_rounded, size: 19),
          style: IconButton.styleFrom(
            fixedSize: const Size(40, 40),
            backgroundColor: const Color(0xFF542438),
            foregroundColor: Colors.white,
            side: const BorderSide(color: Color(0xFFE75889)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, size) => size.maxWidth < 820
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [copy, const SizedBox(height: 12), actions],
            )
          : Row(
              children: [
                Expanded(child: copy),
                actions,
              ],
            ),
    );
  }

  ButtonStyle _buttonStyle(bool filled) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
    textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13)),
    backgroundColor: WidgetStatePropertyAll(
      filled ? AppColors.camellia : const Color(0xFF542438),
    ),
    foregroundColor: const WidgetStatePropertyAll(Colors.white),
    side: const WidgetStatePropertyAll(BorderSide(color: Color(0xFFE75889))),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}

class LibraryToolbar extends StatelessWidget {
  const LibraryToolbar({
    super.key,
    required this.controller,
    required this.sort,
    required this.gridView,
    required this.onSort,
    required this.onView,
  });

  final TextEditingController controller;
  final LibrarySort sort;
  final bool gridView;
  final ValueChanged<LibrarySort> onSort;
  final ValueChanged<bool> onView;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: Color(0xFFD64D7D)),
    );
    final search = TextField(
      controller: controller,
      decoration: InputDecoration(
        hintText: 'Search videos and folders...',
        hintStyle: const TextStyle(fontSize: 13),
        prefixIcon: const Icon(Icons.search_rounded),
        prefixIconConstraints: const BoxConstraints(minWidth: 40),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                onPressed: controller.clear,
                icon: const Icon(Icons.close_rounded),
              ),
        filled: true,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        constraints: const BoxConstraints(minHeight: 40, maxHeight: 40),
        fillColor: Theme.of(context).colorScheme.surfaceContainer,
        enabledBorder: border,
        focusedBorder: border,
      ),
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<LibrarySort>(
          initialValue: sort,
          onSelected: onSort,
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: LibrarySort.nameAscending,
              child: Text('Name (A–Z)'),
            ),
            PopupMenuItem(
              value: LibrarySort.nameDescending,
              child: Text('Name (Z–A)'),
            ),
            PopupMenuItem(
              value: LibrarySort.newest,
              child: Text('Newest first'),
            ),
          ],
          child: _ControlBox(
            child: Row(
              children: [
                const Icon(Icons.swap_vert_rounded),
                const SizedBox(width: 7),
                Text(switch (sort) {
                  LibrarySort.nameAscending => 'Sort: Name (A–Z)',
                  LibrarySort.nameDescending => 'Sort: Name (Z–A)',
                  LibrarySort.newest => 'Sort: Newest',
                }),
                const SizedBox(width: 9),
                const Icon(Icons.expand_more_rounded),
              ],
            ),
          ),
        ),
        const SizedBox(width: 9),
        _ControlBox(
          padding: EdgeInsets.zero,
          child: Row(
            children: [
              _ViewButton(
                icon: Icons.grid_view_rounded,
                selected: gridView,
                onTap: () => onView(true),
              ),
              _ViewButton(
                icon: Icons.view_list_rounded,
                selected: !gridView,
                onTap: () => onView(false),
              ),
            ],
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, size) => size.maxWidth < 730
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [search, const SizedBox(height: 10), controls],
            )
          : Row(
              children: [
                Expanded(child: search),
                const SizedBox(width: 14),
                controls,
              ],
            ),
    );
  }
}

class _ControlBox extends StatelessWidget {
  const _ControlBox({required this.child, this.padding});
  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => Container(
    height: 40,
    padding: padding ?? const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: const Color(0xFFD64D7D)),
    ),
    child: child,
  );
}

class _ViewButton extends StatelessWidget {
  const _ViewButton({
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(14),
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 42,
      height: 36,
      decoration: BoxDecoration(
        color: selected ? AppColors.camellia : Colors.transparent,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(icon),
    ),
  );
}

class LibraryItems extends StatelessWidget {
  const LibraryItems({
    super.key,
    required this.folders,
    required this.files,
    required this.folderCounts,
    required this.prepStates,
    required this.keyOf,
    required this.gridView,
    required this.hasQuery,
    required this.lastPlayed,
    required this.isStandalone,
    required this.onPlay,
    required this.onRebuild,
    required this.onShowLog,
    required this.onRemoveFile,
    required this.onRemoveFolder,
    required this.onOpenFolder,
    required this.onAddVideo,
  });

  final List<String> folders;
  final List<String> files;
  final Map<String, int> folderCounts;
  final Map<String, MediaPrepState> prepStates;
  final String Function(String) keyOf;
  final bool gridView;
  final bool hasQuery;
  final LastPlayed? lastPlayed;
  final bool Function(String) isStandalone;
  final ValueChanged<String> onPlay;
  final void Function(String path, {int? step}) onRebuild;
  final ValueChanged<String> onShowLog;
  final ValueChanged<String> onRemoveFile;
  final ValueChanged<String> onRemoveFolder;
  final ValueChanged<String> onOpenFolder;
  final VoidCallback onAddVideo;

  @override
  Widget build(BuildContext context) {
    final count = folders.length + files.length;
    if (count == 0) {
      return _EmptyLibrary(hasQuery: hasQuery, onAddVideo: onAddVideo);
    }
    Widget item(int index) {
      if (index < folders.length) {
        final path = folders[index];
        return _FolderCard(
          path: path,
          count: folderCounts[path] ?? 0,
          grid: gridView,
          onOpen: () => onOpenFolder(path),
          onRemove: () => onRemoveFolder(path),
        );
      }
      final path = files[index - folders.length];
      final resume = lastPlayed != null && _samePath(lastPlayed!.path, path)
          ? lastPlayed!.lyricIndex
          : null;
      return _MediaCard(
        path: path,
        grid: gridView,
        resumeIndex: resume,
        prepState: prepStates[keyOf(path)],
        onPlay: () => onPlay(path),
        onRebuild: (step) => onRebuild(path, step: step),
        onShowLog: () => onShowLog(path),
        onRemove: isStandalone(path) ? () => onRemoveFile(path) : null,
      );
    }

    if (!gridView) {
      return ListView.separated(
        padding: const EdgeInsets.only(bottom: 30),
        itemCount: count,
        itemBuilder: (_, index) => SizedBox(height: 72, child: item(index)),
        separatorBuilder: (_, _) => const SizedBox(height: 8),
      );
    }
    return LayoutBuilder(
      builder: (context, size) {
        final columns = size.maxWidth >= 1080
            ? 5
            : size.maxWidth >= 780
            ? 4
            : size.maxWidth >= 520
            ? 3
            : size.maxWidth >= 340
            ? 2
            : 1;
        return GridView.builder(
          padding: const EdgeInsets.only(bottom: 30),
          itemCount: count,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.18,
          ),
          itemBuilder: (_, index) => item(index),
        );
      },
    );
  }

  bool _samePath(String a, String b) => Platform.isWindows
      ? p.normalize(a).toLowerCase() == p.normalize(b).toLowerCase()
      : p.normalize(a) == p.normalize(b);
}

class _FolderCard extends StatelessWidget {
  const _FolderCard({
    required this.path,
    required this.count,
    required this.grid,
    required this.onOpen,
    required this.onRemove,
  });

  final String path;
  final int count;
  final bool grid;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => _CardFrame(
    onTap: onOpen,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: grid ? 8 : 5),
      child: Row(
        children: [
          const Icon(Icons.folder_rounded, size: 34, color: Color(0xFFFF5D91)),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.basename(path),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$count media item${count == 1 ? '' : 's'}',
                  style: const TextStyle(fontSize: 10),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Folder options',
            padding: EdgeInsets.zero,
            iconSize: 18,
            onSelected: (_) => onRemove(),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'remove',
                child: Text('Remove from library'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _MediaCard extends StatelessWidget {
  const _MediaCard({
    required this.path,
    required this.grid,
    required this.resumeIndex,
    required this.prepState,
    required this.onPlay,
    required this.onRebuild,
    required this.onShowLog,
    required this.onRemove,
  });

  final String path;
  final bool grid;
  final int? resumeIndex;
  final MediaPrepState? prepState;
  final VoidCallback onPlay;
  final ValueChanged<int?> onRebuild;
  final VoidCallback onShowLog;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final isProcessing = prepState?.status == PrepStatus.processing;
    final isFailed = prepState?.status == PrepStatus.failed;
    final subtitleText = isProcessing || isFailed
        ? 'Step ${prepState!.currentStep}/${prepState!.totalSteps}: ${prepState!.stepLabel}'
        : resumeIndex == null
        ? p.extension(path).replaceFirst('.', '').toUpperCase()
        : 'Resume at lyric ${resumeIndex! + 1}';

    final info = Padding(
      padding: const EdgeInsets.fromLTRB(9, 3, 3, 3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.basenameWithoutExtension(path),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9,
                    color: isFailed
                        ? Theme.of(context).colorScheme.error
                        : isProcessing
                        ? const Color(0xFFFFB74D)
                        : resumeIndex == null
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : const Color(0xFFFF5D91),
                  ),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Video options',
            padding: EdgeInsets.zero,
            iconSize: 18,
            onSelected: (value) {
              if (value == 'play') onPlay();
              if (value == 'rebuild_all') onRebuild(null);
              if (value.startsWith('rebuild_step_')) {
                final step = int.tryParse(
                  value.replaceFirst('rebuild_step_', ''),
                );
                if (step != null) onRebuild(step);
              }
              if (value == 'log') onShowLog();
              if (value == 'remove') onRemove?.call();
            },
            itemBuilder: (_) => [
              if (!isProcessing && !isFailed)
                const PopupMenuItem(value: 'play', child: Text('Play')),
              if (!isProcessing) ...[
                const PopupMenuItem(
                  value: 'rebuild_all',
                  child: Text('Rebuild All'),
                ),
                for (var s = 1; s <= 6; s++)
                  PopupMenuItem(
                    value: 'rebuild_step_$s',
                    child: Text('Rebuild Step $s'),
                  ),
              ],
              const PopupMenuItem(value: 'log', child: Text('Log')),
              if (onRemove != null)
                const PopupMenuItem(
                  value: 'remove',
                  child: Text('Remove from library'),
                ),
            ],
          ),
        ],
      ),
    );
    return _CardFrame(
      onTap: onPlay,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: grid
            ? Column(
                children: [
                  Expanded(child: _Thumbnail(path, isProcessing: isProcessing)),
                  info,
                ],
              )
            : Row(
                children: [
                  SizedBox(
                    width: 180,
                    child: _Thumbnail(path, isProcessing: isProcessing),
                  ),
                  Expanded(child: info),
                ],
              ),
      ),
    );
  }
}

class _CardFrame extends StatelessWidget {
  const _CardFrame({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: dark
                  ? const [Color(0xFF713A48), Color(0xFF351B28)]
                  : const [Color(0xFFFFE0EA), Color(0xFFFFF5F8)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: const Color(0xFFD6547E)),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail(this.path, {this.isProcessing = false});
  final String path;
  final bool isProcessing;

  @override
  Widget build(BuildContext context) {
    final seed = path.hashCode.abs();
    final palettes = [
      const [Color(0xFFFF8290), Color(0xFFB81E62)],
      const [Color(0xFFFF6F91), Color(0xFF702A65)],
      const [Color(0xFFE855A0), Color(0xFF421C50)],
      const [Color(0xFFFF9A76), Color(0xFF9F2E63)],
    ];
    final audio = const [
      '.mp3',
      '.aac',
      '.wav',
    ].contains(p.extension(path).toLowerCase());
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: palettes[seed % palettes.length]),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _PatternPainter(seed)),
          Center(
            child: isProcessing
                ? const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    audio
                        ? Icons.graphic_eq_rounded
                        : Icons.play_circle_outline_rounded,
                    size: 32,
                    color: Colors.white.withValues(alpha: 0.88),
                  ),
          ),
        ],
      ),
    );
  }
}

class _PatternPainter extends CustomPainter {
  const _PatternPainter(this.seed);
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF351127).withValues(alpha: 0.34)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawCircle(
      Offset(size.width * (0.3 + (seed % 20) / 100), size.height * 0.5),
      size.shortestSide * 0.34,
      paint,
    );
    final path = Path()..moveTo(0, size.height * 0.72);
    path.cubicTo(
      size.width * 0.3,
      size.height * 0.25,
      size.width * 0.65,
      size.height,
      size.width,
      size.height * 0.48,
    );
    canvas.drawPath(path, paint..strokeWidth = 4);
  }

  @override
  bool shouldRepaint(_PatternPainter oldDelegate) => oldDelegate.seed != seed;
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.hasQuery, required this.onAddVideo});
  final bool hasQuery;
  final VoidCallback onAddVideo;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          hasQuery ? Icons.search_off_rounded : Icons.video_library_outlined,
          size: 68,
          color: const Color(0xFFFF6798),
        ),
        const SizedBox(height: 16),
        Text(
          hasQuery ? 'No matching videos or folders' : 'Your library is empty',
          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          hasQuery
              ? 'Try another search.'
              : 'Add a video, choose a folder, or drop media files here.',
        ),
        if (!hasQuery) ...[
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: onAddVideo,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add Video'),
          ),
        ],
      ],
    ),
  );
}

class LibraryDropOverlay extends StatelessWidget {
  const LibraryDropOverlay({super.key});

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: IgnorePointer(
      child: Container(
        margin: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: const Color(0xEE3B1427),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.camellia, width: 2.5),
        ),
        alignment: Alignment.center,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.video_library_rounded, size: 64),
            SizedBox(height: 14),
            Text(
              'Drop to add to your library',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    ),
  );
}