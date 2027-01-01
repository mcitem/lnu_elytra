import 'package:material_ui/material_ui.dart';

import '../app_theme.dart';
import '../services/log_store.dart';
import '../src/rust/api/logging.dart';

class LogSearchBox extends StatefulWidget {
  const LogSearchBox({super.key});

  @override
  State<LogSearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<LogSearchBox> {
  static const _kBorderRadius4 = BorderRadius.all(Radius.circular(4));
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 32,
      child: TextField(
        controller: _controller,
        decoration: InputDecoration(
          hintText: '筛选日志',
          hintStyle: TextStyle(
            fontSize: 12,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          prefixIcon: Icon(
            Icons.search,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          border: OutlineInputBorder(
            borderRadius: _kBorderRadius4,
            borderSide: BorderSide(color: theme.dividerColor),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: _kBorderRadius4,
            borderSide: BorderSide(color: theme.dividerColor),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: _kBorderRadius4,
            borderSide: BorderSide(color: theme.colorScheme.primary),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          isDense: true,
        ),
        style: const TextStyle(fontSize: 12),
        onChanged: (value) {
          logStore.setSearchQuery(value);
        },
      ),
    );
  }
}

// Same order as kLevelNames, shared by log rows and the minimum-level menu.
List<Color> _levelColors(ColorScheme scheme) => [
  scheme.onSurfaceVariant,
  scheme.primary,
  scheme.success,
  scheme.warning,
  scheme.error,
];

class LogListView extends StatefulWidget {
  const LogListView({super.key, required this.autoScroll});

  final bool autoScroll;

  @override
  State<LogListView> createState() => _LogListViewState();
}

class _LogListViewState extends State<LogListView> {
  final ScrollController _scroll = ScrollController();
  bool _scrollScheduled = false;

  static const List<String> _kMonoFallback = [
    'Cascadia Mono',
    'Consolas',
    'SF Mono',
    'Menlo',
    'DejaVu Sans Mono',
    'Roboto Mono',
    'monospace',
  ];

  static final List<String> _kLevelLabels = [
    for (final n in kLevelNames) '${n.padRight(5)} ',
  ];

  @override
  void initState() {
    super.initState();
    logStore.addListener(_onLogs);
  }

  @override
  void didUpdateWidget(covariant LogListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.autoScroll && widget.autoScroll) {
      _onLogs();
    }
  }

  void _onLogs() {
    if (!widget.autoScroll || !_scroll.hasClients || _scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    logStore.removeListener(_onLogs);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Build once per theme change, outside the high-frequency log listener.
    final baseStyle = TextStyle(
      color: theme.colorScheme.onSurface,
      fontFamilyFallback: [
        ..._kMonoFallback,
        ...?theme.textTheme.bodyMedium?.fontFamilyFallback,
      ],
      fontSize: 12,
      height: 1.4,
    );
    final mutedStyle = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    final levelStyles = [
      for (final color in _levelColors(theme.colorScheme))
        TextStyle(color: color, fontWeight: FontWeight.w600),
    ];

    Widget logLine(LogEntry entry) {
      final level = entry.level.clamp(0, levelStyles.length - 1);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Text.rich(
          TextSpan(
            style: baseStyle,
            children: [
              TextSpan(
                text: '${_formatTs(entry.timeMillis)} ',
                style: mutedStyle,
              ),
              TextSpan(text: _kLevelLabels[level], style: levelStyles[level]),
              TextSpan(text: '${entry.target}  ', style: mutedStyle),
              TextSpan(text: entry.message),
            ],
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: logStore,
      builder: (context, _) {
        final entries = logStore.visible;
        if (entries.isEmpty) {
          return Center(child: Text('暂无日志', style: mutedStyle));
        }
        return Scrollbar(
          controller: _scroll,
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            itemCount: entries.length,
            itemBuilder: (context, i) => logLine(entries[i]),
          ),
        );
      },
    );
  }

  String _formatTs(Object timeMillis) {
    final time = DateTime.fromMillisecondsSinceEpoch(millisOf(timeMillis));
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
  }
}

class LogLevelSelector extends StatefulWidget {
  const LogLevelSelector({super.key});

  @override
  State<LogLevelSelector> createState() => _LevelSelectorState();
}

class _LevelSelectorState extends State<LogLevelSelector> {
  static const _kBorderRadius4 = BorderRadius.all(Radius.circular(4));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final level = logStore.minLevel;
    final colors = _levelColors(theme.colorScheme);
    return PopupMenuButton<int>(
      tooltip: '日志等级',
      initialValue: level,
      onSelected: (v) {
        setState(() {});
        logStore.setMinLevel(v);
      },
      offset: const Offset(0, 36),
      constraints: const BoxConstraints(minWidth: 100),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          border: Border.all(color: theme.dividerColor),
          borderRadius: _kBorderRadius4,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              kLevelNames[level],
              style: TextStyle(
                color: colors[level],
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.arrow_drop_down,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
      itemBuilder: (context) => [
        for (int i = 0; i < kLevelNames.length; i++)
          PopupMenuItem(
            value: i,
            height: 36,
            child: Text(
              kLevelNames[i],
              style: TextStyle(
                color: colors[i],
                fontSize: 13,
                fontWeight: i == level ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
      ],
    );
  }
}

class LogCounter extends StatelessWidget {
  const LogCounter({super.key});

  static const _kRadius = BorderRadius.all(Radius.circular(12));
  static const _kStyle = TextStyle(fontSize: 11, fontWeight: FontWeight.w500);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: logStore,
      builder: (context, _) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: _kRadius,
        ),
        child: Text(
          '${logStore.visible.length}/${logStore.totalCount}',
          style: _kStyle.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}
