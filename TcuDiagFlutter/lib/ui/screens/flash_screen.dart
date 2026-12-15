import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/hex.dart';
import '../../services/firmware_matcher.dart';
import '../../services/flash_descriptor.dart';
import '../../services/svk_reader.dart';
import '../../state/flash_controller.dart';
import '../widgets/op_helpers.dart';

const _green = Color(0xFF3BB273);
const _mono = TextStyle(fontFamily: 'monospace');

class FlashScreen extends StatelessWidget {
  const FlashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FlashController>();
    final cs = Theme.of(context).colorScheme;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(padding: const EdgeInsets.all(16)),
          onPressed: fc.running || fc.scanning ? null : fc.scanEcuAndRepository,
          icon: fc.scanning
              ? const SizedBox(
                  width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.manage_search),
          label: const Text('Scan ECU & Auto-Select Files'),
        ),
        const SizedBox(height: 8),
        Card(
          child: ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(fc.folder ?? 'No repository folder selected'),
            subtitle: Text(fc.folder == null
                ? 'Pick the folder holding original/ and patched/'
                : '${fc.files.length} firmware file(s) found'),
            trailing: TextButton(
              onPressed: fc.running ? null : fc.pickFolder,
              child: Text(fc.folder == null ? 'Choose' : 'Change'),
            ),
          ),
        ),
        if (fc.scanError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(fc.scanError!, style: TextStyle(color: cs.error)),
          ),
        const SizedBox(height: 8),
        _CompatibilityCard(fc: fc),
        const SizedBox(height: 8),
        _ModeAndStart(fc: fc),
        if (fc.progress != null || fc.log.isNotEmpty) _ProgressCard(fc: fc),
        _RepositoryList(fc: fc),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _CompatibilityCard extends StatelessWidget {
  const _CompatibilityCard({required this.fc});
  final FlashController fc;

  @override
  Widget build(BuildContext context) {
    final svk = fc.svk;
    final m = fc.match;
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    Widget idRow(String label, SgbmId? id) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            SizedBox(width: 56, child: Text(label, style: t.labelLarge)),
            Expanded(
              child: SelectableText(id == null ? '-' : id.full, style: _mono),
            ),
          ]),
        );

    Widget fileRow(String label, FirmwareFile? f) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Text(label, style: t.labelLarge),
                const Spacer(),
                if (f != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                        color: _green, borderRadius: BorderRadius.circular(6)),
                    child: const Text('VERIFIED MATCH',
                        style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                  )
                else
                  Text('not found', style: TextStyle(color: cs.error)),
              ]),
              if (f != null)
                Text(
                  '${f.relativePath}\n${(f.size / 1024).toStringAsFixed(1)} KiB · CRC32 ${f.crcText}'
                  '${f.crcStatus == CrcStatus.verified ? ' ✓' : ' (no reference)'}'
                  '${f.descriptor != null ? ' · own .flash.json' : ''}',
                  style: _mono.copyWith(fontSize: 12),
                ),
            ],
          ),
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Compatibility', style: t.titleMedium),
            const SizedBox(height: 8),
            if (svk == null)
              const Text('ECU not identified yet')
            else ...[
              if (svk.vin != null) Text('VIN ${svk.vin}', style: _mono),
              idRow('HWEL', svk.hwel),
              idRow('BTLD', svk.btld),
              idRow('SWFL', svk.swfl),
              if (!svk.hasSvk) ...[
                Text('SVK unavailable: ${svk.svkError ?? ''}', style: TextStyle(color: cs.error)),
                if (svk.swVersionText != null) Text('SW (0xF189): ${svk.swVersionText}', style: _mono),
                if (svk.hwNumberText != null) Text('HW (0xF191): ${svk.hwNumberText}', style: _mono),
              ],
              if (fc.batteryVoltage != null)
                Text('Battery ${fc.batteryVoltage!.toStringAsFixed(2)} V',
                    style: TextStyle(
                        color: fc.batteryVoltage! < FlashController.minVoltage ? cs.error : null)),
            ],
            if (m != null) ...[
              const Divider(height: 24),
              fileRow('Service file', m.matchedPatchedFile),
              fileRow('Original file', m.matchedOriginalFile),
              for (final w in m.warnings)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('⚠ $w', style: t.bodySmall),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ModeAndStart extends StatelessWidget {
  const _ModeAndStart({required this.fc});
  final FlashController fc;

  Future<void> _start(BuildContext context) async {
    final m = fc.match!;
    final steps = [
      if (fc.mode != FlashMode.originalOnly) 'Flash service file ${m.matchedPatchedFile!.name}',
      if (fc.mode == FlashMode.serviceThenOriginal) 'Verify, ECU reset, wait',
      if (fc.mode != FlashMode.serviceOnly) 'Flash original ${m.matchedOriginalFile!.name}',
      'ECU reset 0x11 0x02',
    ];
    final ok = await confirmDialog(
      context,
      title: 'Start automatic flash?',
      message: '${steps.map((s) => '• $s').join('\n')}\n\n'
          'Ignition ON, engine OFF, charger connected, do not disconnect the '
          'adapter or close the app until the sequence finishes.',
      confirm: 'Flash',
      destructive: true,
    );
    if (ok) await fc.startFlash();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final reasons = fc.lockReasons;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<FlashMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: FlashMode.serviceThenOriginal, label: Text('2-step')),
                ButtonSegment(value: FlashMode.serviceOnly, label: Text('Service')),
                ButtonSegment(value: FlashMode.originalOnly, label: Text('Restore')),
              ],
              selected: {fc.mode},
              onSelectionChanged: fc.running ? null : (s) => fc.setMode(s.first),
            ),
            const SizedBox(height: 4),
            Text(fc.mode.label, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.all(16),
                backgroundColor: cs.error,
                foregroundColor: cs.onError,
              ),
              onPressed: fc.canStart ? () => _start(context) : null,
              icon: Icon(fc.canStart ? Icons.bolt : Icons.lock),
              label: const Text('Start Automatic Flash'),
            ),
            if (fc.running)
              TextButton(
                onPressed: fc.cancel,
                child: const Text('Cancel before next segment'),
              ),
            for (final r in reasons)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.block, size: 16, color: cs.error),
                    const SizedBox(width: 6),
                    Expanded(child: Text(r, style: TextStyle(color: cs.error))),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: fc.running ? null : () => _editProfile(context, fc),
              icon: const Icon(Icons.memory),
              label: Text(fc.profile.canFlash
                  ? 'Flash profile: ${fc.profile.segments.length} segment(s)'
                  : 'Flash profile: memory map not set'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.fc});
  final FlashController fc;

  @override
  Widget build(BuildContext context) {
    final p = fc.progress;
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: fc.ecuMayBeInBootloader ? cs.errorContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (p != null) ...[
              Text('Step ${p.step}/${p.totalSteps}: ${p.phase}'),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: fc.running ? p.fraction : 1),
              if (p.bytesTotal > 0)
                Text('${p.bytesDone} / ${p.bytesTotal} bytes', style: _mono.copyWith(fontSize: 12)),
            ],
            if (fc.lastResult != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(fc.lastResult!, style: Theme.of(context).textTheme.titleSmall),
              ),
            const SizedBox(height: 8),
            for (final l in fc.log)
              Text(l.text,
                  style: _mono.copyWith(fontSize: 12, color: l.error ? cs.error : null)),
          ],
        ),
      ),
    );
  }
}

