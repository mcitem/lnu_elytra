import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app_bootstrap.dart';
import 'web_login.dart';

class ThemeSettings extends ChangeNotifier {
  ThemeSettings({Future<Directory> Function()? directory})
    : directory = directory ?? appSupportDirectory;

  Future<Directory> Function() directory;
  ThemeMode _mode = ThemeMode.system;
  ThemeMode get mode => _mode;
  bool _saving = false;
  bool get saving => _saving;

  Future<File> _file() async =>
      File('${(await directory()).path}/theme-mode.txt');

  Future<void> load() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final value = (await file.readAsString()).trim();
        _mode = ThemeMode.values.firstWhere(
          (m) => m.name == value,
          orElse: () => ThemeMode.system,
        );
        notifyListeners();
      }
    } catch (error) {
      debugPrint('读取外观主题设置失败: $error');
    }
  }

  Future<void> save(ThemeMode next) async {
    if (_saving || next == _mode) return;
    _saving = true;
    notifyListeners();
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(next.name, flush: true);
      _mode = next;
      unawaited(webLogin.syncThemeMode(next.name));
    } finally {
      _saving = false;
      notifyListeners();
    }
  }
}

final themeSettings = ThemeSettings();
