/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:json_annotation/json_annotation.dart';

part 'remote_control_info_model.g.dart';

@JsonSerializable()
class RemoteControlInfoModel {
  final bool enabled;
  final String? vapidPublicKey;
  final int? commandTtlSeconds;

  RemoteControlInfoModel({
    required this.enabled,
    required this.vapidPublicKey,
    required this.commandTtlSeconds,
  });

  factory RemoteControlInfoModel.fromJson(Map<String, dynamic> json) =>
      _$RemoteControlInfoModelFromJson(json);

  Map<String, dynamic> toJson() => _$RemoteControlInfoModelToJson(this);
}
