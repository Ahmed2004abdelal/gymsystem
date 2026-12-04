import 'package:gymsystem/core/networking/api_error_handler.dart';
import 'package:gymsystem/core/networking/api_error_model.dart';

/// true لو الفشل سببه إن الطلب ما وصلش للسيرفر أصلاً (مفيش نت / مفيش اتصال).
/// بنستبعد receive/send timeout عمداً: ممكن السيرفر يكون استلم الطلب،
/// فلو اتحط في الطابور ممكن يتسجل مرتين.
bool isOfflineFailure(ErrorHandler handler) {
  final status = handler.apiErrorModel.status;
  return status == ResponseCode.noInternetConnection ||
      status == ResponseCode.connectTimeout;
}

/// خطأ بنبنيه إحنا محلياً برسالة عربي (مش جاي من السيرفر).
ErrorHandler offlineError(String message) {
  final handler = ErrorHandler.handle(null);
  handler.apiErrorModel = ApiErrorModel(
    title: message,
    message: message,
    status: ResponseCode.badRequest,
  );
  return handler;
}
