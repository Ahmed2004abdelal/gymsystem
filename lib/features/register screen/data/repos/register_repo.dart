// import 'package:flutter/material.dart';
// import 'package:gymsystem/core/networking/api_error_handler.dart';
// import 'package:gymsystem/core/networking/api_result.dart';
// import 'package:gymsystem/core/networking/api_service.dart';
// import 'package:gymsystem/features/register%20screen/data/models/activities_model.dart';
// import 'package:gymsystem/features/register%20screen/data/models/create_member_model.dart';
// import 'package:gymsystem/features/register%20screen/data/models/gym_subscription_model.dart';
// import 'package:gymsystem/features/register%20screen/data/models/gym_subscription_response_model.dart';
// import 'package:gymsystem/features/register%20screen/data/models/member_details_model.dart';
// import 'package:gymsystem/features/register%20screen/data/models/package_model.dart';
// import 'package:gymsystem/features/register%20screen/data/models/trainers_model.dart';

// class RegisterRepo {
//   final ApiService _apiService;
//   RegisterRepo(this._apiService);

//   Future<ApiResult<List<TrainersModel>>> getAvailableTrainers(int gymId) async {
//     try {
//       final response = await _apiService.getAvailableTrainers(gymId);
//       return ApiResult.success(response);
//     } catch (error, st) {
//       debugPrint('getAvailableTrainers: $error\n$st');
//       return ApiResult.failure(ErrorHandler.handle(error));
//     }
//   }

//   Future<ApiResult<List<PackageModel>>> getAvailablePackages(int gymId) async {
//     try {
//       final response = await _apiService.getAvailablePackages(gymId);
//       return ApiResult.success(response);
//     } catch (error, st) {
//       debugPrint('getAvailablePackages: $error\n$st');
//       return ApiResult.failure(ErrorHandler.handle(error));
//     }
//   }

//   Future<ApiResult<GymSubscriptionResponseModel>> createNewSubscription(
//     GymSubscriptionModel gymSubscriptionModel,
//   ) async {
//     try {
//       final response = await _apiService.createNewSubscription(
//         gymSubscriptionModel,
//       );
//       return ApiResult.success(response);
//     } catch (error) {
//       return ApiResult.failure(ErrorHandler.handle(error));
//     }
//   }

//   Future<ApiResult<MemberDetailsModel>> createNewMember(
//     CreateMemberModel createMemberModel,
//   ) async {
//     try {
//       final response = await _apiService.createNewMember(createMemberModel);
//       return ApiResult.success(response);
//     } catch (error) {
//       return ApiResult.failure(ErrorHandler.handle(error));
//     }
//   }
// }

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gymsystem/core/networking/api_error_handler.dart';
import 'package:gymsystem/core/networking/api_result.dart';
import 'package:gymsystem/core/networking/api_service.dart';
import 'package:gymsystem/core/offline/member_cache_refresh.dart';
import 'package:gymsystem/core/offline/offline_activities.dart';
import 'package:gymsystem/core/offline/offline_helper.dart';
import 'package:gymsystem/core/offline/offline_renewal.dart';
import 'package:gymsystem/core/offline/offline_store.dart';
import 'package:gymsystem/core/offline/pending_op.dart';
import 'package:gymsystem/features/activities/data/models/make_activity_sub_request_model.dart';
import 'package:gymsystem/features/activities/data/models/make_activity_sub_response_model.dart';
import 'package:gymsystem/features/home/data/models/member_show_card_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/activities_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/create_member_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/gym_subscription_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/gym_subscription_response_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/member_details_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/package_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/trainers_model.dart';

/// تسجيل الأعضاء والاشتراكات بيشتغل أونلاين/أوفلاين:
/// - الباقات/المدربين/الأنشطة بتتخزن محلياً وبتتقرا من الكاش لو مفيش نت.
/// - عضو جديد أوفلاين بياخد id مؤقت (سالب) وبيتحط في الطابور.
/// - أي اشتراك لعضو id بتاعه مؤقت بيستنى في الطابور لحد ما العضو يترفع.
class RegisterRepo {
  final ApiService _apiService;
  final OfflineStore _store = OfflineStore.instance;

  RegisterRepo(this._apiService);

  static const _activitiesKey = 'activities';
  static String _packagesKey(int gender) => 'packages_$gender';
  static String _trainersKey(int gender) => 'trainers_$gender';

