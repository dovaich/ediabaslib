import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/hex.dart';
import '../../services/did_catalog.dart';
import '../../state/dashboard_controller.dart';
import '../../state/diag_controller.dart';
import '../../state/settings_controller.dart';
import '../../transport/diag_transport.dart';
import '../../uds/uds_constants.dart';
import '../widgets/op_helpers.dart';
import '../widgets/temp_gauge.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final dash = context.watch<DashboardController>();
    final diag = context.watch<DiagController>();
    final oil = dash.value(DidKeys.oilTemp);

    return RefreshIndicator(
      onRefresh: dash.refreshIdentification,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const _ConnectionCard(),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  TempGauge(value: oil.numeric),
                  if (oil.error != null)
                    Text(oil.error!,
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                        textAlign: TextAlign.center),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Live polling',
                          style: Theme.of(context).textTheme.labelLarge),
                      Switch(
                        value: dash.liveEnabled,
                        onChanged: dash.setLiveEnabled,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  icon: Icons.battery_charging_full,
                  label: 'Battery',
                  value: dash.value(DidKeys.batteryVoltage),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _MetricTile(
                  icon: Icons.settings_input_component,
                  label: 'Gear',
                  value: dash.value(DidKeys.gear),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                _InfoRow('VIN', dash.value(DidKeys.vin)),
                const Divider(height: 1),
                _InfoRow('TCU part number', dash.value(DidKeys.partNumber)),
                const Divider(height: 1),
                _InfoRow('Software version', dash.value(DidKeys.swVersion)),
                const Divider(height: 1),
                ListTile(
                  dense: true,
                  title: const Text('Session / security'),
                  trailing: Text(
                    '${diag.session.label}'
                    '${diag.unlockedLevel == null ? '' : ' · unlocked 0x${Hex.word(diag.unlockedLevel!, 2)}'}',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectionCard extends StatefulWidget {
  const _ConnectionCard();

  @override
  State<_ConnectionCard> createState() => _ConnectionCardState();
}

class _ConnectionCardState extends State<_ConnectionCard> {
  late final TextEditingController _host;

  @override
  void initState() {
    super.initState();
    _host = TextEditingController(
        text: context.read<SettingsController>().connection.host);
  }

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final settings = context.read<SettingsController>();
    final diag = context.read<DiagController>();
    final host = _host.text.trim();
    if (host != settings.connection.host) {
      await settings.updateConnection(settings.connection.copyWith(host: host));
    }
    if (!mounted) return;
    await runOp(context, diag.connect, success: 'Connected to ${diag.transportName}');
  }

  @override
  Widget build(BuildContext context) {
    final diag = context.watch<DiagController>();
    final settings = context.watch<SettingsController>();
    final c = settings.connection;
    final connected = diag.connectionState == TransportState.connected;
    final connecting = diag.connectionState == TransportState.connecting;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _host,
                    enabled: !connected && !connecting,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Gateway IP',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButton<TransportKind>(
                  value: c.transport,
                  onChanged: connected || connecting
                      ? null
                      : (k) {
                          if (k == null) return;
                          settings.updateConnection(
                              c.copyWith(transport: k, port: k.defaultPort));
                        },
                  items: [
                    for (final k in TransportKind.values)
                      DropdownMenuItem(value: k, child: Text(k.label)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Port ${c.port} · TCU 0x${Hex.word(c.targetAddress, c.transport == TransportKind.doip ? 4 : 2)}'
              ' · tester 0x${c.transport == TransportKind.doip ? Hex.word(c.doipTesterAddress) : Hex.word(c.hsfzTesterAddress, 2)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (diag.lastError != null && !connected) ...[
              const SizedBox(height: 8),
              Text(diag.lastError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: connected
                      ? OutlinedButton.icon(
                          onPressed: () => runOp(context, diag.disconnect),
                          icon: const Icon(Icons.link_off),
                          label: const Text('Disconnect'),
                        )
                      : FilledButton.icon(
                          onPressed: connecting ? null : _connect,
                          icon: const Icon(Icons.link),
                          label: Text(connecting ? 'Connecting…' : 'Connect'),
                        ),
                ),
                const SizedBox(width: 12),
                PopupMenuButton<DiagSession>(
                  enabled: connected,
                  tooltip: 'Diagnostic session',
                  onSelected: (s) => runOp(context, () => diag.setSession(s),
                      success: '${s.label} session active'),
                  itemBuilder: (_) => [
                    for (final s in DiagSession.values)
                      PopupMenuItem(value: s, child: Text('${s.label} (0x${Hex.word(s.value, 2)})')),
                  ],
                  child: Chip(
                    avatar: const Icon(Icons.tune, size: 18),
                    label: Text(diag.session.label),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final LiveValue value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, size: 18),
              const SizedBox(width: 6),
              Text(label, style: t.labelLarge),
            ]),
            const SizedBox(height: 8),
            Tooltip(
              message: value.error ?? '',
              child: Text(value.text,
                  style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);
  final String label;
  final LiveValue value;

  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        title: Text(label),
        subtitle: value.error == null ? null : Text(value.error!, maxLines: 1),
        trailing: SelectableText(value.text,
            style: const TextStyle(fontFamily: 'monospace')),
      );
}
