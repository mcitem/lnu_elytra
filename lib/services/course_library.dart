import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_bootstrap.dart';

@immutable
class SavedCourseEntry {
  const SavedCourseEntry({
    required this.keyword,
    this.courseName,
    this.courseId,
    this.jxbId,
    this.teacher,
    this.schedule,
  });

  final String keyword;
  final String? courseName;
  final String? courseId;
  final String? jxbId;
  final String? teacher;
  final String? schedule;

  String get id => jxbId?.isNotEmpty == true ? jxbId! : keyword;

  Map<String, dynamic> toJson() => {
    'keyword': keyword,
    'courseName': courseName,
    'courseId': courseId,
    'jxbId': jxbId,
    'teacher': teacher,
    'schedule': schedule,
  };

  factory SavedCourseEntry.fromJson(Map<String, dynamic> json) =>
      SavedCourseEntry(
        keyword: json['keyword'] as String,
        courseName: json['courseName'] as String?,
        courseId: json['courseId'] as String?,
        jxbId: json['jxbId'] as String?,
        teacher: json['teacher'] as String?,
        schedule: json['schedule'] as String?,
      );
}

class CourseLibrary extends ChangeNotifier {
  CourseLibrary({Future<Directory> Function()? directory})
    : _directory = directory ?? appSupportDirectory;
  static const int maxRecentSearches = 8;
  final Future<Directory> Function() _directory;
  final _recent = <String>[];
  final _saved = <String, SavedCourseEntry>{};
  List<String> get recentSearches => List.unmodifiable(_recent);
  List<SavedCourseEntry> get bookmarks => List.unmodifiable(_saved.values);
  Future<void> _pending = Future.value();
  int _revision = 0;

  Future<File> _file() async =>
      File('${(await _directory()).path}/course-library.json');

  Future<void> load() async {
    final revision = _revision;
    try {
      await _pending;
      final data =
          jsonDecode(await (await _file()).readAsString())
              as Map<String, dynamic>;
      if (revision != _revision) return;
      final searches = data['recentSearches'];
      if (searches is List) {
        final recent = searches
            .whereType<String>()
            .map((q) => q.trim())
            .where((q) => q.isNotEmpty)
            .toSet()
            .take(maxRecentSearches);
        _recent
          ..clear()
          ..addAll(recent);
      }
      final entries = data['bookmarks'];
      if (entries is List) {
        _saved.clear();
        for (final row in entries.whereType<Map<String, dynamic>>()) {
          try {
            final entry = SavedCourseEntry.fromJson(row);
            if (entry.id.trim().isNotEmpty) _saved[entry.id] = entry;
          } on TypeError {
            // A malformed bookmark should not hide the other courses.
            continue;
          }
        }
      }
    } catch (_) {
      // Storage is optional. Keep the in-memory library if unavailable or corrupt.
      return;
    }
    notifyListeners();
  }

  void recordSearch(String query) {
    final q = query.trim();
    if (q.isEmpty || _recent.firstOrNull == q) return;
    _recent
      ..remove(q)
      ..insert(0, q);
    if (_recent.length > maxRecentSearches) _recent.removeLast();
    _changed();
  }

  void removeRecentSearch(String query) {
    if (_recent.remove(query.trim())) _changed();
  }

  void clearRecentSearches() {
    if (_recent.isEmpty) return;
    _recent.clear();
    _changed();
  }

  bool isBookmarked(String id) => _saved.containsKey(id);

  void toggleBookmark(SavedCourseEntry entry) {
    if (isBookmarked(entry.id)) return removeBookmark(entry.id);
    _saved[entry.id] = entry;
    _changed();
  }

  void removeBookmark(String id) {
    if (_saved.remove(id) != null) _changed();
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
        jsonEncode({'recentSearches': _recent, 'bookmarks': bookmarks}),
      );
    } catch (_) {
      // Missing platform channels and file errors leave memory fully usable.
    }
  }
}

final courseLibrary = CourseLibrary();
