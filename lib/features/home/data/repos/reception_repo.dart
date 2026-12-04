import 'dart:async';

import 'package:gymsystem/core/networking/api_error_handler.dart';
import 'package:gymsystem/core/networking/api_result.dart';
import 'package:gymsystem/core/networking/api_service.dart';
import 'package:gymsystem/core/offline/member_cache_refresh.dart';
import 'package:gymsystem/core/offline/offline_helper.dart';
import 'package:gymsystem/core/offline/offline_renewal.dart';
import 'package:gymsystem/core/offline/offline_store.dart';
import 'package:gymsystem/core/offline/pending_op.dart';
import 'package:gymsystem/features/home/data/models/daily_visitiror_model.dart';
import 'package:gymsystem/features/home/data/models/member_checkin_model.dart';
import 'package:gymsystem/features/home/data/models/member_logedin_request_model.dart';
import 'package:gymsystem/features/home/data/models/member_logedin_response_model.dart';
import 'package:gymsystem/features/home/data/models/member_renew_sub_model.dart';
import 'package:gymsystem/features/home/data/models/member_show_card_model.dart';
import 'package:gymsystem/features/home/data/models/session_response_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/gym_subscription_response_model.dart';

/// الـ repo ده بيشتغل أونلاين/أوفلاين:
/// - أونلاين: نفس السلوك القديم، وبنحفظ بطاقة العضو في الكاش.
/// - أوفلاين (مفيش اتصال): بنقرا من الكاش وبنحط العمليات في طابور يترفع بعدين.
class ReceptionRepo {
  final ApiService _apiService;
  final OfflineStore _store = OfflineStore.instance;

  ReceptionRepo(this._apiService);

  Future<ApiResult<MemberCheckintModel>> membersCheckinByCode(
    String memberCode,
  ) async {
    try {
      final response = await _apiService.membersCheckinByCode(memberCode);
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (!isOfflineFailure(handler)) return ApiResult.failure(handler);

      // أوفلاين: لو العضو في الكاش نكمّل عادي.
      final cached = await _store.cachedMember(memberCode);
      if (cached == null) {
        // الكاش اتحمّل قبل كده (فيه أعضاء): يبقى الكود ده مش متسجل فعلاً،
        // فنفتح شاشة تسجيل عضو جديد زي ما بيحصل أونلاين.
        if (_store.membersCount.value > 0) {
          return ApiResult.success(
            MemberCheckintModel(
              exists: false,
              memberCode: memberCode,
              message: 'كود غير مسجل (وضع أوفلاين)',
            ),
          );
        }
        // الكاش فاضي: ما نقدرش نعرف هل العضو موجود ولا لأ، فمنفتحش تسجيل
        // بالغلط (ممكن يكون عضو قديم والجهاز لسه ما سحبش بياناته).
        return ApiResult.failure(
          offlineError(
            'مفيش اتصال بالإنترنت، وبيانات المشتركين لسه ما اتحمّلتش على الجهاز. '
            'افتح التطبيق بنت مرة عشان تتحمّل.',
          ),
        );
      }
      return ApiResult.success(
        MemberCheckintModel(
          exists: true,
          message: 'وضع أوفلاين: بيانات محفوظة على الجهاز',
          memberId: cached.id,
          memberName: cached.name,
          memberCode: cached.code,
        ),
      );
    }
  }

  Future<ApiResult<MemberShowCardModel>> memberShowCard(
    String memberCode,
  ) async {
    try {
      final response = await _apiService.memberShowCard(memberCode);
      await _store.cacheMember(response);
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (isOfflineFailure(handler)) {
        final cached = await _store.cachedMember(memberCode);
        if (cached != null) return ApiResult.success(cached);
      }
      return ApiResult.failure(handler);
    }
  }

