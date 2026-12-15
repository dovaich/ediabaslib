import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tcu_diag/services/routine_catalog.dart';
import 'package:tcu_diag/state/diag_controller.dart';
import 'package:tcu_diag/state/settings_controller.dart';
import 'package:tcu_diag/transport/frame_logger.dart';

import '../tool/tcu_simulator.dart';

void main() {
  test('maintenance flows against simulator (manual key entry)', () async {
    final sim = TcuSimulator();
    await sim.start();
    addTearDown(sim.stop);

    SharedPreferences.setMockInitialValues({});
    final settings = SettingsController(await SharedPreferences.getInstance());
    await settings.updateConnection(settings.connection
        .copyWith(host: '127.0.0.1', port: sim.doipPort, transport: TransportKind.doip));
    await settings.setInitWrites([const InitWrite(did: 0x4820, data: [0xAA, 0xBB])]);

    final diag = DiagController(settings: settings, logger: FrameLogger());
    diag.keyPromptHandler = (seed) async => [for (final b in seed) b ^ 0xA5];
    await diag.connect();
    expect(diag.isConnected, isTrue);

    final steps = <String>[];
    void log(String m, {bool error = false}) => steps.add(m);

    final status = await diag.readTcuStatus(log);
    expect(status['VIN'], 'WBA0SIMULATOR0001');
    expect(status['Control module voltage'], '12.700 V');
    expect(status['Stored DTCs'], '1');

    final result = await diag.runRoutine(
        settings.routine(RoutineKeys.adaptationReset), log);
    expect(result.first, 0x02);

    await diag.initializeTcuParameters(log);
    expect(steps, contains('Verified'));
    expect(steps.last, 'Initialization complete');
    await diag.disconnect();
  });
}
