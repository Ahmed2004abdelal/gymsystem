import 'package:dio/dio.dart';

import 'package:gymsystem/core/helper/app_log.dart';

import 'api_constants.dart';
import 'api_error_model.dart';

enum DataSource {
  noContent,
  badRequest,
  forbidden,
  unauthorised,
  notFound,
  internalServerError,
  connectTimeout,
  cancel,
  receiveTimeout,
  sendTimeout,
  cacheError,
  noInternetConnection,
  // apiLogicError,
  defaultError,
}

class ResponseCode {
  static const int success = 200; // success with data
  static const int noContent = 201; // success with no data (no content)
  static const int badRequest = 400; // failure, API rejected request
  static const int unauthorised = 401; // failure, user is not authorised
  static const int forbidden = 403; // failure, API rejected request
  static const int internalServerError = 500; // failure, crash in server side
  static const int notFound = 404; // failure, not found
  static const int apiLogicError = 422; // API, logic error local status code
  static const int connectTimeout = -1;
  static const int cancel = -2;
  static const int receiveTimeout = -3;
  static const int sendTimeout = -4;
  static const int cacheError = -5;
  static const int noInternetConnection = -6;
  static const int defaultError = -7;
}

class ResponseMessage {
  static const String noContent =
      ApiErrors.noContent; // success with no data (no content)
  static const String badRequest =
      ApiErrors.badRequestError; // failure, API rejected request
  static const String unauthorised =
      ApiErrors.unauthorizedError; // failure, user is not authorised
  static const String forbidden =
      ApiErrors.forbiddenError; // failure, API rejected request
  static const String internalServerError =
      ApiErrors.internalServerError; // failure, crash in server side
  static const String notFound = ApiErrors.notFoundError; // failure, not found

  // local status code
  static String connectTimeout = ApiErrors.timeoutError;
  static String cancel = ApiErrors.defaultError;
  static String receiveTimeout = ApiErrors.timeoutError;
  static String sendTimeout = ApiErrors.timeoutError;
  static String cacheError = ApiErrors.cacheError;
  static String noInternetConnection = ApiErrors.noInternetError;
  static String defaultError = ApiErrors.defaultError;
}

extension DataSourceExtension on DataSource {
  ApiErrorModel getFailure() {
    switch (this) {
      case DataSource.noContent:
        return ApiErrorModel(
          status: ResponseCode.noContent,
          title: ResponseMessage.noContent,
        );
      case DataSource.badRequest:
        return ApiErrorModel(
          status: ResponseCode.badRequest,
          title: ResponseMessage.badRequest,
        );
      case DataSource.forbidden:
        return ApiErrorModel(
          status: ResponseCode.forbidden,
          title: ResponseMessage.forbidden,
        );
      case DataSource.unauthorised:
        return ApiErrorModel(
          status: ResponseCode.unauthorised,
          title: ResponseMessage.unauthorised,
        );
      case DataSource.notFound:
        return ApiErrorModel(
          status: ResponseCode.notFound,
          title: ResponseMessage.notFound,
        );
      case DataSource.internalServerError:
        return ApiErrorModel(
          status: ResponseCode.internalServerError,
          title: ResponseMessage.internalServerError,
        );
      case DataSource.connectTimeout:
        return ApiErrorModel(
          status: ResponseCode.connectTimeout,
          title: ResponseMessage.connectTimeout,
        );
      case DataSource.cancel:
        return ApiErrorModel(
          status: ResponseCode.cancel,
          title: ResponseMessage.cancel,
        );
      case DataSource.receiveTimeout:
        return ApiErrorModel(
          status: ResponseCode.receiveTimeout,
          title: ResponseMessage.receiveTimeout,
        );
      case DataSource.sendTimeout:
        return ApiErrorModel(
          status: ResponseCode.sendTimeout,
          title: ResponseMessage.sendTimeout,
        );
      case DataSource.cacheError:
        return ApiErrorModel(
          status: ResponseCode.cacheError,
          title: ResponseMessage.cacheError,
        );
      case DataSource.noInternetConnection:
        return ApiErrorModel(
          status: ResponseCode.noInternetConnection,
          title: ResponseMessage.noInternetConnection,
        );
      case DataSource.defaultError:
        return ApiErrorModel(
          status: ResponseCode.defaultError,
          title: ResponseMessage.defaultError,
        );
    }
  }
}

class ErrorHandler implements Exception {
  late ApiErrorModel apiErrorModel;

  ErrorHandler.handle(dynamic error) {
    _logError(error);
    if (error is DioException) {
      // dio error so its an error from response of the API or from dio itself
      apiErrorModel = _handleError(error);
    } else {
      // default error
      apiErrorModel = DataSource.defaultError.getFailure();
    }
  }
}

ApiErrorModel _handleError(DioException error) {
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
      return DataSource.connectTimeout.getFailure();
    case DioExceptionType.sendTimeout:
      return DataSource.sendTimeout.getFailure();
    case DioExceptionType.receiveTimeout:
      return DataSource.receiveTimeout.getFailure();
    case DioExceptionType.cancel:
      return DataSource.cancel.getFailure();
    case DioExceptionType.connectionError:
      return DataSource.noInternetConnection.getFailure();
    case DioExceptionType.badCertificate:
      return DataSource.defaultError.getFailure();
    case DioExceptionType.badResponse:
    case DioExceptionType.unknown:
      return _parseResponseError(error);
    default:
      return DataSource.defaultError.getFailure();
  }
}

ApiErrorModel _parseResponseError(DioException error) {
  final statusCode = error.response?.statusCode;
  final data = error.response?.data;

  if (data is Map<String, dynamic>) {
    return ApiErrorModel.fromJson(data);
  }

  switch (statusCode) {
    case ResponseCode.badRequest:
      return DataSource.badRequest.getFailure();
    case ResponseCode.unauthorised:
      return DataSource.unauthorised.getFailure();
    case ResponseCode.forbidden:
      return DataSource.forbidden.getFailure();
    case ResponseCode.notFound:
      return DataSource.notFound.getFailure();
    case ResponseCode.internalServerError:
      return DataSource.internalServerError.getFailure();
    default:
      return DataSource.defaultError.getFailure();
  }
}

class ApiInternalStatus {
  static const int success = 0;
  static const int failure = 1;
}

/// بنسجّل السبب الحقيقي للخطأ في ملف اللوج (النوع والرسالة والرابط)،
/// لأن الرسالة اللي بتظهر للمستخدم ("Default Error") مش بتقول السبب.
void _logError(dynamic error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    // 4xx/5xx عادية (رفض من السيرفر) مش محتاجة تسجيل هنا.
    if (error.type == DioExceptionType.badResponse && status != null) return;
    AppLog.write(
      'API ERROR type=${error.type.name} status=$status '
      'uri=${error.requestOptions.uri} '
      'message=${error.message} inner=${error.error}',
    );
  } else {
    AppLog.write('ERROR (non-dio) ${error.runtimeType}: $error');
  }
}
