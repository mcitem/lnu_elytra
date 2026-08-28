import '../src/rust/third_party/lnu_elytra.dart';
import '../src/rust/third_party/lnu_elytra/flutter.dart';

/// Classification of [SelectCourseResponse] for the auto-grab loop.
enum GrabOutcome {
  /// Course selected successfully (or already selected): stop trying this keyword.
  success,

  /// Hard limit reached: give up on this keyword.
  giveUp,

  /// Course selection is not open yet: keep polling at the user's interval.
  notOpen,

  /// The server is throttling requests: retry with a short backoff.
  rateLimited,

  /// Other transient response: keep polling at the user's interval.
  retry,
}

/// How the auto-grab worker should react to a bridge error.
enum GrabErrorDisposition {
  loginExpired,
  notOpen,
  noMatch,
  networkError,
  fatal,
}

GrabErrorDisposition classifyGrabError(FErrorKind kind) {
  return switch (kind) {
    FErrorKind.loginFailed => GrabErrorDisposition.loginExpired,
    FErrorKind.notyetStarted => GrabErrorDisposition.notOpen,
    FErrorKind.jxbNotFound => GrabErrorDisposition.noMatch,
    FErrorKind.reqwest => GrabErrorDisposition.networkError,
    FErrorKind.missing ||
    FErrorKind.rsa ||
    FErrorKind.urlParseError ||
    FErrorKind.base64Decode ||
    FErrorKind.cookieError => GrabErrorDisposition.fatal,
  };
}

/// Whether a response means that another teaching class for this course was
/// already selected.
bool isAlreadySelectedResponse(SelectCourseResponse response) =>
    response.flag != '1' && (response.msg ?? '').contains('只能选一个教学班');

GrabOutcome classifyResponse(SelectCourseResponse r) {
  if (r.flag == '1') return GrabOutcome.success;
  final msg = r.msg ?? '';
  // "Only one class can be selected per course, cannot select again!" -> already has a class, treat as success.
  if (isAlreadySelectedResponse(r)) return GrabOutcome.success;
  // Only the documented per-category course limits are terminal. Avoid using
  // a broad "超过" match because unrelated server messages may contain it.
  if (msg.contains('超过体育分项') || msg.contains('超过通识选修课')) {
    return GrabOutcome.giveUp;
  }
  if (msg.contains('未开放选课') || msg.contains('选课未开放')) {
    return GrabOutcome.notOpen;
  }
  if (msg.contains('频率过高') || msg.contains('操作频繁')) {
    return GrabOutcome.rateLimited;
  }
  return GrabOutcome.retry;
}
