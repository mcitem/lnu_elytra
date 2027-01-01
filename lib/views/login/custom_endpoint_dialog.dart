import 'package:material_ui/material_ui.dart';

class CustomEndpointDialog extends StatefulWidget {
  const CustomEndpointDialog({super.key, required this.initialUrl});

  final String initialUrl;

  @override
  State<CustomEndpointDialog> createState() => _CustomEndpointDialogState();
}

class _CustomEndpointDialogState extends State<CustomEndpointDialog> {
  late final TextEditingController _controller;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static String? _validateEndpoint(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return '请输入教务地址';

    final uri = Uri.tryParse(text);
    final scheme = uri?.scheme.toLowerCase();
    if (uri == null ||
        uri.host.isEmpty ||
        (scheme != 'http' && scheme != 'https')) {
      return '请输入 http:// 或 https:// 开头的地址';
    }
    return null;
  }

  void _submit() {
    if (_formKey.currentState?.validate() ?? false) {
      Navigator.pop(context, _controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('自定义地址'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: '教务地址',
            hintText: 'http://jw.lingnan.edu.cn',
          ),
          validator: _validateEndpoint,
          onFieldSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('确认')),
      ],
    );
  }
}
