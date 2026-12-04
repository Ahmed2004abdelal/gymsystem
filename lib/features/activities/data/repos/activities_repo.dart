import 'dart:async';

import 'package:gymsystem/core/networking/api_error_handler.dart';
import 'package:gymsystem/core/networking/api_result.dart';
import 'package:gymsystem/core/networking/api_service.dart';
import 'package:gymsystem/core/offline/member_cache_refresh.dart';
import 'package:gymsystem/core/offline/offline_activities.dart';
import 'package:gymsystem/core/offline/offline_helper.dart';
import 'package:gymsystem/core/offline/offline_store.dart';
import 'package:gymsystem/core/offline/pending_op.dart';
import 'package:gymsystem/features/activities/data/models/activity_checkin_request_model.dart';
import 'package:gymsystem/features/activities/data/models/activity_checkin_response_model.dart';
import 'package:gymsystem/features/activities/data/models/make_activity_sub_request_model.dart';
import 'package:gymsystem/features/activities/data/models/make_activity_sub_response_model.dart';
import 'package:gymsystem/features/activities/data/models/member_activity_logedin_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/activities_model.dart';

class ActivitiesRepo {
  final ApiService _apiService;
  final OfflineStore _store = OfflineStore.instance;

  ActivitiesRepo(this._apiService);

  static const _activitiesKey = 'activities';

  Future<ApiResult<List<ActivitiesModel>>> getAvailableActivities() async {
    try {
      final response = await _apiService.getAvailableActivities();
      await _store.cacheLookup(
        _activitiesKey,
        response.map((e) => e.toJson()).toList(),
      );
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (isOfflineFailure(handler)) {
        final cached = await _store.cachedLookup(_activitiesKey);
        if (cached != null) {
          return ApiResult.success(
            cached.map(ActivitiesModel.fromJson).toList(),
          );
        }
      }
      return ApiResult.failure(handler);
    }
  }

  Future<ActivitiesModel?> _cachedActivity(int id) async {
    final cached = await _store.cachedLookup(_activitiesKey);
    if (cached == null) return null;
    for (final a in cached) {
      if (a['id'] == id) return ActivitiesModel.fromJson(a);
    }
    return null;
  }

  Future<ApiResult<ActivityCheckinResponseModel>> activitiesCheckin(
    ActivityCheckinRequestModel activityCheckinRequestModel,
  ) async {
    try {
      final response = await _apiService.activitiesCheckin(
        activityCheckinRequestModel,
      );
      unawaited(_refreshActivities(activityCheckinRequestModel.memberCode));
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (!isOfflineFailure(handler)) return ApiResult.failure(handler);

      final code = activityCheckinRequestModel.memberCode;
      final activityId = activityCheckinRequestModel.activityId;
      final member = await _store.cachedMember(code);
      final activity = await _cachedActivity(activityId);

      // مشترك؟ منتهي؟ حصصه خلصت؟ (حسب آخر بيانات محفوظة على الجهاز)
      final blocker = await OfflineActivities.checkinBlocker(code, activityId);
      if (blocker != null) return ApiResult.failure(offlineError(blocker));

      await _store.enqueue(OpType.activityCheckin, {
        'memberCode': code,
        'activityId': activityId,
        'memberName': member?.name,
      });
      await OfflineActivities.applyCheckin(code, activityId);

      return ApiResult.success(
        ActivityCheckinResponseModel(
          id: -1,
          memberCode: code,
          memberName: member?.name ?? code,
          activityName: activity?.name ?? '',
          checkInTime: DateTime.now().toUtc(),
          message: 'تم تسجيل الحضور (أوفلاين) وهيترفع للسيرفر لما النت يرجع',
        ),
      );
    }
  }

  Future<ApiResult<MakeActivitySubResponseModel>> makeActivitySubscription(
    MakeActivitySubRequestModel makeActivitySubRequestModel,
  ) async {
    final memberId = makeActivitySubRequestModel.memberId;

    // عضو اتسجل أوفلاين (id مؤقت سالب): لازم الاشتراك يستنى لحد ما العضو يترفع.
    if (memberId >= 0) {
      try {
        final response = await _apiService.activitiesSubscriptions(
          makeActivitySubRequestModel,
        );
        unawaited(_refreshAfterSubscription(memberId));
        return ApiResult.success(response);
      } catch (error) {
        final handler = ErrorHandler.handle(error);
        if (!isOfflineFailure(handler)) return ApiResult.failure(handler);
      }
    }

    final activity = await _cachedActivity(
      makeActivitySubRequestModel.activityId,
    );
    // نفس الاشتراك لسه في الطابور: ما نسجّلهوش مرتين.
    if (await OfflineActivities.hasPendingSubscription(
      memberId,
      makeActivitySubRequestModel.activityId,
    )) {
      return ApiResult.failure(
        offlineError(
          'اشتراك العضو في النشاط ده اتسجل بالفعل وفي انتظار الرفع. '
          'مش هينفع تسجله تاني لحد ما النت يرجع ويتزامن.',
        ),
      );
    }

    await _store.enqueue(OpType.activitySubscription, {
      'memberId': memberId,
      'activityId': makeActivitySubRequestModel.activityId,
    });
    // نحدّث اشتراكات العضو المحفوظة عشان تظهر في الاستقبال والبحث أوفلاين.
    if (activity != null) {
      await OfflineActivities.applySubscription(
        memberId: memberId,
        activity: activity,
      );
    }
    final member = await _store.cachedMemberById(memberId);

    final now = DateTime.now().toUtc();
    return ApiResult.success(
      MakeActivitySubResponseModel(
        id: -1,
        memberName: member?.name ?? '',
        activityName: activity?.name ?? '',
        activitySchedule: activity?.schedule ?? '',
        paidAmount: activity?.price ?? 0,
        startDate: now,
        endDate: now.add(Duration(days: activity?.durationDays ?? 0)),
        totalSessions: activity?.maxSessions ?? 0,
        remainingSessions: activity?.maxSessions ?? 0,
        status: 'Pending',
      ),
    );
  }

  Future<ApiResult<List<MemberActivityLogedinModel>>>
  memberActivitiesAttendance(String memberCode) async {
    try {
      final response = await _apiService.memberActivitiesAttendance(memberCode);
      await OfflineActivities.save(memberCode, response);
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (isOfflineFailure(handler)) {
        // أوفلاين: اشتراكات الأنشطة المحفوظة على الجهاز (شاملة اللي اتسجل أوفلاين).
        final cached = await OfflineActivities.load(memberCode);
        if (cached != null) return ApiResult.success(cached);

        final member = await _store.cachedMember(memberCode);
        final names = member?.activityNames;
        // عضو جديد اتسجل أوفلاين، أو بطاقته بتقول مفيش أنشطة: القايمة فاضية فعلاً.
        if (member != null &&
            (member.id < 0 || (names != null && names.isEmpty))) {
          return ApiResult.success(const <MemberActivityLogedinModel>[]);
        }
      }
      return ApiResult.failure(handler);
    }
  }

  /// تحديث نسخة الأنشطة المحفوظة من السيرفر (بدون ما نأثر على الشاشة لو فشل).
  Future<void> _refreshActivities(String memberCode) async {
    try {
      final list = await _apiService.memberActivitiesAttendance(memberCode);
      await OfflineActivities.save(memberCode, list);
    } catch (_) {}
  }

  Future<void> _refreshAfterSubscription(int memberId) async {
    final member = await _store.cachedMemberById(memberId);
    if (member == null) return;
    await _refreshActivities(member.code);
    await refreshMemberCache(_apiService, member.code);
  }
}
