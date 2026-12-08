/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/services/opensubsonic/models/child_model.dart';

class QueueSyncModel {
  final String id;
  final String name;
  final int trackCount;
  final int currentIndex;
  final bool loop;
  final int revision;
  final DateTime updated;
  final List<ChildModel> songs;

  const QueueSyncModel({
    required this.id,
    required this.name,
    required this.trackCount,
    required this.currentIndex,
    required this.loop,
    required this.revision,
    required this.updated,
    this.songs = const [],
  });

  factory QueueSyncModel.fromJson(Map<String, dynamic> json) {
    final rawSongs = json['song'] as List<dynamic>? ?? const [];
    final parsedSongs = rawSongs
        .map((song) => ChildModel.fromJson(song as Map<String, dynamic>))
        .toList(growable: false);
    return QueueSyncModel(
      id: json['id'] as String,
      name: json['name'] as String,
      trackCount: (json['trackCount'] as num?)?.toInt() ?? parsedSongs.length,
      currentIndex: (json['currentIndex'] as num?)?.toInt() ?? -1,
      loop: json['loop'] as bool? ?? false,
      revision: (json['revision'] as num?)?.toInt() ?? 0,
      updated: DateTime.tryParse(json['updated'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      songs: parsedSongs,
    );
  }
}

class QueueSyncListModel {
  final List<QueueSyncModel> queues;

  const QueueSyncListModel({required this.queues});

  factory QueueSyncListModel.fromJson(Map<String, dynamic> json) {
    final rawQueues = json['queue'] as List<dynamic>? ?? const [];
    return QueueSyncListModel(
      queues: rawQueues
          .map((queue) => QueueSyncModel.fromJson(
                queue as Map<String, dynamic>,
              ))
          .toList(growable: false),
    );
  }
}
