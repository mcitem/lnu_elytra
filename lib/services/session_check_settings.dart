import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_bootstrap.dart';

/// Preset background session check intervals in minutes.
const List<int> kSessionCheckIntervalMinutes = [1, 3, 5, 10];

/// Default background session check interval in minutes.
const int kDefaultSessionCheckMinutes = 3;

class SessionCheckSettings extends ChangeNotifier {
  SessionCheckSettings({Future<Directory> Function()? directory})
    : directory = directory ?? appSupportDirectory;

  Future<Directory> Function() directory;

  int _minutes = kDefaultSessionCheckMinutes;
  int get minutes => _minutes;
  Duration get interval => Duration(minutes: _minutes);

  bool _saving = false;
  bool get saving => _saving;
  Future<void>? _loadFuture;

  Future<File> _file() async =>
      File('${(await directory()).path}/session-check-interval.txt');

  Future<void> load() => _loadFuture ??= _loadImpl();

  Future<void> _loadImpl() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final parsed = int.tryParse((await file.readAsString()).trim());
        if (parsed != null &&
            kSessionCheckIntervalMinutes.contains(parsed) &&
            _minutes != parsed) {
          _minutes = parsed;
          notifyListeners();
        }
      }
    } catch (error) {
      _loadFuture = null;
      debugPrint('读取会话检测间隔设置失败: $error');
    }
  }

  Future<void> save(int nextMinutes) async {
    if (_saving ||
        nextMinutes == _minutes ||
        !kSessionCheckIntervalMinutes.contains(nextMinutes)) {
      return;
    }
    _saving = true;
    notifyListeners();
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString('$nextMinutes', flush: true);
      _minutes = nextMinutes;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }
}

final sessionCheckSettings = SessionCheckSettings();
