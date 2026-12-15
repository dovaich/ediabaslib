import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/hex.dart';
import '../../state/diag_controller.dart';
import '../../uds/uds_constants.dart';
import '../../uds/uds_response.dart';
import '../widgets/op_helpers.dart';

class _TermLine {
  _TermLine(this.request, {this.response, this.error});
  final List<int> request;
  final UdsResponse? response;
  final String? error;
}

/// Manual UDS command sender with response parsing.
class TerminalScreen extends StatefulWidget {
  const TerminalScreen({super.key});

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  final _input = TextEditingController();
  final _didCtrl = TextEditingController(text: 'F190');
  final _ridCtrl = TextEditingController(text: '0F01');
  final _dataCtrl = TextEditingController();
  final List<_TermLine> _lines = [];
  final List<String> _history = [];
  String? _inputError;

  static const _presets = <String, String>{
    'Default session': '10 01',
    'Extended session': '10 03',
    'Programming session': '10 02',
    'Tester present': '3E 00',
    'Read VIN': '22 F1 90',
    'Read SW version': '22 F1 89',
    'Read HW number': '22 F1 91',
    'Active session': '22 F1 86',
    'Seed 0x01': '27 01',
    'Seed 0x11': '27 11',
    'DTC count': '19 01 09',
    'DTC list': '19 02 09',
    'Hard reset': '11 01',
    'Key off/on reset': '11 02',
  };

  @override
  void dispose() {
    _input.dispose();
    _didCtrl.dispose();
    _ridCtrl.dispose();
    _dataCtrl.dispose();
    super.dispose();
  }

  Future<void> _send(List<int> req) async {
    final diag = context.read<DiagController>();
    final line = _TermLine(req);
    setState(() => _lines.insert(0, line));
    try {
      final rsp = await diag.sendRaw(req);
      setState(() => _lines[_lines.indexOf(line)] = _TermLine(req, response: rsp));
    } catch (e) {
      setState(() => _lines[_lines.indexOf(line)] = _TermLine(req, error: '$e'));
    }
  }

  void _sendInput() {
    final bytes = Hex.tryDecode(_input.text);
    if (bytes == null || bytes.isEmpty) {
      setState(() => _inputError = 'Enter hex bytes, e.g. 22 F1 90');
      return;
    }
    setState(() {
      _inputError = null;
      _history.remove(_input.text.trim());
      _history.insert(0, _input.text.trim());
    });
    _send(bytes);
  }

  List<int>? _word(TextEditingController c) {
    final v = Hex.parseInt(c.text);
    if (v == null || v < 0 || v > 0xFFFF) return null;
    return [(v >> 8) & 0xFF, v & 0xFF];
  }

  void _build(List<int> prefix, TextEditingController idCtrl, {bool withData = false}) {
    final id = _word(idCtrl);
    final data = withData ? Hex.tryDecode(_dataCtrl.text) : const <int>[];
    if (id == null || data == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invalid identifier or data hex')));
      return;
    }
    final req = [...prefix, ...id, ...data];
    _input.text = Hex.encode(req);
  }

  Future<void> _writeWithConfirm() async {
    _build([Sid.writeDataByIdentifier], _didCtrl, withData: true);
    final req = Hex.tryDecode(_input.text);
    if (req == null || req.length < 4) return;
    final ok = await confirmDialog(context,
        title: 'WriteDataByIdentifier',
        message: 'Send ${Hex.encode(req)} to the TCU?\n\n'
            'Writing parameters changes the TCU configuration.',
        confirm: 'Write',
        destructive: true);
    if (ok) _send(req);
  }

