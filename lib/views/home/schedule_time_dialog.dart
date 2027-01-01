import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_theme.dart';
import '../../services/session.dart';

String _pad(int n) => n.toString().padLeft(2, '0');

String formatCountdown(Duration value) {
  final remaining = value.isNegative ? Duration.zero : value;
  final time =
      '${_pad(remaining.inHours % 24)}:${_pad(remaining.inMinutes % 60)}:${_pad(remaining.inSeconds % 60)}';
  return remaining.inDays == 0 ? time : '${remaining.inDays} 天 $time';
}

const _dayLabels = ['今天', '明天', '后天'];

// Use calendar days even if local midnight is less or more than 24 hours away.
DateTime _day(DateTime date, [int offset = 0]) =>
    DateTime(date.year, date.month, date.day + offset);

String _monthDay(DateTime date) => '${date.month}月${date.day}日';

String formatScheduleTime(DateTime target, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final date = _day(target);
  final seconds = target.second == 0 ? '' : ':${_pad(target.second)}';
  final time = '${_pad(target.hour)}:${_pad(target.minute)}$seconds';
  for (var i = 0; i < _dayLabels.length; i++) {
    if (date == _day(today, i)) return '${_dayLabels[i]} $time';
  }
  if (date.year == today.year) return '${_monthDay(date)} $time';
  return '${date.year}-${_pad(date.month)}-${_pad(date.day)} $time';
}

/// Shared 1-second ticker that only runs while at least one [LiveClock] is
/// mounted, avoiding duplicate timers across countdown and status widgets.
class _SharedSecondTicker extends ChangeNotifier {
  Timer? _timer;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _timer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _timer?.cancel();
      _timer = null;
    }
  }
}

final _sharedSecondTicker = _SharedSecondTicker();

/// Keep clock updates local to the text that needs them.
class LiveClock extends StatelessWidget {
  const LiveClock({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sharedSecondTicker,
    builder: (context, _) => builder(context),
  );
}

Future<void> showScheduleTimeDialog(
  BuildContext context, {
  AppSession? appSession,
  bool pipeline = false,
  DateTime Function()? clock,
}) async {
  final targetSession = appSession ?? session;
  final token = targetSession.sessionToken;
  final current = pipeline
      ? targetSession.pipelineScheduledOpenAt
      : targetSession.scheduledOpenAt;
  await showDialog<void>(
    context: context,
    builder: (context) => _ScheduleTimeDialog(
      current: current,
      clock: clock ?? DateTime.now,
      onPick: (picked) {
        if (identical(targetSession.sessionToken, token)) {
          targetSession.setScheduledOpenAt(picked, pipeline: pipeline);
        }
        Navigator.pop(context);
      },
    ),
  );
}

class _ScheduleTimeDialog extends StatefulWidget {
  const _ScheduleTimeDialog({
    required this.current,
    required this.clock,
    required this.onPick,
  });

  final DateTime? current;
  final DateTime Function() clock;
  final ValueChanged<DateTime?> onPick;

  @override
  State<_ScheduleTimeDialog> createState() => _ScheduleTimeDialogState();
}

class _ScheduleTimeDialogState extends State<_ScheduleTimeDialog> {
  late DateTime _date;
  late final TextEditingController _hour;
  late final TextEditingController _minute;
  late final TextEditingController _second;

  @override
  void initState() {
    super.initState();
    final now = widget.clock();
    final initial =
        widget.current ??
        DateTime(
          now.year,
          now.month,
          now.day,
          now.hour,
        ).add(const Duration(hours: 1));
    _date = _day(initial);
    _hour = TextEditingController(text: _pad(initial.hour));
    _minute = TextEditingController(text: _pad(initial.minute));
    _second = TextEditingController(text: _pad(initial.second));
  }

  @override
  void dispose() {
    _hour.dispose();
    _minute.dispose();
    _second.dispose();
    super.dispose();
  }

  int? _parse(TextEditingController field, int max) {
    final n = int.tryParse(field.text);
    return n != null && n >= 0 && n <= max ? n : null;
  }

  DateTime? get _candidate {
    final h = _parse(_hour, 23);
    final m = _parse(_minute, 59);
    final s = _parse(_second, 59);
    if (h == null || m == null || s == null) return null;
    return DateTime(_date.year, _date.month, _date.day, h, m, s);
  }

