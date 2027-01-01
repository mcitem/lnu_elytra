/// An available backend endpoint.
class Endpoint {
  final String label;
  final String url;
  const Endpoint(this.label, this.url);

  bool get isCsvpn => this == csvpnEndpoint;

  bool get supportsCsvpn => this == lnuEndpoint;

  Uri? get uri => Uri.tryParse(url);

  /// Credentials and cookies are protected in transit only over HTTPS.
  bool get isSecure => uri?.scheme.toLowerCase() == 'https';

  /// Display-friendly host/authority without userinfo.
  String get displayHost =>
      uri?.replace(userInfo: '').authority ?? url;

  @override
  bool operator ==(Object other) =>
      other is Endpoint && other.label == label && other.url == url;

  @override
  int get hashCode => Object.hash(label, url);
}

const lnuEndpoint = Endpoint('岭南师范学院', 'http://jw.lingnan.edu.cn');

const csvpnEndpoint = Endpoint(
  '岭南师范学院（CSVPN）',
  'https://csvpn.lingnan.edu.cn',
);

/// Preset endpoints offered in the selector, with HTTP as the default.
const List<Endpoint> kPresetEndpoints = [
  lnuEndpoint,
  csvpnEndpoint,
  // Endpoint('岭南师范学院IPV4', 'http://202.192.143.203'),
  // Endpoint('岭南师范学院HTTPS', 'https://jw.lingnan.edu.cn'),
  // Endpoint('广州商学院HTTPS', 'https://jwxt.gcc.edu.cn'),
  Endpoint('广州商学院', 'http://jwxt.gcc.edu.cn'),
];