  Future<ApiResult<List<TrainersModel>>> getAvailableTrainers(int gymId) async {
    try {
      final response = await _apiService.getAvailableTrainers(gymId);
      await _store.cacheLookup(
        _trainersKey(gymId),
        response.map((e) => e.toJson()).toList(),
      );
      return ApiResult.success(response);
    } catch (error, st) {
      debugPrint('getAvailableTrainers: $error\n$st');
      final handler = ErrorHandler.handle(error);
      if (isOfflineFailure(handler)) {
        final cached = await _store.cachedLookup(_trainersKey(gymId));
        if (cached != null) {
          return ApiResult.success(
            cached.map(TrainersModel.fromJson).toList(),
          );
        }
      }
      return ApiResult.failure(handler);
    }
  }

  Future<ApiResult<List<PackageModel>>> getAvailablePackages(int gymId) async {
    try {
      final response = await _apiService.getAvailablePackages(gymId);
      await _store.cacheLookup(
        _packagesKey(gymId),
        response.map((e) => e.toJson()).toList(),
      );
      return ApiResult.success(response);
    } catch (error, st) {
      debugPrint('getAvailablePackages: $error\n$st');
      final handler = ErrorHandler.handle(error);
      if (isOfflineFailure(handler)) {
        final cached = await _store.cachedLookup(_packagesKey(gymId));
        if (cached != null) {
          return ApiResult.success(
            cached.map(PackageModel.fromJson).toList(),
          );
        }
      }
      return ApiResult.failure(handler);
    }
  }

