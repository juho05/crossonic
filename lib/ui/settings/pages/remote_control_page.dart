/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:auto_route/auto_route.dart';
import 'package:crossonic/data/repositories/remote/remote_control_repository.dart';
import 'package:crossonic/ui/common/buttons.dart';
import 'package:crossonic/ui/common/section_header.dart';
import 'package:crossonic/ui/common/toast.dart';
import 'package:crossonic/ui/settings/pages/remote_control_viewmodel.dart';
import 'package:crossonic/utils/exceptions.dart';
import 'package:crossonic/utils/format.dart';
import 'package:crossonic/utils/result.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

@RoutePage()
class RemoteControlPage extends StatefulWidget {
  const RemoteControlPage({super.key});

  @override
  State<RemoteControlPage> createState() => _RemoteControlPageState();
}

class _RemoteControlPageState extends State<RemoteControlPage> {
  static final Uri _ntfyUri = Uri.parse(
    "https://play.google.com/store/apps/details?id=io.heckel.ntfy",
  );

  late final RemoteControlViewModel _viewModel;
  late final AppLifecycleListener _lifecycleListener;
  final _nameController = TextEditingController();
  final _nameFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _viewModel = RemoteControlViewModel(
      remoteControl: context.read<RemoteControlRepository>(),
    );
    _nameController.text = _viewModel.deviceName;
    _viewModel.addListener(_onViewModelChanged);
    _lifecycleListener = AppLifecycleListener(onResume: _viewModel.refresh);
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _viewModel.removeListener(_onViewModelChanged);
    _viewModel.dispose();
    _nameController.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _onViewModelChanged() {
    if (!_nameFocus.hasFocus && _nameController.text != _viewModel.deviceName) {
      _nameController.text = _viewModel.deviceName;
    }
  }

  void _submitName() {
    _nameFocus.unfocus();
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      _nameController.text = _viewModel.deviceName;
      return;
    }
    _viewModel.setDeviceName(name);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Remote Control")),
      body: ListenableBuilder(
        listenable: _viewModel,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.all(8),
            children: [
              SwitchListTile(
                title: const Text("Allow remote control"),
                subtitle: const Text(
                  "Lets other Crossonic apps logged in to your account start playback on this device",
                ),
                value: _viewModel.enabled,
                onChanged: (value) => _viewModel.setEnabled(value),
              ),
              if (_viewModel.enabled) ..._buildEnabledContent(context),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _buildEnabledContent(BuildContext context) {
    final lastCommandAt = _viewModel.lastCommandAt;
    final ignoringBattery = _viewModel.ignoringBatteryOptimizations;
    return [
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: TextField(
          controller: _nameController,
          focusNode: _nameFocus,
          maxLength: RemoteControlRepository.maxDeviceNameLength,
          decoration: const InputDecoration(
            labelText: "Device name",
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => _submitName(),
          onTapOutside: (_) {
            if (_nameFocus.hasFocus) _submitName();
          },
        ),
      ),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: SectionHeader(text: "Push Distributor"),
      ),
      if (_viewModel.distributors.isEmpty)
        ListTile(
          leading: const Icon(Icons.warning_amber),
          title: const Text("No UnifiedPush distributor installed"),
          subtitle: const Text(
            "Remote control needs a UnifiedPush distributor like ntfy. Tap to get ntfy from Google Play.",
          ),
          onTap: () =>
              launchUrl(_ntfyUri, mode: LaunchMode.externalApplication),
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: DropdownMenu<String>(
            key: ValueKey(_viewModel.distributor),
            onSelected: (value) {
              if (value == null) return;
              _viewModel.selectDistributor(value);
            },
            expandedInsets: EdgeInsets.zero,
            initialSelection: _viewModel.distributor,
            requestFocusOnTap: false,
            enableSearch: false,
            label: const Text("Distributor"),
            dropdownMenuEntries: _viewModel.distributors
                .map(
                  (d) => DropdownMenuEntry(label: d.name, value: d.packageName),
                )
                .toList(),
          ),
        ),
      if (_viewModel.distributors.length > 1 && _viewModel.distributor == null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Button(
            onPressed: () => _viewModel.useDefaultDistributor(),
            darkTonal: true,
            child: const Text("Use default distributor"),
          ),
        ),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: SectionHeader(text: "Status"),
      ),
      ListTile(
        title: const Text("Registered on server"),
        trailing: Text(formatBoolToYesNo(_viewModel.registered)),
      ),
      ListTile(
        title: const Text("Push endpoint"),
        subtitle: Text(
          _viewModel.endpointHost == null
              ? "none"
              : "${_viewModel.endpointHost}${_viewModel.endpointTemporary ? " (temporary)" : ""}",
        ),
      ),
      ListTile(
        title: const Text("Last command"),
        subtitle: Text(
          lastCommandAt != null ? formatDateTime(lastCommandAt) : "never",
        ),
      ),
      if (_viewModel.lastError != null)
        ListTile(
          leading: const Icon(Icons.error_outline),
          title: const Text("Last error"),
          subtitle: Text(_viewModel.lastError!),
        ),
      ListTile(
        title: const Text("Battery optimization"),
        subtitle: Text(switch (ignoringBattery) {
          true => "Disabled, commands are received in the background",
          false =>
            "Enabled, commands may be delayed or lost. Tap to disable it for Crossonic.",
          null => "Unknown",
        }),
        trailing: ignoringBattery == false
            ? const Icon(Icons.warning_amber)
            : const Icon(Icons.arrow_forward_ios),
        onTap: () => _viewModel.changeBatteryOptimization(),
      ),
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: Button(
                onPressed: !_viewModel.testing ? () => _test(context) : null,
                darkTonal: true,
                child: Text(
                  _viewModel.testing ? "Testing..." : "Test connection",
                ),
              ),
            ),
            Expanded(
              child: Button(
                onPressed: () => _viewModel.reconnect(),
                outlined: true,
                child: const Text("Reconnect"),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Future<void> _test(BuildContext context) async {
    final result = await _viewModel.testConnection();
    if (!context.mounted) return;
    switch (result) {
      case Ok():
        Toast.show(
          context,
          "Round trip time: ${result.value.inMilliseconds} ms",
        );
      case Err():
        Toast.show(context, switch (result.error) {
          ConnectionException() => "Failed to contact server",
          final AppException e => "Test failed: ${e.message}",
          final e => "Test failed: $e",
        });
    }
  }
}
