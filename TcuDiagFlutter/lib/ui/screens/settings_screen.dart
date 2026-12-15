import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/hex.dart';
import '../../services/did_catalog.dart';
import '../../services/routine_catalog.dart';
import '../../state/settings_controller.dart';
import '../../uds/security/key_algorithm_registry.dart';
import '../../uds/uds_constants.dart';
import '../widgets/op_helpers.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    final c = s.connection;
    final isDoip = c.transport == TransportKind.doip;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SectionHeader('Connection'),
        _NumberField(
          label: 'Port',
          value: c.port,
          onSaved: (v) => s.updateConnection(c.copyWith(port: v)),
        ),
        _NumberField(
          label: 'TCU logical address (hex)',
          value: c.targetAddress,
          hex: true,
          onSaved: (v) => s.updateConnection(c.copyWith(targetAddress: v)),
        ),
        if (isDoip) ...[
          _NumberField(
            label: 'DoIP tester address (hex)',
            value: c.doipTesterAddress,
            hex: true,
            onSaved: (v) => s.updateConnection(c.copyWith(doipTesterAddress: v)),
          ),
          _NumberField(
            label: 'DoIP protocol version (hex, 02 = 0x02 0xFD)',
            value: c.doipProtocolVersion,
            hex: true,
            onSaved: (v) => s.updateConnection(c.copyWith(doipProtocolVersion: v)),
          ),
        ] else
          _NumberField(
            label: 'HSFZ tester address (hex)',
            value: c.hsfzTesterAddress,
            hex: true,
            onSaved: (v) => s.updateConnection(c.copyWith(hsfzTesterAddress: v)),
          ),
        const SectionHeader('Timing (ms)'),
        _NumberField(
            label: 'Connect timeout',
            value: c.connectTimeoutMs,
            onSaved: (v) => s.updateConnection(c.copyWith(connectTimeoutMs: v))),
        _NumberField(
            label: 'P2 client timeout',
            value: c.p2Ms,
            onSaved: (v) => s.updateConnection(c.copyWith(p2Ms: v))),
        _NumberField(
            label: 'P2* (after 0x78 pending)',
            value: c.p2StarMs,
            onSaved: (v) => s.updateConnection(c.copyWith(p2StarMs: v))),
        _NumberField(
            label: 'TesterPresent interval',
            value: c.testerPresentMs,
            onSaved: (v) => s.updateConnection(c.copyWith(testerPresentMs: v))),
        _NumberField(
            label: 'Dashboard poll interval',
            value: c.pollIntervalMs,
            onSaved: (v) => s.updateConnection(c.copyWith(pollIntervalMs: v))),
        Text('Changes apply on the next connect.',
            style: Theme.of(context).textTheme.bodySmall),
        const SectionHeader('Security access key source'),
        SegmentedButton<KeySource>(
          segments: const [
            ButtonSegment(value: KeySource.manualEntry, label: Text('Manual entry')),
            ButtonSegment(
                value: KeySource.workshopAlgorithm, label: Text('Workshop algorithm')),
          ],
          selected: {s.keySource},
          onSelectionChanged: (v) => s.setKeySource(v.first),
        ),
        const SizedBox(height: 4),
        Text(
          'Workshop algorithm = WorkshopKeyAlgorithm in '
          'lib/uds/security/workshop_key_algorithm.dart',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        SectionHeader('Data identifiers (0x22)',
            trailing: TextButton(
              onPressed: () async {
                if (await confirmDialog(context,
                    title: 'Reset catalogs?',
                    message: 'Restore default DIDs, routines and remove init writes.',
                    confirm: 'Reset')) {
                  await s.resetCatalogs();
                }
              },
              child: const Text('Reset defaults'),
            )),
        for (final d in s.dids)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(d.name),
            subtitle: Text(
                '0x${Hex.word(d.did)} · ${d.format.name}'
                '${d.unit.isEmpty ? '' : ' · ${d.unit}'}',
                style: const TextStyle(fontFamily: 'monospace')),
            trailing: d.oemSpecific
                ? const Chip(label: Text('OEM'), visualDensity: VisualDensity.compact)
                : null,
            onTap: () => _editDid(context, s, d),
          ),
        const SectionHeader('Routines (0x31)'),
        for (final r in s.routines)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(r.name),
            subtitle: Text(
                'RID 0x${Hex.word(r.routineId)} · ${r.session.label}'
                '${r.securityLevel == null ? '' : ' · SA 0x${Hex.word(r.securityLevel!, 2)}'}'
                '${r.startOption.isEmpty ? '' : ' · opt ${Hex.encode(r.startOption)}'}',
                style: const TextStyle(fontFamily: 'monospace')),
            trailing: r.oemSpecific
                ? const Chip(label: Text('OEM'), visualDensity: VisualDensity.compact)
                : null,
            onTap: () => _editRoutine(context, s, r),
          ),
        SectionHeader('Init parameter writes (0x2E)',
            trailing: IconButton(
              icon: const Icon(Icons.add),
              onPressed: () => _addInitWrite(context, s),
            )),
        if (s.initWrites.isEmpty)
          Text('None. Executed in order by "Initialize TCU Parameters".',
              style: Theme.of(context).textTheme.bodySmall),
        for (var i = 0; i < s.initWrites.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s.initWrites[i].label.isEmpty
                ? 'DID 0x${Hex.word(s.initWrites[i].did)}'
                : s.initWrites[i].label),
            subtitle: Text(
                '2E ${Hex.encode(Hex.be16(s.initWrites[i].did))} ${Hex.encode(s.initWrites[i].data)}',
                style: const TextStyle(fontFamily: 'monospace')),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () {
                final list = List.of(s.initWrites)..removeAt(i);
                s.setInitWrites(list);
              },
            ),
          ),
        const SizedBox(height: 32),
      ],
    );
  }

  Future<void> _editDid(BuildContext context, SettingsController s, DidDefinition d) async {
    final did = TextEditingController(text: Hex.word(d.did));
    final off = TextEditingController(text: '${d.byteOffset}');
    final len = TextEditingController(text: '${d.byteLength}');
    final scale = TextEditingController(text: '${d.scale}');
    final offset = TextEditingController(text: '${d.offset}');
    final unit = TextEditingController(text: d.unit);
    var format = d.format;
    final result = await showDialog<DidDefinition>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(d.name),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _field(did, 'DID (hex)'),
                DropdownButtonFormField<DidFormat>(
                  initialValue: format,
                  decoration: const InputDecoration(labelText: 'Format'),
                  items: [
                    for (final f in DidFormat.values)
                      DropdownMenuItem(value: f, child: Text(f.name)),
                  ],
                  onChanged: (f) => setState(() => format = f ?? format),
                ),
                _field(off, 'Byte offset'),
                _field(len, 'Byte length (0 = rest)'),
                _field(scale, 'Scale'),
                _field(offset, 'Offset'),
                _field(unit, 'Unit'),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final v = Hex.parseInt(did.text);
                if (v == null || v > 0xFFFF) return;
                Navigator.pop(
                  ctx,
                  d.copyWith(
                    did: v,
                    format: format,
                    byteOffset: int.tryParse(off.text) ?? d.byteOffset,
                    byteLength: int.tryParse(len.text) ?? d.byteLength,
                    scale: double.tryParse(scale.text) ?? d.scale,
                    offset: double.tryParse(offset.text) ?? d.offset,
                    unit: unit.text,
                  ),
                );
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (result != null) await s.updateDid(result);
  }

  Future<void> _editRoutine(
      BuildContext context, SettingsController s, RoutineDefinition r) async {
    final rid = TextEditingController(text: Hex.word(r.routineId));
    final opt = TextEditingController(text: Hex.encode(r.startOption));
    final sec = TextEditingController(
        text: r.securityLevel == null ? '' : Hex.word(r.securityLevel!, 2));
    var session = r.session;
    var poll = r.pollResults;
    final result = await showDialog<RoutineDefinition>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(r.name),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _field(rid, 'Routine ID (hex)'),
                _field(opt, 'Start option record (hex)'),
                _field(sec, 'Security level (hex, empty = none)'),
                DropdownButtonFormField<DiagSession>(
                  initialValue: session,
                  decoration: const InputDecoration(labelText: 'Session'),
                  items: [
                    for (final x in DiagSession.values)
                      DropdownMenuItem(value: x, child: Text(x.label)),
                  ],
                  onChanged: (x) => setState(() => session = x ?? session),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Poll results (31 03)'),
                  value: poll,
                  onChanged: (v) => setState(() => poll = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final id = Hex.parseInt(rid.text);
                final option = Hex.tryDecode(opt.text);
                final level = sec.text.trim().isEmpty ? null : Hex.parseInt(sec.text);
                if (id == null || id > 0xFFFF || option == null) return;
                if (level != null && level.isEven) return;
                Navigator.pop(
                  ctx,
                  r.copyWith(
                    routineId: id,
                    startOption: option.toList(),
                    session: session,
                    securityLevel: level,
                    clearSecurity: level == null,
                    pollResults: poll,
                  ),
                );
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (result != null) await s.updateRoutine(result);
  }

  Future<void> _addInitWrite(BuildContext context, SettingsController s) async {
    final did = TextEditingController();
    final data = TextEditingController();
    final label = TextEditingController();
    final result = await showDialog<InitWrite>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add parameter write'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(label, 'Label'),
            _field(did, 'DID (hex)'),
            _field(data, 'Data (hex)'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final id = Hex.parseInt(did.text);
              final bytes = Hex.tryDecode(data.text);
              if (id == null || id > 0xFFFF || bytes == null || bytes.isEmpty) return;
              Navigator.pop(
                  ctx, InitWrite(did: id, data: bytes.toList(), label: label.text.trim()));
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (result != null) await s.setInitWrites([...s.initWrites, result]);
  }

  static Widget _field(TextEditingController c, String label) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextField(
          controller: c,
          decoration: InputDecoration(labelText: label, isDense: true),
          style: const TextStyle(fontFamily: 'monospace'),
        ),
      );
}

class _NumberField extends StatefulWidget {
  const _NumberField({
    required this.label,
    required this.value,
    required this.onSaved,
    this.hex = false,
  });

  final String label;
  final int value;
  final bool hex;
  final ValueChanged<int> onSaved;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final TextEditingController _c;
  String? _error;

  String _fmt(int v) => widget.hex ? Hex.word(v, v > 0xFF ? 4 : 2) : '$v';

  @override
  void initState() {
    super.initState();
    _c = TextEditingController(text: _fmt(widget.value));
  }

  @override
  void didUpdateWidget(_NumberField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _c.text = _fmt(widget.value);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _save() {
    final v = widget.hex ? Hex.parseInt(_c.text) : int.tryParse(_c.text.trim());
    if (v == null || v < 0) {
      setState(() => _error = 'Invalid value');
      return;
    }
    setState(() => _error = null);
    if (v != widget.value) widget.onSaved(v);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Focus(
          onFocusChange: (f) {
            if (!f) _save();
          },
          child: TextField(
            controller: _c,
            decoration: InputDecoration(
              labelText: widget.label,
              errorText: _error,
              isDense: true,
              border: const OutlineInputBorder(),
              prefixText: widget.hex ? '0x' : null,
            ),
            onSubmitted: (_) => _save(),
          ),
        ),
      );
}
