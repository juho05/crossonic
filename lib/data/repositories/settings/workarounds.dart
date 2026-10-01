/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/repositories/keyvalue/key_value_repository.dart';
import 'package:crossonic/data/repositories/logger/log.dart';
import 'package:material_ui/material_ui.dart';

class WorkaroundSettings extends ChangeNotifier {
  final KeyValueRepository _repo;

  static const String _stopIsPauseKey = "workarounds.stop_is_pause";
  bool _stopIsPause = false;
  bool get stopIsPause => _stopIsPause;

  static const String _remoteMutedPlaybackKey =
      "workarounds.remote_muted_playback";
  bool _remoteMutedPlayback = false;
  bool get remoteMutedPlayback => _remoteMutedPlayback;

  bool get anyEnabled => _stopIsPause || _remoteMutedPlayback;

  WorkaroundSettings({required KeyValueRepository keyValueRepository})
    : _repo = keyValueRepository;

  Future<void> load() async {
    Log.trace("loading workaround settings");
    _stopIsPause = await _repo.loadBool(_stopIsPauseKey) ?? false;
    _remoteMutedPlayback =
        await _repo.loadBool(_remoteMutedPlaybackKey) ?? false;
    notifyListeners();
  }

  void reset() {
    Log.debug("resetting workaround settings");
    _stopIsPause = false;
    _remoteMutedPlayback = false;
    notifyListeners();
    _repo.remove(_stopIsPauseKey);
    _repo.remove(_remoteMutedPlaybackKey);
  }

  set remoteMutedPlayback(bool remoteMutedPlayback) {
    if (remoteMutedPlayback == _remoteMutedPlayback) return;
    Log.debug("remote muted playback: $remoteMutedPlayback");
    _remoteMutedPlayback = remoteMutedPlayback;
    notifyListeners();
    if (remoteMutedPlayback) {
      _repo.store(_remoteMutedPlaybackKey, true);
    } else {
      _repo.remove(_remoteMutedPlaybackKey);
    }
  }

  set stopIsPause(bool stopIsPause) {
    if (stopIsPause == _stopIsPause) return;
    Log.debug("stop is pause: $stopIsPause");
    _stopIsPause = stopIsPause;
    notifyListeners();
    if (stopIsPause) {
      _repo.store(_stopIsPauseKey, true);
    } else {
      _repo.remove(_stopIsPauseKey);
    }
  }
}