  Future<ApiResult<MemberLogedinResponseModel>> memberLogedin(
    String memberCode,
  ) async {
    try {
      final response = await _apiService.memberLogedin(
        MemberLogedinRequestModel(memberCode: memberCode),
      );
      // الحصة اتسجلت: نحدّث نسخة العضو على الجهاز (حصص/حالة) للاستخدام أوفلاين.
      unawaited(
        refreshMemberCache(_apiService, memberCode, attendanceDone: true),
      );
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (!isOfflineFailure(handler)) return ApiResult.failure(handler);

      final cached = await _store.cachedMember(memberCode);

      // اشتراك منتهي حسب آخر بيانات محفوظة: ما نسجلش حصة أوفلاين.
      final end = cached?.subscriptionEndDate;
      if (end != null && end.isBefore(DateTime.now().toUtc())) {
        return ApiResult.failure(
          offlineError(
            'اشتراك العضو منتهي (حسب آخر بيانات محفوظة). '
            'جدّد الاشتراك بعد رجوع النت.',
          ),
        );
      }

      // حصص خلصت حسب آخر بيانات محفوظة (وبعد خصم اللي اتسجل أوفلاين).
      // الباقات المفتوحة (totalSessions صفر أو فاضي) مش بتتأثر.
      final left = cached?.remainingSessions;
      final total = cached?.totalSessions;
      if (left != null && left <= 0 && total != null && total > 0) {
        return ApiResult.failure(
          offlineError(
            'حصص العضو خلصت (حسب آخر بيانات محفوظة). جدّد الاشتراك أولاً.',
          ),
        );
      }

      final now = DateTime.now().toUtc();
      await _store.enqueue(OpType.memberCheckin, {
        'memberCode': memberCode,
        'memberName': cached?.name,
      });

      // نحدّث الكاش محلياً عشان المسح التاني أوفلاين يشوف الحصص الصح.
      if (cached != null) {
        final sessions = cached.remainingSessions;
        await _store.cacheMember(
          cached.copyWith(
            remainingSessions: sessions == null
                ? null
                : (sessions - 1).clamp(0, sessions),
            lastAttendanceTime: now,
          ),
        );
      }

      return ApiResult.success(
        MemberLogedinResponseModel(
          id: -1,
          memberCode: memberCode,
          memberName: cached?.name ?? memberCode,
          packageNameAtCheckIn: cached?.packageName ?? '',
          trainerNameAtCheckIn: cached?.trainerName,
          statusAtCheckIn: 'Offline',
          checkInTime: now,
        ),
      );
    }
  }

  Future<ApiResult<List<MemberLogedinResponseModel>>> liveAttendance() async {
    try {
      final response = await _apiService.liveAttendance();
      return ApiResult.success(response);
    } catch (error) {
      return ApiResult.failure(ErrorHandler.handle(error));
    }
  }

  Future<ApiResult<SessionResponseModel>> sessionsCheckIn() async {
    try {
      final response = await _apiService.sessionsCheckIn();
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (!isOfflineFailure(handler)) return ApiResult.failure(handler);

      await _store.enqueue(OpType.dailySession, {});

      // نحدّث عدّاد زوار النهارده محلياً عشان الحصة الفردية تظهر على طول.
      var fee = 0.0;
      var count = 1;
      final nowUtc = DateTime.now().toUtc();
      try {
        final cached = await _store.cachedLookup('dailyVisitors');
        if (cached != null && cached.isNotEmpty) {
          final last = DailyVisitirorModel.fromJson(cached.first);
          fee = last.feePerVisitor;
          final d = last.date?.toLocal();
          final n = DateTime.now();
          final sameDay =
              d != null && d.year == n.year && d.month == n.month && d.day == n.day;
          count = (sameDay ? (last.visitorCount ?? 0) : 0) + 1;
        }
        await _store.cacheLookup('dailyVisitors', [
          DailyVisitirorModel(
            date: nowUtc,
            feePerVisitor: fee,
            visitorCount: count,
            totalRevenue: fee * count,
          ).toJson(),
        ]);
      } catch (_) {}

      return ApiResult.success(
        SessionResponseModel(
          id: -1,
          date: nowUtc,
          feePerVisitor: fee,
          visitorCount: count,
          totalRevenue: fee * count,
        ),
      );
    }
  }

  Future<ApiResult<GymSubscriptionResponseModel>> renewSubscription(
    int memberId,
  ) async {
    try {
      final response = await _apiService.renewSubscription(
        MemberRenewSubModel(memberId: memberId),
      );
      unawaited(refreshMemberCache(_apiService, response.memberCode));
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (!isOfflineFailure(handler)) return ApiResult.failure(handler);

      if (await hasPendingRenewal(memberId)) {
        return ApiResult.failure(
          offlineError(
            'تجديد العضو ده اتسجل بالفعل وفي انتظار الرفع. '
            'مش هينفع تجدد تاني لحد ما النت يرجع ويتزامن.'
          ),
        );
      }
      await _store.enqueue(OpType.renewSubscription, {'memberId': memberId});
      // تجديد نفس الاشتراك: نحدّث بيانات العضو المحفوظة عشان حصصه أوفلاين تشتغل.
      await applyRenewalToCache(memberId: memberId);
      final now = DateTime.now().toUtc();
      return ApiResult.success(
        GymSubscriptionResponseModel(
          id: -1,
          memberName: '',
          memberCode: '',
          packageName: '',
          paidAmount: 0,
          startDate: now,
          endDate: now,
          totalSessions: 0,
          remainingSessions: 0,
          status: 'Pending',
        ),
      );
    }
  }

  Future<ApiResult<DailyVisitirorModel>> dailyVisitorsToday() async {
    try {
      final response = await _apiService.dailyVisitorsToday();
      await _store.cacheLookup('dailyVisitors', [response.toJson()]);
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (isOfflineFailure(handler)) {
        final cached = await _store.cachedLookup('dailyVisitors');
        if (cached != null && cached.isNotEmpty) {
          return ApiResult.success(DailyVisitirorModel.fromJson(cached.first));
        }
      }
      return ApiResult.failure(handler);
    }
  }
}
