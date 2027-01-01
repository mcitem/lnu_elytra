import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'components/toast.dart';
import 'services/app_bootstrap.dart';
import 'services/theme_settings.dart';
import 'views/responsive_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Only await the tiny theme preference before the first frame so the initial
  // paint matches the saved brightness without blocking on Rust FFI or
  // post-login stores.
  await themeSettings.load();

  runApp(const MyApp());

  WidgetsBinding.instance.addPostFrameCallback((_) {
    AppBootstrap.startDeferredInit();
  });
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  static ThemeData? _lightTheme;
  static ThemeData? _darkTheme;

  static ThemeData get _light => _lightTheme ??= appTheme(Brightness.light);
  static ThemeData get _dark => _darkTheme ??= appTheme(Brightness.dark);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: themeSettings,
      builder: (context, _) {
        final mode = themeSettings.mode;
        return MaterialApp(
          title: 'LNU Elytra',
          debugShowCheckedModeBanner: false,
          theme: mode == ThemeMode.dark ? _dark : _light,
          darkTheme: mode == ThemeMode.light ? null : _dark,
          themeMode: mode,
          builder: (context, child) =>
              ToastOverlay(child: child ?? const SizedBox.shrink()),
          home: const ResponsiveShell(),
        );
      },
    );
  }
}
