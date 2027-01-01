import '../src/rust/third_party/lnu_elytra.dart';
import '../src/rust/third_party/lnu_elytra/flutter.dart';

/// Classification of [SelectCourseResponse] for the auto-grab loop.
enum GrabOutcome {
  /// Selection confirmed by the SDK's success flag.
  success,

  /// A class is already selected, but this submission was not confirmed.
  alreadySelected,

  /// The course quota is exhausted. No fallback is needed in a pipeline.
  quotaReached,

  /// A temporary transport problem reported in a server response.
  networkError,

  /// Course selection is not open yet: keep polling at the user's interval.
  notOpen,

  /// The server is throttling requests: retry with a short backoff.
  rateLimited,

  /// A definitive refusal ends a pipeline task. Flat queues can keep polling.
  rejected,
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
    FErrorKind.converterError ||
    FErrorKind.cookieError => GrabErrorDisposition.fatal,
  };
}

extension SelectionResult on SelectCourseResponse {
  // Mirrors lnu-elytra's SelectCourseResponse::is_success(). The bridge
  // exposes the fields of the response, but not this Rust method.
  bool get isSuccess => flag == '1' || flag == '3' || flag == '6';
}

GrabOutcome classifyResponse(SelectCourseResponse r) {
  final msg = r.msg ?? '';
  if (msg.contains('未开放') || msg.contains('未开始')) return GrabOutcome.notOpen;
  if (msg.contains('频率过高') || msg.contains('操作频繁')) {
    return GrabOutcome.rateLimited;
  }
  if (msg.contains('网络异常') ||
      msg.contains('网络错误') ||
      msg.contains('请求超时') ||
      msg.contains('连接超时')) {
    return GrabOutcome.networkError;
  }
  if ((msg.contains('选课门次') &&
          (msg.contains('最高') || msg.contains('上限') || msg.contains('超限'))) ||
      msg.contains('超过体育分项') ||
      msg.contains('超过通识选修课')) {
    return GrabOutcome.quotaReached;
  }
  if (r.isSuccess) return GrabOutcome.success;
  if (msg.contains('只能选一个教学班')) return GrabOutcome.alreadySelected;
  return GrabOutcome.rejected;
}