  @override
  Widget build(BuildContext context) {
    final diag = context.watch<DiagController>();
    final enabled = diag.isConnected;
    const mono = TextStyle(fontFamily: 'monospace');

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  style: mono,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: 'UDS request (hex)',
                    hintText: '22 F1 90',
                    errorText: _inputError,
                    border: const OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: _history.isEmpty
                        ? null
                        : PopupMenuButton<String>(
                            icon: const Icon(Icons.history),
                            onSelected: (v) => _input.text = v,
                            itemBuilder: (_) => [
                              for (final h in _history.take(20))
                                PopupMenuItem(value: h, child: Text(h, style: mono)),
                            ],
                          ),
                  ),
                  onSubmitted: enabled ? (_) => _sendInput() : null,
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: enabled && !diag.busy ? _sendInput : null,
                child: const Icon(Icons.send),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: [
              for (final e in _presets.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    label: Text(e.key),
                    onPressed: () => _input.text = e.value,
                  ),
                ),
            ],
          ),
        ),
        ExpansionTile(
          title: const Text('Builder: DID / Routine'),
          dense: true,
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _didCtrl,
                    style: mono,
                    decoration: const InputDecoration(
                        labelText: 'DID', isDense: true, border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _ridCtrl,
                    style: mono,
                    decoration: const InputDecoration(
                        labelText: 'Routine ID', isDense: true, border: OutlineInputBorder()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _dataCtrl,
              style: mono,
              decoration: const InputDecoration(
                  labelText: 'Data / option record (hex)',
                  isDense: true,
                  border: OutlineInputBorder()),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                    onPressed: () => _build([Sid.readDataByIdentifier], _didCtrl),
                    child: const Text('22 Read')),
                TextButton(
                    onPressed: enabled ? _writeWithConfirm : null,
                    child: const Text('2E Write…')),
                TextButton(
                    onPressed: () => _build([Sid.routineControl, 0x01], _ridCtrl, withData: true),
                    child: const Text('31 01 Start')),
                TextButton(
                    onPressed: () => _build([Sid.routineControl, 0x02], _ridCtrl),
                    child: const Text('31 02 Stop')),
                TextButton(
                    onPressed: () => _build([Sid.routineControl, 0x03], _ridCtrl),
                    child: const Text('31 03 Results')),
              ],
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: _lines.isEmpty
              ? Center(
                  child: Text(enabled ? 'No requests yet' : 'Not connected',
                      style: Theme.of(context).textTheme.bodyMedium))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _lines.length,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (_, i) => _TermLineView(_lines[i]),
                ),
        ),
      ],
    );
  }
}

class _TermLineView extends StatelessWidget {
  const _TermLineView(this.line);
  final _TermLine line;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 13);
    final rsp = line.response;
    final children = <Widget>[
      SelectableText('> ${Hex.encode(line.request)}   ${Sid.name(line.request[0])}',
          style: mono.copyWith(color: const Color(0xFF4C8DF6))),
    ];
    if (rsp == null && line.error == null) {
      children.add(const Padding(
        padding: EdgeInsets.only(top: 4),
        child: LinearProgressIndicator(),
      ));
    } else if (line.error != null) {
      children.add(SelectableText('! ${line.error}', style: mono.copyWith(color: cs.error)));
    } else {
      final color = rsp!.isPositive ? const Color(0xFF3BB273) : cs.error;
      children.add(SelectableText('< ${Hex.encode(rsp.raw)}', style: mono.copyWith(color: color)));
      children.add(Text(rsp.describe(), style: mono.copyWith(color: color, fontSize: 11)));
      if (rsp.pendingCount > 0) {
        children.add(Text('(${rsp.pendingCount}× responsePending)',
            style: mono.copyWith(fontSize: 11)));
      }
      final parsed = _parse(rsp);
      if (parsed != null) {
        children.add(SelectableText(parsed, style: mono.copyWith(fontSize: 11)));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  String? _parse(UdsResponse r) {
    if (!r.isPositive) return null;
    final d = r.data;
    switch (r.requestSid) {
      case Sid.readDataByIdentifier:
        if (d.length < 2) return null;
        final payload = d.sublist(2);
        return 'DID ${Hex.word(Hex.u16(d, 0))} [${payload.length} B]  '
            'ASCII "${Hex.ascii(payload)}"'
            '${payload.length <= 4 && payload.isNotEmpty ? '  uint=${payload.fold<int>(0, (a, b) => (a << 8) | b)}' : ''}';
      case Sid.securityAccess:
        if (d.isEmpty) return null;
        return d[0].isOdd
            ? 'Seed (level 0x${Hex.word(d[0], 2)}): ${Hex.encode(d.sublist(1))}'
            : 'Key accepted for level 0x${Hex.word(d[0] - 1, 2)}';
      case Sid.routineControl:
        if (d.length < 3) return null;
        return 'Routine ${Hex.word(Hex.u16(d, 1))} type ${Hex.word(d[0], 2)} '
            'status: ${d.length > 3 ? Hex.encode(d.sublist(3)) : '(none)'}';
      case Sid.diagnosticSessionControl:
        if (d.length < 5) return null;
        return 'Session ${Hex.word(d[0], 2)}  P2=${Hex.u16(d, 1)} ms  '
            'P2*=${Hex.u16(d, 3) * 10} ms';
      case Sid.readDtcInformation:
        if (d.isNotEmpty && d[0] == 0x01 && d.length >= 5) {
          return 'DTC count: ${Hex.u16(d, 3)}';
        }
        if (d.isNotEmpty && d[0] == 0x02) {
          final sb = StringBuffer();
          for (var i = 2; i + 3 < d.length; i += 4) {
            sb.writeln('DTC ${Hex.encode(d.sublist(i, i + 3), separator: '')} '
                'status ${Hex.word(d[i + 3], 2)}');
          }
          return sb.isEmpty ? 'No DTCs' : sb.toString().trimRight();
        }
        return null;
      default:
        return null;
    }
  }
}
