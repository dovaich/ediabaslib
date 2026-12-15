import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'state/dashboard_controller.dart';
import 'state/diag_controller.dart';
import 'state/flash_controller.dart';
import 'state/settings_controller.dart';
import 'transport/frame_logger.dart';
import 'ui/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  runApp(TcuDiagApp(prefs: prefs));
}

class TcuDiagApp extends StatelessWidget {
  const TcuDiagApp({super.key, required this.prefs});

  final SharedPreferences prefs;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => FrameLogger()),
        ChangeNotifierProvider(create: (_) => SettingsController(prefs)),
        ChangeNotifierProvider(
          create: (ctx) => DiagController(
            settings: ctx.read<SettingsController>(),
            logger: ctx.read<FrameLogger>(),
          ),
        ),
        ChangeNotifierProvider(
          lazy: false,
          create: (ctx) => DashboardController(
            diag: ctx.read<DiagController>(),
            settings: ctx.read<SettingsController>(),
          ),
        ),
        ChangeNotifierProvider(
          lazy: false,
          create: (ctx) => FlashController(
            prefs: prefs,
            diag: ctx.read<DiagController>(),
            settings: ctx.read<SettingsController>(),
          ),
        ),
      ],
      child: MaterialApp(
        title: 'TCU Diagnostics',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorSchemeSeed: const Color(0xFF1F6FEB),
          useMaterial3: true,
        ),
        darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFF1F6FEB),
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        home: const HomeShell(),
      ),
    );
  }
}
