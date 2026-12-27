/// Unified result/error contract used by every service.
///
/// Every failure maps to `{ success: false, errorCode, message, debugContext }`.
library;

enum ErrorCode {
  storage('ERR_STORAGE_IO'),
  importFormat('ERR_IMPORT_FORMAT'),
  importTooLarge('ERR_IMPORT_TOO_LARGE'),
  importEmpty('ERR_IMPORT_EMPTY'),
  export('ERR_EXPORT_FAILED'),
  network('ERR_NETWORK_TIMEOUT'),
  aiKey('ERR_AI_KEY'),
  aiQuota('ERR_AI_QUOTA'),
  aiResponse('ERR_AI_RESPONSE'),
  bookFile('ERR_BOOK_FILE'),
  speech('ERR_SPEECH_UNAVAILABLE'),
  update('ERR_UPDATE_FAILED');

  const ErrorCode(this.code);
  final String code;
}

class AppError {
  const AppError(this.errorCode, this.message, [this.debugContext = const {}]);
  final ErrorCode errorCode;

  /// User-friendly Arabic text; also the translation key.
  final String message;
  final Map<String, Object?> debugContext;

  Map<String, Object?> toJson() => {
        'success': false,
        'errorCode': errorCode.code,
        'message': message,
        'debugContext': debugContext,
      };

  @override
  String toString() => 'AppError(${errorCode.code}: $message, $debugContext)';
}

class AppException implements Exception {
  const AppException(this.error);
  final AppError error;
  @override
  String toString() => error.toString();
}

Never fail(ErrorCode code, String message, [Map<String, Object?> context = const {}]) =>
    throw AppException(AppError(code, message, context));

sealed class Result<T> {
  const Result();
  T? get valueOrNull => switch (this) { Ok<T>(:final value) => value, Err<T>() => null };
  AppError? get errorOrNull => switch (this) { Ok<T>() => null, Err<T>(:final error) => error };
}

final class Ok<T> extends Result<T> {
  const Ok(this.value);
  final T value;
}

final class Err<T> extends Result<T> {
  const Err(this.error);
  final AppError error;
}

/// Runs [body]; anything thrown becomes an [Err].
Future<Result<T>> guard<T>(ErrorCode code, String message, Future<T> Function() body) async {
  try {
    return Ok(await body());
  } on AppException catch (e) {
    return Err(e.error);
  } catch (e, st) {
    return Err(AppError(code, message, {
      'exception': '$e',
      'stack': st.toString().split('\n').take(6).join('\n'),
    }));
  }
}
