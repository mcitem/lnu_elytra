import 'package:material_ui/material_ui.dart';

import '../../services/web_login.dart';

class PasswordFields extends StatefulWidget {
  const PasswordFields({
    super.key,
    required this.username,
    required this.password,
    required this.enabled,
    required this.onUsernameChanged,
    required this.onPasswordChanged,
    required this.onSubmit,
  });

  final TextEditingController username;
  final TextEditingController password;
  final bool enabled;
  final VoidCallback onUsernameChanged;
  final VoidCallback onPasswordChanged;
  final VoidCallback onSubmit;

  @override
  State<PasswordFields> createState() => _PasswordFieldsState();
}

class _PasswordFieldsState extends State<PasswordFields> {
  bool _showPassword = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TextField(
          controller: widget.username,
          autocorrect: false,
          onChanged: (_) => widget.onUsernameChanged(),
          enabled: widget.enabled,
          decoration: const InputDecoration(
            labelText: '账号',
            prefixIcon: Icon(Icons.person_outline, size: 20),
          ),
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: widget.password,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => widget.onPasswordChanged(),
          enabled: widget.enabled,
          obscureText: !_showPassword,
          decoration: InputDecoration(
            labelText: '密码',
            prefixIcon: const Icon(Icons.lock_outline, size: 20),
            suffixIcon: IconButton(
              tooltip: _showPassword ? '隐藏密码' : '显示密码',
              onPressed: !widget.enabled
                  ? null
                  : () => setState(() => _showPassword = !_showPassword),
              icon: Icon(
                _showPassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 20,
              ),
            ),
          ),
          onSubmitted: (_) {
            if (widget.enabled) widget.onSubmit();
          },
        ),
      ],
    );
  }
}

class CookieFields extends StatelessWidget {
  const CookieFields({
    super.key,
    required this.controller,
    required this.enabled,
    required this.canUseCsvpn,
    required this.useCsvpnCookie,
    required this.onModeChanged,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final bool enabled;
  final bool canUseCsvpn;
  final bool useCsvpnCookie;
  final ValueChanged<bool> onModeChanged;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final isCsvpn = canUseCsvpn && useCsvpnCookie;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canUseCsvpn) ...[
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('默认')),
              ButtonSegment(value: true, label: Text('CSVPN')),
            ],
            selected: {useCsvpnCookie},
            onSelectionChanged: !enabled
                ? null
                : (selection) => onModeChanged(selection.single),
          ),
          const SizedBox(height: 16),
        ],
        TextField(
          controller: controller,
          enabled: enabled,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'Cookie',
            hintText: isCsvpn
                ? 'wengine_vpn_ticket=...; JSESSIONID=...'
                : 'JSESSIONID=...; X-LB=...',
            prefixIcon: const Icon(Icons.cookie_outlined, size: 20),
          ),
          onSubmitted: (_) {
            if (enabled) onSubmit();
          },
        ),
      ],
    );
  }
}

class WebLoginInstructions extends StatelessWidget {
  const WebLoginInstructions({
    super.key,
    required this.isCsvpn,
    required this.webLogin,
  });

  final bool isCsvpn;
  final WebLogin webLogin;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ValueListenableBuilder<String>(
          valueListenable: webLogin.status,
          builder: (_, text, _) =>
              Semantics(liveRegion: true, child: Text(text)),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            if (isCsvpn)
              TextButton(
                onPressed: webLogin.enterTeaching,
                child: const Text('进入教务'),
              ),
            TextButton(onPressed: webLogin.sync, child: const Text('重新检测')),
            TextButton(onPressed: webLogin.close, child: const Text('取消')),
          ],
        ),
      ],
    );
  }
}
