import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:gymsystem/core/helper/constants.dart';
import 'package:gymsystem/core/helper/shared_pref_helper.dart';
import 'package:gymsystem/core/networking/api_constants.dart';
import 'package:gymsystem/core/networking/api_service.dart';
import 'package:gymsystem/env.dart';
import 'package:gymsystem/features/login/data/models/login_response_model.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';

class DioFactory {
  DioFactory._();

  static Dio? dio;

  /// بيتنادى لما الـ refresh يفشل (وجّه المستخدم للـ login)
  static void Function()? onSessionExpired;

  /// بيسمح بالاتصال بسيرفر الـ API (بس) حتى لو الجهاز مش قادر يوثّق شهادته.
  /// ده بيحصل على أجهزة ويندوز القديمة اللي شهاداتها الجذرية ناقصة
  /// (CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate).
  /// الفحص العادي بيحصل الأول، والـ callback بيتنادى بس لو الفحص فشل،
  /// وبيوافق لو الدومين هو دومين الـ API بالظبط. أي دومين تاني بيترفض.
  static void trustApiHost(Dio d) {
    final apiHost = Uri.tryParse(Env.apiUrl)?.host ?? '';
    d.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.badCertificateCallback =
            (X509Certificate cert, String host, int port) =>
                apiHost.isNotEmpty && host == apiHost;
        return client;
      },
    );
  }

  static Dio getDio() {
    const timeOut = Duration(seconds: 30);
    // مهلة الاتصال قصيرة: لو مفيش نت نعرف في 5 ثواني ونكمل أوفلاين
    // بدل ما الريسيبشن يستنى 30 ثانية.
    const connectTimeOut = Duration(seconds: 5);

    if (dio == null) {
      dio = Dio()
        ..options.baseUrl = Env.apiUrl
        ..options.connectTimeout = connectTimeOut
        ..options.receiveTimeout = timeOut;
      trustApiHost(dio!);
      addDioInterceptor();
    }
    return dio!;
  }

  static void addDioInterceptor() {
    dio?.interceptors.add(_AuthInterceptor(dio!));
    dio?.interceptors.add(
      PrettyDioLogger(
        requestBody: true,
        requestHeader: true,
        responseHeader: true,
        responseBody: true,
      ),
    );
  }
}

class _AuthInterceptor extends QueuedInterceptor {
  final Dio _dio;
  _AuthInterceptor(this._dio);

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final token = await SharedPrefHelper.getSecuredString(
      SharedPrefKeys.userToken,
    );
    options.headers['Accept'] = 'application/json';
    if (token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final is401 = err.response?.statusCode == 401;
    final isAuthCall =
        err.requestOptions.path.contains(ApiConstants.login) ||
        err.requestOptions.path.contains(ApiConstants.refreshToken);

    if (!is401 || isAuthCall) return handler.next(err);

    final refreshToken = await SharedPrefHelper.getSecuredString(
      SharedPrefKeys.refreshToken,
    );
    if (refreshToken.isEmpty) {
      await _logout();
      return handler.next(err);
    }

    // لو request تاني سبقنا وجدد التوكن، استخدمه بدل ما نجدد تاني
    final currentToken = await SharedPrefHelper.getSecuredString(
      SharedPrefKeys.userToken,
    );
    final sentToken = err.requestOptions.headers['Authorization']
        ?.toString()
        .replaceFirst('Bearer ', '');
    if (currentToken.isNotEmpty && currentToken != sentToken) {
      return _retry(err, currentToken, handler);
    }

    try {
      // Dio نضيف من غير interceptors (بمهلة قصيرة عشان ما نعلّقش لو النت ضعيف)
      final refreshDio = Dio(
        BaseOptions(
          baseUrl: _dio.options.baseUrl,
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      DioFactory.trustApiHost(refreshDio);
      final api = ApiService(refreshDio);

      final res = await api.refreshToken(
        RefreshTokenModel(refreshToken: refreshToken),
      );

      await SharedPrefHelper.setSecuredString(
        SharedPrefKeys.userToken,
        res.token!,
      );
      await SharedPrefHelper.setSecuredString(
        SharedPrefKeys.refreshToken,
        res.refreshToken!,
      );

      return _retry(err, res.token!, handler);
    } on DioException catch (e) {
      // نخرّج المستخدم بس لو السيرفر رفض الـ refresh token فعلاً (منتهي/غلط).
      // أي مشكلة تانية (مفيش نت، timeout، خطأ 5xx مؤقت) ما تخرّجوش.
      final code = e.response?.statusCode;
      final rejected = code == 400 || code == 401 || code == 403;
      if (rejected) await _logout();
      return handler.next(err);
    } catch (_) {
      await _logout();
      return handler.next(err);
    }
  }

  Future<void> _retry(
    DioException err,
    String token,
    ErrorInterceptorHandler handler,
  ) async {
    try {
      final opts = err.requestOptions;
      opts.headers['Authorization'] = 'Bearer $token';
      final response = await _dio.fetch(opts);
      handler.resolve(response);
    } on DioException catch (e) {
      handler.next(e);
    }
  }

  Future<void> _logout() async {
    // التوكنز متخزنة في الـ secure storage، لازم تتمسح هي كمان
    // (قبل كده كان بيتمسح الـ SharedPreferences بس والتوكن القديم يفضل).
    await SharedPrefHelper.clearAllSecuredData();
    await SharedPrefHelper.clearAllData();
    DioFactory.onSessionExpired?.call();
  }
}
