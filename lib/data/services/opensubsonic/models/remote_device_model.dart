/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/services/opensubsonic/models/datetime_converter.dart';
import 'package:json_annotation/json_annotation.dart';

part 'remote_device_model.g.dart';

@JsonSerializable()
class RemoteDeviceModel {
  final String id;
  final String name;
  @DateTimeConverter()
  final DateTime? lastSeen;
  final bool pushAvailable;

  RemoteDeviceModel({
    required this.id,
    required this.name,
    required this.lastSeen,
    required this.pushAvailable,
  });

  factory RemoteDeviceModel.fromJson(Map<String, dynamic> json) =>
      _$RemoteDeviceModelFromJson(json);

  Map<String, dynamic> toJson() => _$RemoteDeviceModelToJson(this);
}
