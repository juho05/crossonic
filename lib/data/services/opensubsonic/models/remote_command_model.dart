/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/services/opensubsonic/models/datetime_converter.dart';
import 'package:json_annotation/json_annotation.dart';

part 'remote_command_model.g.dart';

@JsonSerializable()
class RemoteCommandModel {
  final String id;
  final String? device;
  final String action;
  final String? target;
  final int? index;
  final String? songId;
  final String? status;
  final String? error;
  @DateTimeConverter()
  final DateTime? created;
  @DateTimeConverter()
  final DateTime? expires;
  @DateTimeConverter()
  final DateTime? updated;

  RemoteCommandModel({
    required this.id,
    required this.device,
    required this.action,
    required this.target,
    required this.index,
    required this.songId,
    required this.status,
    required this.error,
    required this.created,
    required this.expires,
    required this.updated,
  });

  factory RemoteCommandModel.fromJson(Map<String, dynamic> json) =>
      _$RemoteCommandModelFromJson(json);

  Map<String, dynamic> toJson() => _$RemoteCommandModelToJson(this);
}

@JsonSerializable()
class RemoteCommandsModel {
  @JsonKey(defaultValue: [])
  final List<RemoteCommandModel> command;

  RemoteCommandsModel({required this.command});

  factory RemoteCommandsModel.fromJson(Map<String, dynamic> json) =>
      _$RemoteCommandsModelFromJson(json);

  Map<String, dynamic> toJson() => _$RemoteCommandsModelToJson(this);
}
