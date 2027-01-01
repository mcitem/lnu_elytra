import 'package:url_launcher/url_launcher.dart';

import 'toaster.dart';

enum AppLink {
  help('https://lnu-elytra.mcitem.net/'),
  github('https://github.com/mcitem/lnuElytra');

  const AppLink(this.url);
  final String url;

  Future<void> open() async {
    try {
      if (!await launchUrl(Uri.parse(url))) {
        toaster.error('无法打开链接');
      }
    } catch (_) {
      toaster.error('无法打开链接');
    }
  }
}
