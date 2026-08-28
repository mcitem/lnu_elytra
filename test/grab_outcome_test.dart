import 'package:flutter_test/flutter_test.dart';
import 'package:lnu_elytra/models/grab_outcome.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra.dart';
import 'package:lnu_elytra/src/rust/third_party/lnu_elytra/flutter.dart';

void main() {
  test('successful response is terminal success', () {
    const response = SelectCourseResponse(flag: '1');

    expect(classifyResponse(response), GrabOutcome.success);
  });

  test('already selected response is treated as success', () {
    const response = SelectCourseResponse(flag: '0', msg: '一门课程只能选一个教学班，不可再选！');

    expect(classifyResponse(response), GrabOutcome.success);
    expect(isAlreadySelectedResponse(response), isTrue);
  });

  test('documented category limits stop retries', () {
    const messages = [
      '超过体育分项本学期本专业最高选课门次限制，不可选！',
      '超过通识选修课本学期本专业最高选课门次限制，不可选！',
    ];

    for (final message in messages) {
      final response = SelectCourseResponse(flag: '0', msg: message);
      expect(classifyResponse(response), GrabOutcome.giveUp);
    }
  });

  test('not-open response keeps the normal polling interval', () {
    const response = SelectCourseResponse(flag: '0', msg: '对不起，当前未开放选课！');

    expect(classifyResponse(response), GrabOutcome.notOpen);
  });

  test('rate-limit response uses throttled retries', () {
    const response = SelectCourseResponse(flag: '0', msg: '选课频率过高，请稍后重试！');

    expect(classifyResponse(response), GrabOutcome.rateLimited);
  });

  test('unknown response remains retryable', () {
    const response = SelectCourseResponse(flag: '0', msg: '请求耗时超过预期，请稍后重试');

    expect(classifyResponse(response), GrabOutcome.retry);
  });

  test('bridge errors have explicit retry dispositions', () {
    const expected = {
      FErrorKind.loginFailed: GrabErrorDisposition.loginExpired,
      FErrorKind.notyetStarted: GrabErrorDisposition.notOpen,
      FErrorKind.jxbNotFound: GrabErrorDisposition.noMatch,
      FErrorKind.reqwest: GrabErrorDisposition.networkError,
      FErrorKind.missing: GrabErrorDisposition.fatal,
      FErrorKind.rsa: GrabErrorDisposition.fatal,
      FErrorKind.urlParseError: GrabErrorDisposition.fatal,
      FErrorKind.base64Decode: GrabErrorDisposition.fatal,
      FErrorKind.cookieError: GrabErrorDisposition.fatal,
    };

    for (final entry in expected.entries) {
      expect(classifyGrabError(entry.key), entry.value);
    }
    expect(expected.keys, containsAll(FErrorKind.values));
  });
}
