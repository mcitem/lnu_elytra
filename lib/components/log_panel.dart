import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app_theme.dart';
import '../services/log_store.dart';
import '../services/toaster.dart';
import 'log_view_widgets.dart';

/// Theme-aware log panel with adjustable desktop width.
class ImprovedLogPanel extends StatefulWidget {
  /// When true (default), renders a draggable divider on the left so the panel
  /// can sit side-by-side with another component (login form, workspace, etc.).
  /// Set to false when the panel fills the entire screen (e.g. a mobile tab).
  final bool showDivider;

  /// Optional callback to collapse/close the panel (e.g. on desktop).
  final VoidCallback? onClose;

  const ImprovedLogPanel({super.key, this.showDivider = true, this.onClose});

  @override
  State<ImprovedLogPanel> createState() => _ImprovedLogPanelState();
}

class _ImprovedLogPanelState extends State<ImprovedLogPanel> {
  static const double _minWidth = 280;
  static const double _maxWidth = 600;
  static const double _defaultWidth = 350;
  static const double _dividerWidth = 8;
  static const double _minWorkspaceWidth = 400;

  double _width = _defaultWidth;
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.showDivider) {
      return _LogPanelContent(onClose: widget.onClose);
    }
    // Keep the preferred width when the window temporarily shrinks.
    final maxWidth =
        (MediaQuery.sizeOf(context).width - _minWorkspaceWidth - _dividerWidth)
            .clamp(_minWidth, _maxWidth);
    final width = _width.clamp(_minWidth, maxWidth);
    return Row(
      children: [
        _buildDragHandle(width, maxWidth),
        SizedBox(
          width: width,
          child: _LogPanelContent(onClose: widget.onClose),
        ),
      ],
    );
  }

  Widget _buildDragHandle(double width, double maxWidth) {
    final theme = Theme.of(context);
    final lineColor = _hovering
        ? theme.colorScheme.primary
        : theme.dividerColor;
    void resizeBy(double delta) {
      setState(() {
        final current = _width.clamp(_minWidth, maxWidth);
        _width = (current + delta).clamp(_minWidth, maxWidth);
      });
    }

    const step = 24.0;
    String label(double value) =>
        '${value.clamp(_minWidth, maxWidth).round()} 像素';
    return Semantics(
      label: '日志面板宽度',
      value: label(width),
      increasedValue: label(width + step),
      decreasedValue: label(width - step),
      onIncrease: width < maxWidth ? () => resizeBy(step) : null,
      onDecrease: width > _minWidth ? () => resizeBy(-step) : null,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          onHorizontalDragUpdate: (details) => resizeBy(-details.delta.dx),
          child: Container(
            width: _dividerWidth,
            color: theme.colorScheme.canvas,
            child: Center(
              child: Container(
                width: 2,
                decoration: BoxDecoration(
                  color: lineColor,
                  borderRadius: const BorderRadius.all(Radius.circular(1)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LogPanelContent extends StatefulWidget {
  const _LogPanelContent({this.onClose});

  final VoidCallback? onClose;

  @override
  State<_LogPanelContent> createState() => _LogPanelContentState();
}

class _LogPanelContentState extends State<_LogPanelContent> {
  static const _temporaryLogRetention = Duration(minutes: 10);

  bool _busy = false;
  bool _autoScroll = true;

  bool get _supportsShare => kIsWeb || Platform.isAndroid || Platform.isIOS;

  static String _fileName({bool temporary = false}) {
    final now = DateTime.now();
    final ts =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}'
        '_${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}-${now.second.toString().padLeft(2, '0')}'
        '-${now.millisecond.toString().padLeft(3, '0')}';
    final prefix = temporary ? 'lnu_elytra_share' : 'lnu_elytra';
    return '${prefix}_$ts.log';
  }

  Future<void> _runExclusive(Future<void> Function() operation) async {
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyToClipboard() async {
    final text = logStore.exportAll();
    if (text.isEmpty) {
      toaster.info('暂无日志');
      return;
    }
    await _runExclusive(() async {
      try {
        await Clipboard.setData(ClipboardData(text: text));
        toaster.success('已复制 ${logStore.totalCount} 条日志');
      } catch (error) {
        debugPrint('Failed to copy logs: $error');
        toaster.error('复制失败');
      }
    });
  }

  Future<void> _exportToFile() async {
    final text = logStore.exportAll();
    if (text.isEmpty) {
      toaster.info('暂无日志');
      return;
    }

    await _runExclusive(() async {
      try {
        if (!await _confirmDisclosure('导出', '继续') || !mounted) return;

        final useShare = kIsWeb || Platform.isAndroid || Platform.isIOS;
        final name = _fileName(temporary: useShare);
        if (useShare) {
          await _shareTemporaryLog(text, name);
        } else {
          const extensions = ['log', 'txt'];
          final savedUri = await FilePicker.saveFile(
            dialogTitle: '导出日志',
            fileName: name,
            bytes: Uint8List.fromList(utf8.encode(text)),
            mimeType: 'text/plain',
            darwinOptions: const DarwinOptions(saveExtensions: extensions),
            windowsOptions: const WindowsOptions(saveExtensions: extensions),
            linuxOptions: const LinuxOptions(saveExtensions: extensions),
          );
          if (savedUri == null) return;
          final savedPath = savedUri.scheme == 'file'
              ? savedUri.toFilePath()
              : savedUri.toString();
          toaster.success('已导出至 $savedPath');
        }
      } catch (error) {
        debugPrint('Failed to export logs: $error');
        toaster.error('导出失败');
      }
    });
  }

  Future<void> _shareLogs() async {
    final text = logStore.exportAll();
    if (text.isEmpty) {
      toaster.info('暂无日志');
      return;
    }

    await _runExclusive(() async {
      try {
        if (!await _confirmDisclosure('分享', '继续') || !mounted) return;

        await _shareTemporaryLog(text, _fileName(temporary: true));
      } catch (error) {
        debugPrint('Failed to share logs: $error');
        toaster.error('分享失败');
      }
    });
  }

  Future<File> _writeTemporaryLog(String text, String name) async {
    final dir = await getTemporaryDirectory();
    await _deleteStaleTemporaryLogs(dir);
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    try {
      await file.writeAsString(text, flush: true);
      return file;
    } catch (_) {
      await _deleteTemporaryLog(file);
      rethrow;
    }
  }

  Future<void> _shareTemporaryLog(String text, String name) async {
    final file = await _writeTemporaryLog(text, name);
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
    } catch (_) {
      await _deleteTemporaryLog(file);
      rethrow;
    }
    unawaited(
      Future<void>.delayed(
        _temporaryLogRetention,
        () => _deleteTemporaryLog(file),
      ),
    );
  }

  Future<void> _deleteStaleTemporaryLogs(Directory directory) async {
    final cutoff = DateTime.now().subtract(_temporaryLogRetention);
    try {
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.startsWith('lnu_elytra_share_') || !name.endsWith('.log')) {
          continue;
        }
        final modified = await entity.lastModified();
        if (modified.isBefore(cutoff)) await _deleteTemporaryLog(entity);
      }
    } catch (error) {
      debugPrint('Failed to clean stale temporary logs: $error');
    }
  }

  Future<void> _deleteTemporaryLog(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (error) {
      debugPrint('Failed to delete temporary log ${file.path}: $error');
    }
  }

  Future<bool> _confirmDisclosure(String action, String confirmLabel) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('$action日志'),
            content: const Text('日志可能包含敏感信息，请勿公开分享。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(confirmLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.panel,
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            // Leave room for log rows when the keyboard shortens the viewport.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 0.65,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: _buildHeader(theme),
              ),
            ),
            Divider(height: 1, color: theme.dividerColor),
            Expanded(child: LogListView(autoScroll: _autoScroll)),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    final isTouch =
        theme.platform == TargetPlatform.android ||
        theme.platform == TargetPlatform.iOS ||
        !AppMetrics.useCompactDensity(context);
    final showShare =
        _supportsShare ||
        theme.platform == TargetPlatform.android ||
        theme.platform == TargetPlatform.iOS;
    final buttonSize = isTouch ? 40.0 : 30.0;
    final buttonCount = 4 + (widget.onClose != null ? 1 : 0);
    final titleWidth = 26 + MediaQuery.textScalerOf(context).scale(36);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactHeader =
              constraints.maxWidth <
              (buttonCount * buttonSize + titleWidth + 16);
          final compactFilter = constraints.maxWidth < 320;
          final actions = _buildActionButtons(
            buttonSize: buttonSize,
            showShare: showShare,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (compactHeader) ...[
                _buildTitle(theme),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(alignment: WrapAlignment.end, children: actions),
                ),
              ] else
                Row(
                  children: [
                    Expanded(child: _buildTitle(theme)),
                    ...actions,
                  ],
                ),
              const SizedBox(height: 8),
              if (compactFilter) ...[
                const Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [LogLevelSelector(), LogCounter()],
                ),
                const SizedBox(height: 8),
                const LogSearchBox(),
              ] else
                const Row(
                  children: [
                    LogLevelSelector(),
                    SizedBox(width: 8),
                    Expanded(child: LogSearchBox()),
                    SizedBox(width: 8),
                    LogCounter(),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTitle(ThemeData theme) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.terminal, color: theme.colorScheme.primary, size: 18),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            '日志',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildActionButtons({
    required double buttonSize,
    required bool showShare,
  }) {
    final scheme = Theme.of(context).colorScheme;
    const iconSize = 18.0;
    const padding = EdgeInsets.zero;
    final constraints = BoxConstraints.tightFor(
      width: buttonSize,
      height: buttonSize,
    );
    final style = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return [
      IconButton(
        tooltip: _autoScroll ? '自动滚动：开' : '自动滚动：关',
        isSelected: _autoScroll,
        icon: Icon(
          _autoScroll ? Icons.vertical_align_bottom : Icons.lock_outline,
          size: iconSize,
          color: _autoScroll ? scheme.primary : scheme.onSurfaceVariant,
        ),
        onPressed: () => setState(() => _autoScroll = !_autoScroll),
        padding: padding,
        constraints: constraints,
        style: style,
      ),
      IconButton(
        tooltip: '复制',
        icon: const Icon(Icons.copy, size: iconSize),
        onPressed: _busy ? null : _copyToClipboard,
        padding: padding,
        constraints: constraints,
        style: style,
      ),
      if (showShare)
        IconButton(
          tooltip: '分享',
          icon: const Icon(Icons.share, size: iconSize),
          onPressed: _busy ? null : _shareLogs,
          padding: padding,
          constraints: constraints,
          style: style,
        )
      else
        IconButton(
          tooltip: '导出',
          icon: const Icon(Icons.save_alt, size: iconSize),
          onPressed: _busy ? null : _exportToFile,
          padding: padding,
          constraints: constraints,
          style: style,
        ),
      IconButton(
        tooltip: '清空',
        icon: const Icon(Icons.delete_outline, size: iconSize),
        onPressed: _busy ? null : logStore.clear,
        padding: padding,
        constraints: constraints,
        style: style,
      ),
      if (widget.onClose != null)
        IconButton(
          tooltip: '收起日志',
          icon: const Icon(Icons.close, size: iconSize),
          onPressed: widget.onClose,
          padding: padding,
          constraints: constraints,
          style: style,
        ),
    ];
  }
}
