import 'package:material_ui/material_ui.dart';

import '../../components/step_choices.dart';
import '../../components/step_header.dart';
import '../../models/endpoint.dart';

enum LoginMode {
  password('账号密码登录'),
  web('网页登录'),
  csvpn('CSVPN 登录'),
  cookie('Cookie 登录');

  const LoginMode(this.title);
  final String title;
}

class ServerStep extends StatelessWidget {
  const ServerStep({
    super.key,
    required this.enabled,
    required this.onSelect,
    required this.onCustom,
  });

  final bool enabled;
  final ValueChanged<Endpoint> onSelect;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) {
    final schools = kPresetEndpoints.where((e) => !e.isCsvpn);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const StepHeader(title: '选择学校'),
        const SizedBox(height: 12),
        for (final ep in schools) ...[
          StepChoice(
            icon: Icons.school_outlined,
            title: ep.label,
            subtitle: ep.displayHost,
            enabled: enabled,
            onTap: () => onSelect(ep),
          ),
          const SizedBox(height: 10),
        ],
        StepChoice(
          icon: Icons.edit_outlined,
          title: '自定义地址',
          enabled: enabled,
          onTap: onCustom,
        ),
      ],
    );
  }
}

class LoginMethodStep extends StatelessWidget {
  const LoginMethodStep({
    super.key,
    required this.endpoint,
    required this.enabled,
    required this.webSupported,
    required this.onBack,
    required this.onSelect,
  });

  final Endpoint endpoint;
  final bool enabled;
  final bool webSupported;
  final VoidCallback onBack;
  final ValueChanged<LoginMode> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StepHeader(
          title: '选择登录方式',
          subtitle: endpoint.label,
          onBack: onBack,
          enabled: enabled,
        ),
        const SizedBox(height: 12),
        StepChoice(
          icon: Icons.person_outline,
          title: LoginMode.password.title,
          enabled: enabled,
          onTap: () => onSelect(LoginMode.password),
        ),
        if (webSupported) ...[
          const SizedBox(height: 10),
          StepChoice(
            icon: Icons.language_outlined,
            title: LoginMode.web.title,
            enabled: enabled,
            onTap: () => onSelect(LoginMode.web),
          ),
          if (endpoint.supportsCsvpn) ...[
            const SizedBox(height: 10),
            StepChoice(
              icon: Icons.vpn_lock_outlined,
              title: LoginMode.csvpn.title,
              enabled: enabled,
              onTap: () => onSelect(LoginMode.csvpn),
            ),
          ],
        ],
        const SizedBox(height: 10),
        StepChoice(
          icon: Icons.cookie_outlined,
          title: LoginMode.cookie.title,
          enabled: enabled,
          onTap: () => onSelect(LoginMode.cookie),
        ),
      ],
    );
  }
}
