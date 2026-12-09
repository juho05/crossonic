/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/repositories/audio/playback_manager.dart';
import 'package:crossonic/data/services/opensubsonic/models/queue_sync_model.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class QueueResumeBanner extends StatefulWidget {
  const QueueResumeBanner({super.key});

  @override
  State<QueueResumeBanner> createState() => _QueueResumeBannerState();
}

class _QueueResumeBannerState extends State<QueueResumeBanner> {
  late final PlaybackManager _playback;
  QueueSyncModel? _queue;
  bool _loading = true;
  bool _starting = false;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _playback = context.read<PlaybackManager>();
    _loadLatestQueue();
  }

  Future<void> _loadLatestQueue() async {
    final queue = await _playback.queue.getLatestRemoteQueue();
    if (!mounted) return;
    setState(() {
      _queue = queue;
      _loading = false;
    });
  }

  Future<void> _continueListening() async {
    final queue = _queue;
    if (queue == null || _starting) return;

    setState(() => _starting = true);
    try {
      await _playback.resumeQueue(queue.id);
      if (!mounted) return;
      setState(() => _queue = null);
    } catch (e) {
      if (!mounted) return;
      setState(() => _starting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Couldn't restore this queue: $e")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final queue = _queue;
    if (_loading || _dismissed || queue == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    final currentSong = queue.songs[queue.currentIndex];
    final artist = currentSong.displayArtist ?? currentSong.artist;
    final details = <String>[
      if (artist != null && artist.isNotEmpty) artist,
      "Track ${queue.currentIndex + 1} of ${queue.trackCount}",
    ].join(" · ");
    final colors = Theme.of(context).colorScheme;

    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Card(
          color: colors.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.history, color: colors.onSecondaryContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Continue listening",
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: colors.onSecondaryContainer),
                      ),
                    ),
                    IconButton(
                      tooltip: "Dismiss",
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _dismissed = true),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  queue.name,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: colors.onSecondaryContainer,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  currentSong.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colors.onSecondaryContainer,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSecondaryContainer,
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.icon(
                    onPressed: _starting ? null : _continueListening,
                    icon: _starting
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.play_arrow),
                    label: Text(
                      _starting ? "Loading…" : "Continue listening",
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
