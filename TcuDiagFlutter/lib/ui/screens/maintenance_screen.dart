import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/hex.dart';
import '../../services/routine_catalog.dart';
import '../../state/diag_controller.dart';
import '../../state/settings_controller.dart';
import '../../uds/uds_constants.dart';
import '../widgets/op_helpers.dart';

class _Step {
  _Step(this.text, this.error) : time = DateTime.now();
  final String text;
  final bool error;
  final DateTime time;
}

class MaintenanceScreen extends StatefulWidget {
  const MaintenanceScreen({super.key});

  @override
  State<MaintenanceScreen> createState() => _MaintenanceScreenState();
}

class _MaintenanceScreenState extends State<MaintenanceScreen> {
  final List<_Step> _steps = [];
  String? _running;

  void _log(String msg, {bool error = false}) {
    if (!mounted) return;
    setState(() => _steps.add(_Step(msg, error)));
  }

  Future<void> _run(String title, Future<void> Function() body) async {
    setState(() {
      _running = title;
      _steps
        ..clear()
        ..add(_Step('▶ $title', false));
    });
    try {
      await body();
      _log('✔ $title finished');
    } catch (e) {
      _log('✖ $e', error: true);
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  Future<void> _resetAdaptations() async {
    final diag = context.read<DiagController>();
    final r = context.read<SettingsController>().routine(RoutineKeys.adaptationReset);
    final ok = await confirmDialog(context,
        title: 'Reset transmission adaptations?',
        message: '${r.description}\n\nRoutine 0x${Hex.word(r.routineId)}, '
            '${r.session.label} session'
            '${r.securityLevel == null ? '' : ', security level 0x${Hex.word(r.securityLevel!, 2)}'}.',
        confirm: 'Reset',
        destructive: true);
    if (!ok) return;
    await _run(r.name, () async {
      await diag.runRoutine(r, _log);
    });
  }

  Future<void> _readStatus() async {
    final diag = context.read<DiagController>();
    await _run('Read TCU status', () async {
      await diag.readTcuStatus(_log);
    });
  }

  Future<void> _initParams() async {
    final diag = context.read<DiagController>();
    final settings = context.read<SettingsController>();
    final r = settings.routine(RoutineKeys.nvramInit);
    final ok = await confirmDialog(context,
        title: 'Initialize TCU parameters?',
        message: 'Runs ${r.name} (0x${Hex.word(r.routineId)}), then '
            '${settings.initWrites.length} configured WriteDataByIdentifier '
            'record(s), then ECU reset (key off/on).\n\n'
            'Ignition on, engine off, battery charger connected.',
        confirm: 'Initialize',
        destructive: true);
    if (!ok) return;
    await _run('Initialize TCU parameters', () => diag.initializeTcuParameters(_log));
  }

  Future<void> _routine(RoutineDefinition r, RoutineControlType type) async {
    final diag = context.read<DiagController>();
    if (type == RoutineControlType.start) {
      final ok = await confirmDialog(context,
          title: 'Start ${r.name}?', message: r.description, confirm: 'Start');
      if (!ok) return;
      await _run(r.name, () async {
        await diag.runRoutine(r, _log);
      });
      return;
    }
    await _run('${type.label} ${r.name}', () async {
      final st = await diag.routineControl(type, r.routineId, const []);
      _log('Status record: ${st.isEmpty ? '(none)' : Hex.encode(st)}');
    });
  }

  Future<void> _unlock(int level) async {
    final diag = context.read<DiagController>();
    await _run('SecurityAccess 0x${Hex.word(level, 2)}', () => diag.unlock(level));
  }

  Future<void> _reset(ResetType t) async {
    final diag = context.read<DiagController>();
    final ok = await confirmDialog(context,
        title: '${t.label}?',
        message: 'The TCU will restart and drop to the default session.',
        confirm: 'Reset',
        destructive: true);
    if (!ok) return;
    await _run('ECUReset ${t.label}', () async {
      await diag.ecuReset(t);
    });
  }

  @override
  Widget build(BuildContext context) {
    final diag = context.watch<DiagController>();
    final settings = context.watch<SettingsController>();
    final enabled = diag.isConnected && _running == null;
    final cs = Theme.of(context).colorScheme;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!diag.isConnected)
          Card(
            color: cs.secondaryContainer,
            child: const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Connect to the vehicle on the Dashboard first.'),
            ),
          ),
        const SectionHeader('Workshop actions'),
        _ActionButton(
          icon: Icons.restart_alt,
          title: 'Reset Transmission Adaptations',
          subtitle: 'RoutineControl 0x${Hex.word(settings.routine(RoutineKeys.adaptationReset).routineId)}',
          onPressed: enabled ? _resetAdaptations : null,
        ),
        _ActionButton(
          icon: Icons.fact_check_outlined,
          title: 'Read TCU Status',
          subtitle: 'Identification, live values, DTC count',
          onPressed: enabled ? _readStatus : null,
        ),
        _ActionButton(
          icon: Icons.memory,
          title: 'Initialize TCU Parameters',
          subtitle: 'NVRAM init + ${settings.initWrites.length} parameter write(s) + reset',
          onPressed: enabled ? _initParams : null,
        ),
        if (_steps.isNotEmpty) ...[
          const SectionHeader('Progress'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_running != null) const LinearProgressIndicator(),
                  for (final s in _steps)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        s.text,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          color: s.error ? cs.error : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        const SectionHeader('Routines (0x31)'),
        for (final r in settings.routines)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(r.name, style: Theme.of(context).textTheme.titleMedium),
                      ),
                      Text('RID 0x${Hex.word(r.routineId)}',
                          style: const TextStyle(fontFamily: 'monospace')),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(r.description, style: Theme.of(context).textTheme.bodySmall),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final t in RoutineControlType.values)
                        TextButton(
                          onPressed: enabled ? () => _routine(r, t) : null,
                          child: Text(t.label),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SectionHeader('Security access (0x27)'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final level in const [0x01, 0x03, 0x11])
              OutlinedButton.icon(
                onPressed: enabled ? () => _unlock(level) : null,
                icon: Icon(diag.unlockedLevel == level ? Icons.lock_open : Icons.lock),
                label: Text('Level 0x${Hex.word(level, 2)}'),
              ),
          ],
        ),
        const SectionHeader('ECU reset (0x11)'),
        Wrap(
          spacing: 8,
          children: [
            for (final t in const [ResetType.hardReset, ResetType.keyOffOnReset])
              OutlinedButton(
                onPressed: enabled ? () => _reset(t) : null,
                child: Text('${t.label} (0x${Hex.word(t.value, 2)})'),
              ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.all(16),
          alignment: Alignment.centerLeft,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onPressed: onPressed,
        child: Row(
          children: [
            Icon(icon, size: 28),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}
