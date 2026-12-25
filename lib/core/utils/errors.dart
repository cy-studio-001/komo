/// 用户可见的失败类型：包含可读 message 与技术 detail。
class KomoException implements Exception {
  KomoException(this.message, {this.detail, this.code});

  final String message;
  final String? detail;
  final String? code;

  @override
  String toString() => detail == null ? message : '$message ($detail)';
}

class FileMissingException extends KomoException {
  FileMissingException(this.path)
      : super(
          '文件已丢失或无法访问',
          detail: path,
          code: 'file_missing',
        );

  final String path;
}

class ParseException extends KomoException {
  ParseException(super.message, {this.path, super.detail, super.code});

  final String? path;
}

class RuleException extends KomoException {
  RuleException(
    super.message, {
    this.ruleName,
    this.sourceName,
    this.url,
    super.detail,
    super.code,
  });

  final String? ruleName;
  final String? sourceName;
  final String? url;

  String get pinpoint {
    final StringBuffer b = StringBuffer(message);
    if (ruleName != null) b.write(' · 规则:$ruleName');
    if (sourceName != null) b.write(' · 源:$sourceName');
    if (url != null) b.write('\n$url');
    return b.toString();
  }
}

class JsSandboxException extends KomoException {
  JsSandboxException(
    super.message, {
    this.stack,
    this.timedOut = false,
    super.detail,
  }) : super(code: timedOut ? 'js_timeout' : 'js_error');

  final String? stack;
  final bool timedOut;
}

class UnsupportedRuleException extends RuleException {
  UnsupportedRuleException(String engine, {super.ruleName, super.sourceName})
      : super(
          '不支持的规则引擎：$engine',
          detail: 'KOMO 当前未实现 $engine 求值。请改用 CSS / JSONPath / 正则 / JS 规则。',
          code: 'rule_unsupported',
        );
}

class NetworkException extends KomoException {
  NetworkException(
    super.message, {
    this.statusCode,
    this.url,
    this.elapsed,
    super.detail,
  }) : super(code: 'network');

  final int? statusCode;
  final String? url;
  final Duration? elapsed;
}
