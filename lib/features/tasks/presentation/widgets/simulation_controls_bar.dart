import 'package:flutter/material.dart';
import 'package:flutter_offline_first_starter/core/network/fake_api_client.dart';
import 'package:flutter_offline_first_starter/core/network/network_info.dart';
import 'package:flutter_offline_first_starter/shared/providers/core_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Developer simulation bar allowing reviewers to toggle offline and error modes
/// directly in the running demonstration application.
class SimulationControlsBar extends ConsumerStatefulWidget {
  const SimulationControlsBar({super.key});

  @override
  ConsumerState<SimulationControlsBar> createState() =>
      _SimulationControlsBarState();
}

class _SimulationControlsBarState extends ConsumerState<SimulationControlsBar> {
  bool _isOffline = false;
  bool _simulateServerError = false;
  bool _simulateConflict = false;
  bool _simulateTimeout = false;

  void _applySimulationSettings() {
    final client = ref.read(remoteApiClientProvider);
    if (client is FakeRemoteApiClient) {
      client.isOffline = _isOffline;
      client.simulateServerError = _simulateServerError;
      client.simulateConflict = _simulateConflict;
      client.simulateTimeout = _simulateTimeout;
    }

    final monitor = ref.read(connectivityMonitorProvider);
    if (monitor is FakeConnectivityMonitor) {
      monitor.setConnected(!_isOffline);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ExpansionTile(
      leading: Icon(
        _isOffline ? Icons.wifi_off_rounded : Icons.wifi_rounded,
        color: _isOffline ? Colors.red : Colors.green,
      ),
      title: Row(
        children: [
          const Text(
            'Network Simulation Controls',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: _isOffline
                  ? Colors.red.withAlpha(40)
                  : Colors.green.withAlpha(40),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _isOffline ? 'OFFLINE' : 'ONLINE',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: _isOffline ? Colors.red : Colors.green,
              ),
            ),
          ),
        ],
      ),
      subtitle: Text(
        'Simulate network loss, timeouts, conflicts, or 500 errors',
        style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilterChip(
                label: const Text('Simulate Offline'),
                selected: _isOffline,
                selectedColor: Colors.red.withAlpha(50),
                onSelected: (selected) {
                  setState(() => _isOffline = selected);
                  _applySimulationSettings();
                },
              ),
              FilterChip(
                label: const Text('Simulate 500 Server Error'),
                selected: _simulateServerError,
                selectedColor: Colors.deepOrange.withAlpha(50),
                onSelected: (selected) {
                  setState(() => _simulateServerError = selected);
                  _applySimulationSettings();
                },
              ),
              FilterChip(
                label: const Text('Simulate 409 Conflict'),
                selected: _simulateConflict,
                selectedColor: Colors.amber.withAlpha(50),
                onSelected: (selected) {
                  setState(() => _simulateConflict = selected);
                  _applySimulationSettings();
                },
              ),
              FilterChip(
                label: const Text('Simulate Timeout'),
                selected: _simulateTimeout,
                selectedColor: Colors.purple.withAlpha(50),
                onSelected: (selected) {
                  setState(() => _simulateTimeout = selected);
                  _applySimulationSettings();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}
