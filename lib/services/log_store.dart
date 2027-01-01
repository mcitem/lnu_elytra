import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../src/rust/api/logging.dart';

/// Names for the integer log levels emitted by the Rust side.
/// 0=Trace, 1=Debug, 2=Info, 3=Warn, 4=Error.
const List<String> kLevelNames = ['TRACE', 'DEBUG', 'INFO', 'WARN', 'ERROR'];

/// Default minimum level shown by the log panel: INFO.
///
/// TRACE/DEBUG remain available on demand, but the normal view should avoid
/// exposing verbose request details that may contain account-related data.
const int kDefaultMinLevel = 2;

int millisOf(Object v) => v is BigInt ? v.toInt() : v as int;

/// Buffers tracing events streamed from Rust and provides level filtering.
class LogStore extends ChangeNotifier {
  static const int maxEntries = 5000;
  static const int _compactThreshold = 256;

  final Queue<LogEntry> _entries = Queue();
  StreamSubscription<LogEntry>? _sub;

  /// Minimum display level; entries below this level are hidden (not discarded).
  int minLevel = kDefaultMinLevel;

  /// Current search keyword; entries whose message and target both lack
  /// this substring (case-insensitive) are hidden. Empty means no filtering.
  String searchQuery = '';
  String _searchQueryLower = '';

  List<LogEntry>? _visibleBuffer;
  int _visibleHead = 0;
  List<LogEntry>? _visibleView;
  bool _notifyScheduled = false;
  int _errorSerial = 0;
  int _activeErrorCount = 0;
  final ValueNotifier<int> _errorVersion = ValueNotifier<int>(0);

  /// Monotonically increasing counter incremented on each ERROR-level entry.
  int get errorSerial => _errorSerial;

  /// Whether at least one buffered entry is at ERROR level.
  bool get hasErrors => _activeErrorCount > 0;

  /// Fires only when [errorSerial] or [hasErrors] changes, allowing shells and
  /// badges to track unread errors without rebuilding on routine log lines.
  ValueListenable<int> get errorListenable => _errorVersion;

  /// Subscribes to the Rust tracing stream. Safe to call once.
  void start() {
    _sub ??= createLogStream().listen(_append);
  }

  bool _matches(LogEntry entry) {
    if (entry.level < minLevel) return false;
    final q = _searchQueryLower;
    if (q.isEmpty) return true;
    return entry.message.toLowerCase().contains(q) ||
        entry.target.toLowerCase().contains(q);
  }

  void _append(LogEntry entry) {
    _entries.add(entry);
    var errorChanged = false;
    if (entry.level >= 4) {
      _errorSerial++;
      _activeErrorCount++;
      errorChanged = true;
    }

    final buffer = _visibleBuffer;
    if (buffer != null && _matches(entry)) {
      buffer.add(entry);
      _visibleView = null;
    }

    while (_entries.length > maxEntries) {
      final removed = _entries.removeFirst();
      if (removed.level >= 4 && _activeErrorCount > 0) {
        _activeErrorCount--;
        if (_activeErrorCount == 0) errorChanged = true;
      }
      if (buffer != null &&
          _visibleHead < buffer.length &&
          identical(buffer[_visibleHead], removed)) {
        _visibleHead++;
        if (_visibleHead >= _compactThreshold) {
          buffer.removeRange(0, _visibleHead);
          _visibleHead = 0;
        }
        _visibleView = null;
      }
    }

    if (errorChanged) _errorVersion.value++;
    _scheduleNotify();
  }

  /// Appends a Dart-side log entry, consistent with the Rust stream buffering.
  /// [level] uses the same scale as [LogEntry.level]
  /// (0=Trace .. 4=Error); defaults to INFO.
  void write(
    String message, {
    int level = 2,
    String target = 'dart',
    DateTime? time,
  }) {
    final millis = (time ?? DateTime.now()).millisecondsSinceEpoch;
    _append(
      LogEntry(
        timeMillis: PlatformInt64Util.from(millis),
        level: level,
        target: target,
        message: message,
      ),
    );
  }

  /// Convenience wrappers around [write] for common levels.
  void trace(String message, {String target = 'dart'}) =>
      write(message, level: 0, target: target);
  void debug(String message, {String target = 'dart'}) =>
      write(message, level: 1, target: target);
  void info(String message, {String target = 'dart'}) =>
      write(message, level: 2, target: target);
  void warn(String message, {String target = 'dart'}) =>
      write(message, level: 3, target: target);
  void error(String message, {String target = 'dart'}) =>
      write(message, level: 4, target: target);

  List<LogEntry> get visible {
    final cachedView = _visibleView;
    if (cachedView != null) return cachedView;
    var buffer = _visibleBuffer;
    if (buffer == null) {
      buffer = <LogEntry>[
        for (final entry in _entries)
          if (_matches(entry)) entry,
      ];
      _visibleBuffer = buffer;
      _visibleHead = 0;
    }
    final view = _OffsetListView<LogEntry>(buffer, _visibleHead);
    _visibleView = view;
    return view;
  }

  int get totalCount => _entries.length;

  void _invalidateVisible() {
    _visibleBuffer = null;
    _visibleHead = 0;
    _visibleView = null;
  }

  void setMinLevel(int level) {
    if (minLevel == level) return;
    minLevel = level;
    _invalidateVisible();
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (searchQuery == query) return;
    searchQuery = query;
    _searchQueryLower = query.toLowerCase();
    _invalidateVisible();
    notifyListeners();
  }

  void clear() {
    if (_entries.isEmpty && _activeErrorCount == 0) return;
    final hadErrors = _activeErrorCount > 0;
    _entries.clear();
    _activeErrorCount = 0;
    _invalidateVisible();
    if (hadErrors) _errorVersion.value++;
    notifyListeners();
  }

  /// Renders all buffered entries as plain text, ignoring level and search filters.
  String exportAll() {
    final buf = StringBuffer();
    for (final e in _entries) {
      final t = DateTime.fromMillisecondsSinceEpoch(millisOf(e.timeMillis));
      final level = (e.level >= 0 && e.level < kLevelNames.length)
          ? kLevelNames[e.level]
          : e.level.toString();
      buf.writeln(
        '${t.toIso8601String()}  ${level.padRight(5)}  ${e.target}  ${e.message}',
      );
    }
    return buf.toString();
  }

  // Coalesces dense log events into one rebuild per microtask and skips
  // scheduling altogether when no log viewer is mounted.
  void _scheduleNotify() {
    if (!hasListeners || _notifyScheduled) return;
    _notifyScheduled = true;
    Future.microtask(() {
      _notifyScheduled = false;
      if (hasListeners) notifyListeners();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _errorVersion.dispose();
    super.dispose();
  }
}

class _OffsetListView<T> extends ListBase<T> {
  _OffsetListView(this._source, this._offset);

  final List<T> _source;
  final int _offset;

  @override
  int get length => _source.length - _offset;

  @override
  set length(int value) =>
      throw UnsupportedError('Cannot change the length of an unmodifiable list');

  @override
  T operator [](int index) => _source[_offset + index];

  @override
  void operator []=(int index, T value) =>
      throw UnsupportedError('Cannot modify an unmodifiable list');
}

/// Global log singleton.
final logStore = LogStore();
