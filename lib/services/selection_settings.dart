import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_bootstrap.dart';

enum SelectionApi { jk, legacy }

class SelectionSettings extends ChangeNotifier {
  SelectionSettings({this.directory = appSupportDirectory});

  final Future<Directory> Function() directory;
  SelectionApi _version = SelectionApi.jk;
  SelectionApi get version => _version;
  bool _saving = false;
  bool get saving => _saving;
  Future<void>? _loadFuture;

  Future<File> _file() async =>
      File('${(await directory()).path}/selection-api.txt');

  Future<void> load() => _loadFuture ??= _loadImpl();

  Future<void> _loadImpl() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final value = (await file.readAsString()).trim();
        _version = value == SelectionApi.legacy.name
            ? SelectionApi.legacy
            : SelectionApi.jk;
        notifyListeners();
      }
    } catch (error) {
      _loadFuture = null;
      debugPrint('读取选课接口设置失败: $error');
    }
  }

  Future<void> save(SelectionApi next) async {
    if (_saving || next == _version) return;
    _saving = true;
    notifyListeners();
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(next.name, flush: true);
      _version = next;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }
}

final selectionSettings = SelectionSettings();
