import 'package:material_ui/material_ui.dart';

import '../../services/session.dart';
import '../../services/toaster.dart';
import '../../src/rust/third_party/lnu_elytra/flutter.dart';

class RecheckSelectionButton extends StatefulWidget {
  const RecheckSelectionButton({super.key});

  @override
  State<RecheckSelectionButton> createState() => _RecheckSelectionButtonState();
}

class _RecheckSelectionButtonState extends State<RecheckSelectionButton> {
  bool _checking = false;

  Future<void> _recheck() async {
    if (_checking) return;
    final client = session.client;
    setState(() => _checking = true);
    try {
      await session.reinit();
      if (identical(client, session.client)) toaster.success('选课已开放');
    } on FError catch (e) {
      if (!identical(client, session.client)) return;
      if (e.kind == FErrorKind.loginFailed) {
        toaster.error(session.expiredMessage);
        session.logout();
      } else if (e.kind == FErrorKind.notyetStarted) {
        toaster.info('选课仍未开放');
      } else {
        toaster.error('检测失败，请稍后重试');
      }
    } catch (_) {
      if (mounted && identical(client, session.client)) {
        toaster.error('检测失败，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = _checking
        ? const SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.refresh, size: 16);
    return TextButton.icon(
      onPressed: _checking ? null : _recheck,
      icon: icon,
      label: const Text('重新检测'),
    );
  }
}