class _RepositoryList extends StatelessWidget {
  const _RepositoryList({required this.fc});
  final FlashController fc;

  @override
  Widget build(BuildContext context) {
    if (fc.files.isEmpty) return const SizedBox.shrink();
    final m = fc.match;
    final cs = Theme.of(context).colorScheme;
    return ExpansionTile(
      title: Text('Repository (${fc.files.length} files)'),
      children: [
        for (final f in fc.files)
          ListTile(
            dense: true,
            leading: Icon(
              f == m?.matchedPatchedFile || f == m?.matchedOriginalFile
                  ? Icons.check_circle
                  : (f.intact ? Icons.description_outlined : Icons.error_outline),
              color: f == m?.matchedPatchedFile || f == m?.matchedOriginalFile
                  ? _green
                  : (f.intact ? null : cs.error),
            ),
            title: Text(f.relativePath, style: _mono.copyWith(fontSize: 12)),
            subtitle: Text(
              '${f.kind.name} · ${f.ids.map((i) => i.full).join(' ')} · CRC32 ${f.crcText}'
              '${m?.rejected[f] != null ? '\n✖ ${m!.rejected[f]}' : ''}',
              style: const TextStyle(fontSize: 11),
            ),
          ),
      ],
    );
  }
}

Future<void> _editProfile(BuildContext context, FlashController fc) async {
  final d = fc.profile;
  String seg(FlashSegment s) =>
      '0x${Hex.word(s.address, 8)}${s.fileOffset == 0 && s.length == 0 ? '' : ',${s.fileOffset},${s.length}'}';
  final segments = TextEditingController(text: d.segments.map(seg).join('\n'));
  final dfi = TextEditingController(text: Hex.word(d.dataFormatIdentifier, 2));
  final sec = TextEditingController(text: Hex.word(d.securityLevel, 2));
  final erase = TextEditingController(text: Hex.word(d.eraseRoutine));
  final check = TextEditingController(text: Hex.word(d.checkMemoryRoutine));
  final checkOpt = TextEditingController(text: Hex.encode(d.checkMemoryOption));
  final dep = TextEditingController(text: Hex.word(d.dependencyRoutine));
  final fpDid = TextEditingController(text: d.fingerprintDid == null ? '' : Hex.word(d.fingerprintDid!));
  final fpData = TextEditingController(text: Hex.encode(d.fingerprintData));
  var dtcComm = d.disableDtcAndComm;
  String? error;

  Widget field(TextEditingController c, String label, {int lines = 1}) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextField(
          controller: c,
          maxLines: lines,
          style: _mono,
          decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder()),
        ),
      );

  final result = await showDialog<FlashDescriptor>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('Flash profile'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Used for files without their own <file>.flash.json. Take the '
                'memory map and routine IDs from the TCU flash description.',
                style: TextStyle(fontSize: 12),
              ),
              field(segments, 'Segments: address[,fileOffset,length] per line', lines: 3),
              field(dfi, 'dataFormatIdentifier (hex)'),
              field(sec, 'Security level (hex, odd)'),
              field(erase, 'Erase routine (hex)'),
              field(check, 'Check memory routine (hex)'),
              field(checkOpt, 'Check memory option (hex)'),
              field(dep, 'Dependency check routine (hex)'),
              field(fpDid, 'Fingerprint DID (hex, empty = none)'),
              field(fpData, 'Fingerprint data (hex)'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('85 02 + 28 03 01 before programming'),
                value: dtcComm,
                onChanged: (v) => setState(() => dtcComm = v),
              ),
              if (error != null) Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              try {
                final segs = <FlashSegment>[];
                for (final line in segments.text.split('\n')) {
                  final t = line.trim();
                  if (t.isEmpty) continue;
                  final parts = t.split(',').map((e) => e.trim()).toList();
                  final addr = Hex.parseInt(parts[0]);
                  if (addr == null) throw FormatException('bad address "${parts[0]}"');
                  segs.add(FlashSegment(
                    address: addr,
                    fileOffset: parts.length > 1 ? int.parse(parts[1]) : 0,
                    length: parts.length > 2 ? int.parse(parts[2]) : 0,
                  ));
                }
                int hex(TextEditingController c, String what) =>
                    Hex.parseInt(c.text) ?? (throw FormatException('bad $what'));
                final level = hex(sec, 'security level');
                if (level.isEven) throw const FormatException('security level must be odd');
                final fp = fpDid.text.trim().isEmpty ? null : hex(fpDid, 'fingerprint DID');
                Navigator.pop(
                  ctx,
                  d.copyWith(
                    segments: segs,
                    dataFormatIdentifier: hex(dfi, 'dataFormatIdentifier'),
                    securityLevel: level,
                    eraseRoutine: hex(erase, 'erase routine'),
                    checkMemoryRoutine: hex(check, 'check routine'),
                    checkMemoryOption: Hex.decode(checkOpt.text).toList(),
                    dependencyRoutine: hex(dep, 'dependency routine'),
                    fingerprintDid: fp,
                    clearFingerprint: fp == null,
                    fingerprintData: Hex.decode(fpData.text).toList(),
                    disableDtcAndComm: dtcComm,
                  ),
                );
              } on FormatException catch (e) {
                setState(() => error = e.message);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (result != null) await fc.setProfile(result);
}
