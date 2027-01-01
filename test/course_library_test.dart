import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/services/course_library.dart';

void main() {
  late Directory directory;
  late CourseLibrary library;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('elytra-library-');
    library = CourseLibrary(directory: () async => directory);
  });

  tearDown(() async {
    library.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'course library persists capped, deduplicated searches and bookmarks',
    () async {
      for (var n = 0; n < 10; n++) {
        library.recordSearch('$n');
      }
      library.recordSearch(' 5 ');
      const entry = SavedCourseEntry(keyword: 'A', jxbId: 'B', teacher: '教师');
      library.toggleBookmark(entry);
      await library.load();
      final restored = CourseLibrary(directory: () async => directory);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.recentSearches, ['5', '9', '8', '7', '6', '4', '3', '2']);
      expect(restored.bookmarks.single.teacher, '教师');
      expect(restored.isBookmarked('B'), isTrue);
      restored.toggleBookmark(entry);
      restored.clearRecentSearches();
      await restored.load();
      expect(restored.bookmarks, isEmpty);
      expect(restored.recentSearches, isEmpty);
    },
  );

  test('跳过损坏的收藏，保留其他课程和有效搜索记录', () async {
    final file = File('${directory.path}/course-library.json');
    await file.writeAsString('''
      {
        "recentSearches": [" A ", "A", 0, "", "B"],
        "bookmarks": [
          {"keyword": "A", "jxbId": "01"},
          {"keyword": 123},
          {"keyword": "B", "teacher": false},
          {"keyword": "  "},
          {"keyword": "C", "jxbId": "03"}
        ]
      }
    ''');
    await library.load();
    expect(library.recentSearches, ['A', 'B']);
    expect(library.bookmarks.map((entry) => entry.id), ['01', '03']);
  });

  test('连续修改合并写入，重复搜索首项不触发保存', () async {
    var accesses = 0;
    final store = CourseLibrary(
      directory: () async {
        accesses++;
        return directory;
      },
    );
    addTearDown(store.dispose);
    store.recordSearch('A');
    store.recordSearch('B');
    store.toggleBookmark(const SavedCourseEntry(keyword: 'C'));
    await store.load();
    expect(accesses, 2); // One save and one load.
    store.recordSearch(' B ');
    await store.load();
    expect(accesses, 3);
    await library.load();
    expect(library.recentSearches, ['B', 'A']);
    expect(library.isBookmarked('C'), isTrue);
  });
}