  Future<void> _pickDate() async {
    final today = _day(widget.clock());
    final last = DateTime(today.year + 1, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      currentDate: today,
      initialDate: _date.isBefore(today)
          ? today
          : _date.isAfter(last)
          ? last
          : _date,
      firstDate: today,
      lastDate: last,
      helpText: '选择开放日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (mounted && picked != null) setState(() => _date = picked);
  }

  void _setTime(int hour, int minute) {
    setState(() {
      _hour.text = _pad(hour);
      _minute.text = _pad(minute);
      _second.text = '00';
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: _parse(_hour, 23) ?? 9,
        minute: _parse(_minute, 59) ?? 0,
      ),
      helpText: '选择开放时刻',
      cancelText: '取消',
      confirmText: '确定',
      hourLabelText: '时',
      minuteLabelText: '分',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (mounted && picked != null) _setTime(picked.hour, picked.minute);
  }

  Widget _field(TextEditingController controller, String label, String hint) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 60,
          height: AppMetrics.controlHeightDesktop,
          child: Semantics(
            label: label,
            child: TextField(
              controller: controller,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlign: TextAlign.center,
              textAlignVertical: TextAlignVertical.center,
              textInputAction: TextInputAction.done,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(2),
              ],
              decoration: InputDecoration(
                hintText: hint,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onTap: () => controller.selection = TextSelection(
                baseOffset: 0,
                extentOffset: controller.text.length,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ),
        const SizedBox(height: 2),
        ExcludeSemantics(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }

  Widget _editor(DateTime now) {
    final theme = Theme.of(context);
    final days = List.generate(_dayLabels.length, (i) => _day(now, i));
    final weekday = '一二三四五六日'[_date.weekday - 1];
    const separator = Padding(
      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Text(':'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text('开放日期', style: theme.textTheme.titleSmall),
            Text(
              '${_date.year}年${_monthDay(_date)} 周$weekday',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (var i = 0; i < days.length; i++)
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
                selected: _date == days[i],
                label: Text(_dayLabels[i]),
                onSelected: (_) => setState(() => _date = days[i]),
              ),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: Text(days.contains(_date) ? '其他日期' : _monthDay(_date)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text('开放时刻', style: theme.textTheme.titleSmall),
            TextButton.icon(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: _pickTime,
              icon: const Icon(Icons.schedule, size: 16),
              label: const Text('时钟选择'),
            ),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(child: _field(_hour, '时', '09')),
            separator,
            Flexible(child: _field(_minute, '分', '40')),
            separator,
            Flexible(child: _field(_second, '秒', '00')),
          ],
        ),
      ],
    );
  }

  Widget _preview(DateTime now, DateTime? candidate, String? error) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: error == null
            ? scheme.inset
            : scheme.error.withValues(alpha: 0.08),
        borderRadius: AppMetrics.controlRadius,
        border: error == null
            ? null
            : Border.all(color: scheme.error.withValues(alpha: 0.45)),
      ),
      child: error != null
          ? Text(
              error,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error),
            )
          : Row(
              children: [
                Icon(
                  Icons.event_available_outlined,
                  color: scheme.primary,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '将于 ${formatScheduleTime(candidate!, now: now)} 开放',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '距离开放还有 ${formatCountdown(candidate.difference(now))}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) => LiveClock(
    builder: (context) {
      final now = widget.clock();
      final candidate = _candidate;
      final error = candidate == null
          ? '请输入有效时刻（时 0–23，分和秒 0–59）'
          : !candidate.isAfter(now)
          ? '所选时间已过，请调整为未来的日期或时刻'
          : null;

      void confirm() {
        // The selected second may have passed since the last clock tick.
        final picked = _candidate;
        if (picked == null || !picked.isAfter(widget.clock())) {
          setState(() {});
          return;
        }
        widget.onPick(picked);
      }

      return AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: const Text('设置开放时间'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _editor(now),
              const SizedBox(height: 16),
              _preview(now, candidate, error),
            ],
          ),
        ),
        actions: [
          if (widget.current != null)
            TextButton(
              onPressed: () => widget.onPick(null),
              child: const Text('清除定时'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: error == null ? confirm : null,
            child: const Text('确定'),
          ),
        ],
      );
    },
  );
}
