import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/grab_queue_config.dart';
import 'app_bootstrap.dart';

/// Persists user-authored auto-grab queues and staged pipelines so they survive
/// session expiration, re-login, and app restarts.
class GrabQueueStore extends ChangeNotifier {
  GrabQueueStore({Future<Directory> Function()? directory})
    : _directory = directory ?? appSupportDirectory;

  final Future<Directory> Function() _directory;

  SavedQueueState? _simple;
  SavedQueueState? _pipeline;
  bool _loaded = false;
  Future<void> _pending = Future.value();
  int _revision = 0;

  SavedQueueState? get simple => _simple;
  SavedQueueState? get pipeline => _pipeline;
  bool get loaded => _loaded;

  Future<File> _file() async =>
      File('${(await _directory()).path}/grab-queues.json');

  Future<void> load() async {
    final revision = _revision;
    try {
      await _pending;
      final file = await _file();
      if (!await file.exists()) {
        if (revision == _revision) _loaded = true;
        return;
      }
      final decoded = jsonDecode(await file.readAsString());
      if (revision != _revision) return;
      if (decoded is Map<String, dynamic>) {
        _simple = SavedQueueState.tryFromJson(decoded['simple']);
        _pipeline = SavedQueueState.tryFromJson(decoded['pipeline']);
      }
      _loaded = true;
    } catch (_) {
      // Storage is optional. Keep in-memory queues usable if unavailable or corrupt.
      if (revision == _revision) _loaded = true;
      return;
    }
    notifyListeners();
  }

  void saveSimple(SavedQueueState state) {
    if (_simple == state) return;
    _simple = state;
    _loaded = true;
    _changed();
  }

  void savePipeline(SavedQueueState state) {
    if (_pipeline == state) return;
    _pipeline = state;
    _loaded = true;
    _changed();
  }

  /// Waits for any queued disk write to finish.
  Future<void> flush() => _pending;

  /// Clears stored snapshots. Pass `persist: false` in tests to reset memory
  /// without touching the filesystem.
  void clear({bool persist = true}) {
    final hadData = _simple != null || _pipeline != null;
    _simple = null;
    _pipeline = null;
    if (!persist) {
      _loaded = false;
      _revision++;
      return;
    }
    _loaded = true;
    if (hadData) _changed();
  }

  void _changed() {
    // Serialize writes, skipping queued snapshots superseded by newer edits.
    final revision = ++_revision;
    _pending = _pending.then((_) async {
      if (revision == _revision) await _save();
    });
    unawaited(_pending);
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'simple': _simple?.toJson(),
          'pipeline': _pipeline?.toJson(),
        }),
      );
    } catch (_) {
      // Missing platform channels and file errors leave memory fully usable.
    }
  }
}

final grabQueueStore = GrabQueueStore();
