import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/diag_controller.dart';
import 'screens/dashboard_screen.dart';
import 'screens/flash_screen.dart';
import 'screens/log_screen.dart';
import 'screens/maintenance_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/terminal_screen.dart';
import 'widgets/connection_badge.dart';
import 'widgets/op_helpers.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  static const _titles = ['Dashboard', 'Maintenance', 'Flash', 'UDS Terminal', 'Frame Log', 'Settings'];

  @override
  void initState() {
    super.initState();
    context.read<DiagController>().keyPromptHandler = (seed) {
      if (!mounted) return Future.value(null);
      return showKeyEntryDialog(context, seed);
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_titles[_index]),
        actions: const [ConnectionBadge()],
      ),
      body: IndexedStack(
        index: _index,
        children: const [
          DashboardScreen(),
          MaintenanceScreen(),
          FlashScreen(),
          TerminalScreen(),
          LogScreen(),
          SettingsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.speed), label: 'Dashboard'),
          NavigationDestination(icon: Icon(Icons.build_outlined), label: 'Routines'),
          NavigationDestination(icon: Icon(Icons.system_update_alt), label: 'Flash'),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'Terminal'),
          NavigationDestination(icon: Icon(Icons.list_alt), label: 'Log'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
        ],
      ),
    );
  }
}