  /// نفس الاستدعاء اللي في ActivitiesRepo.
  /// لو الـ endpoint بياخد gender في الـ ApiService عندك مرّره هنا: getAvailableActivities(gender).
  Future<ApiResult<List<ActivitiesModel>>> getAvailableActivities(
    int gender,
  ) async {
    try {
      final response = await _apiService.getAvailableActivities();
      await _store.cacheLookup(
        _activitiesKey,
        response.map((e) => e.toJson()).toList(),
      );
      return ApiResult.success(response);
    } catch (error, st) {
      debugPrint('getAvailableActivities: $error\n$st');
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

  Future<PackageModel?> _cachedPackage(int id) async {
    for (final gender in const [1, 2]) {
      final cached = await _store.cachedLookup(_packagesKey(gender));
      if (cached == null) continue;
      for (final p in cached) {
        if (p['id'] == id) return PackageModel.fromJson(p);
      }
    }
    return null;
  }

  Future<ActivitiesModel?> _cachedActivity(int id) async {
    final cached = await _store.cachedLookup(_activitiesKey);
    if (cached == null) return null;
    for (final a in cached) {
      if (a['id'] == id) return ActivitiesModel.fromJson(a);
    }
    return null;
  }

  Future<ApiResult<GymSubscriptionResponseModel>> createNewSubscription(
    GymSubscriptionModel gymSubscriptionModel,
  ) async {
    // عضو اتسجل أوفلاين (id مؤقت سالب): الاشتراك لازم يستنى في الطابور.
    if (gymSubscriptionModel.memberId >= 0) {
      try {
        final response = await _apiService.createNewSubscription(
          gymSubscriptionModel,
        );
        unawaited(refreshMemberCache(_apiService, response.memberCode));
        return ApiResult.success(response);
      } catch (error) {
        final handler = ErrorHandler.handle(error);
        if (!isOfflineFailure(handler)) return ApiResult.failure(handler);
      }
    }

    final package = await _cachedPackage(gymSubscriptionModel.packageId);
    if (await hasPendingRenewal(gymSubscriptionModel.memberId)) {
      return ApiResult.failure(
        offlineError(
          'تجديد العضو ده اتسجل بالفعل وفي انتظار الرفع. '
            'مش هينفع تجدد تاني لحد ما النت يرجع ويتزامن.'
        ),
      );
    }
    await _store.enqueue(OpType.gymSubscription, {
      'memberId': gymSubscriptionModel.memberId,
      'packageId': gymSubscriptionModel.packageId,
      'trainerId': gymSubscriptionModel.trainerId,
    });
    // نحدّث بيانات العضو المحفوظة (عضو جديد أو اشتراكه منتهي)
    // عشان حصصه أوفلاين تشتغل على طول.
    await applyRenewalToCache(
      memberId: gymSubscriptionModel.memberId,
      package: package,
      trainerId: gymSubscriptionModel.trainerId,
    );

    final now = DateTime.now().toUtc();
    return ApiResult.success(
      GymSubscriptionResponseModel(
        id: -1,
        memberName: '',
        memberCode: '',
        packageName: package?.name ?? '',
        paidAmount: package?.price ?? 0,
        startDate: now,
        endDate: now.add(Duration(days: package?.durationDays ?? 0)),
        totalSessions: package?.maxSessions ?? 0,
        remainingSessions: package?.maxSessions ?? 0,
        status: 'Pending',
      ),
    );
  }

  Future<ApiResult<MakeActivitySubResponseModel>> createActivitySubscription(
    MakeActivitySubRequestModel model,
  ) async {
    if (model.memberId >= 0) {
      try {
        final response = await _apiService.activitiesSubscriptions(model);
        unawaited(_refreshMemberActivities(model.memberId));
        return ApiResult.success(response);
      } catch (error, st) {
        debugPrint('createActivitySubscription: $error\n$st');
        final handler = ErrorHandler.handle(error);
        if (!isOfflineFailure(handler)) return ApiResult.failure(handler);
      }
    }

    final activity = await _cachedActivity(model.activityId);

    // نفس الاشتراك لسه في الطابور: ما نسجّلهوش مرتين.
    if (await OfflineActivities.hasPendingSubscription(
      model.memberId,
      model.activityId,
    )) {
      return ApiResult.failure(
        offlineError(
          'اشتراك العضو في النشاط ده اتسجل بالفعل وفي انتظار الرفع. '
          'مش هينفع تسجله تاني لحد ما النت يرجع ويتزامن.',
        ),
      );
    }

    await _store.enqueue(OpType.activitySubscription, {
      'memberId': model.memberId,
      'activityId': model.activityId,
    });
    // نحدّث اشتراكات العضو المحفوظة عشان النشاط يظهر في الاستقبال أوفلاين.
    if (activity != null) {
      await OfflineActivities.applySubscription(
        memberId: model.memberId,
        activity: activity,
      );
    }
    final cachedMember = await _store.cachedMemberById(model.memberId);

    final now = DateTime.now().toUtc();
    return ApiResult.success(
      MakeActivitySubResponseModel(
        id: -1,
        memberName: cachedMember?.name ?? '',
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

  /// بعد اشتراك نشاط أونلاين: نحدّث نسخة الأنشطة والبطاقة المحفوظة.
  Future<void> _refreshMemberActivities(int memberId) async {
    try {
      final member = await _store.cachedMemberById(memberId);
      if (member == null) return;
      final list = await _apiService.memberActivitiesAttendance(member.code);
      await OfflineActivities.save(member.code, list);
      await refreshMemberCache(_apiService, member.code);
    } catch (_) {}
  }

  Future<ApiResult<MemberDetailsModel>> createNewMember(
    CreateMemberModel createMemberModel,
  ) async {
    try {
      final response = await _apiService.createNewMember(createMemberModel);
      // عضو جديد اتسجل أونلاين: نخزّنه على الجهاز عشان يتمسح أوفلاين بعد كده.
      unawaited(
        refreshMemberCache(_apiService, response.code, row: response.toJson()),
      );
      return ApiResult.success(response);
    } catch (error) {
      final handler = ErrorHandler.handle(error);
      if (!isOfflineFailure(handler)) return ApiResult.failure(handler);

      // الكاش فيه كل الأعضاء المعروفين، فنمنع تكرار الكود قبل ما نحفظه.
      final existing = await _store.cachedMember(createMemberModel.code);
      if (existing != null) {
        return ApiResult.failure(
          offlineError('الكود ${createMemberModel.code} مستخدم لعضو تاني.'),
        );
      }

      // id مؤقت سالب: بيتربط بالـ id الحقيقي بعد الرفع.
      final tempId = -DateTime.now().millisecondsSinceEpoch;
      final genderLabel = createMemberModel.gender == 2 ? 'Female' : 'Male';

      await _store.enqueue(OpType.createMember, {
        'member': createMemberModel.toJson(),
        'tempId': tempId,
        'name': createMemberModel.name,
      });

      // نخزنه في كاش الأعضاء عشان يتسجل له حصص أوفلاين فوراً.
      final details = MemberDetailsModel(
          id: tempId,
          code: createMemberModel.code,
          name: createMemberModel.name,
          gender: genderLabel,
          phone: createMemberModel.phone,
          emergencyPhone: createMemberModel.emergencyPhone,
          email: createMemberModel.email,
          dateOfBirth: createMemberModel.dateOfBirth == null
              ? null
              : DateTime.tryParse(createMemberModel.dateOfBirth!),
          createdAt: DateTime.now().toUtc(),
      );
      await _store.cacheMember(
        MemberShowCardModel(
          id: tempId,
          code: createMemberModel.code,
          name: createMemberModel.name,
          phone: createMemberModel.phone,
          gender: genderLabel,
        ),
        row: details.toJson(),
      );
      return ApiResult.success(details);
    }
  }
}
