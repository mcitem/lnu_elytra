import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/app_theme.dart';
import 'package:lnu_elytra/components/log_panel.dart';
import 'package:lnu_elytra/services/log_store.dart';

void main() {
  testWidgets('log actions and search fit a keyboard-sized viewport', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 120,
            child: ImprovedLogPanel(showDivider: false),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
  });

  testWidgets('existing log entries and level picker follow theme changes', (
    tester,
  ) async {
    addTearDown(logStore.clear);
    logStore
      ..info('first entry')
      ..warn('second entry')
      ..error('third entry');

    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = appTheme(brightness);
      final scheme = theme.colorScheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(body: ImprovedLogPanel(showDivider: false)),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.text('INFO')).style?.color,
        scheme.success,
      );
      final colors = [scheme.success, scheme.warning, scheme.error];
      for (final (index, entry) in logStore.visible.indexed) {
        final row = tester.widget<Text>(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                (w.textSpan?.toPlainText().endsWith(entry.message) ?? false),
          ),
        );
        final line = row.textSpan! as TextSpan;
        final parts = line.children!.cast<TextSpan>();
        expect(line.style?.color, scheme.onSurface);
        expect(parts[0].style?.color, scheme.onSurfaceVariant);
        expect(parts[1].style?.color, colors[index]);
        expect(parts[2].style?.color, scheme.onSurfaceVariant);
      }
    }
  });

  testWidgets('resizing the log panel keeps the workspace usable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const workspace = Key('workspace');
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              Expanded(child: SizedBox(key: workspace)),
              ImprovedLogPanel(),
            ],
          ),
        ),
      ),
    );
    double workspaceWidth() => tester.getSize(find.byKey(workspace)).width;
    final initial = workspaceWidth();
    final handle = find.semantics.byLabel('日志面板宽度');
    tester.semantics.increase(handle);
    await tester.pumpAndSettle();
    expect(workspaceWidth(), lessThan(initial));
    tester.semantics.decrease(handle);
    await tester.pumpAndSettle();
    expect(workspaceWidth(), initial);
    await tester.drag(find.bySemanticsLabel('日志面板宽度'), const Offset(-400, 0));
    await tester.pumpAndSettle();
    final dragged = workspaceWidth();
    expect(dragged, lessThan(initial));

    tester.view.physicalSize = const Size(800, 700);
    await tester.pumpAndSettle();
    expect(workspaceWidth(), 400);
    tester.view.physicalSize = const Size(1200, 700);
    await tester.pumpAndSettle();
    expect(workspaceWidth(), dragged);
  });

  test('LogStore keeps incremental visible cache and scoped error alerts', () {
    final store = LogStore();
    addTearDown(store.dispose);

    var errorNotifications = 0;
    store.errorListenable.addListener(() => errorNotifications++);

    store.info('alpha');
    store.warn('beta');
    expect(errorNotifications, 0);
    expect(store.visible.map((e) => e.message), ['alpha', 'beta']);

    store.error('boom');
    expect(errorNotifications, 1);
    expect(store.visible.map((e) => e.message), ['alpha', 'beta', 'boom']);

    // Verify ring-buffer eviction keeps the incremental cache aligned.
    for (var i = 0; i < LogStore.maxEntries + 300; i++) {
      store.info('msg-$i');
    }
    expect(store.totalCount, LogStore.maxEntries);
    expect(store.visible.length, LogStore.maxEntries);
    expect(store.visible.first.message, 'msg-300');
    expect(store.visible.last.message, 'msg-${LogStore.maxEntries + 299}');
    // Evicting the earlier error decrements active error count to 0 and alerts.
    expect(store.hasErrors, isFalse);
    expect(errorNotifications, 2);

    store.clear();
    expect(store.totalCount, 0);
    expect(store.visible, isEmpty);
    expect(errorNotifications, 2);
  });
}
