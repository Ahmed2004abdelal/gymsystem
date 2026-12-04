import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:gymsystem/core/helper/constants.dart';
import 'package:gymsystem/core/helper/shared_pref_helper.dart';
import 'package:gymsystem/core/networking/api_error_handler.dart';
import 'package:gymsystem/core/networking/api_service.dart';
import 'package:gymsystem/core/offline/offline_activities.dart';
import 'package:gymsystem/core/offline/offline_helper.dart';
import 'package:gymsystem/core/offline/offline_store.dart';
import 'package:gymsystem/core/offline/pending_op.dart';
import 'package:gymsystem/core/utils/utc_datetime_converter.dart';
import 'package:gymsystem/features/activities/data/models/activity_checkin_request_model.dart';
import 'package:gymsystem/features/activities/data/models/make_activity_sub_request_model.dart';
import 'package:gymsystem/features/home/data/models/member_logedin_request_model.dart';
import 'package:gymsystem/features/home/data/models/member_renew_sub_model.dart';
import 'package:gymsystem/features/home/data/models/member_show_card_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/create_member_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/gym_subscription_model.dart';

enum _Outcome { done, retryLater, failed }

class _Result {
  final _Outcome outcome;
  final String? message;
  const _Result(this.outcome, [this.message]);
}

/// بيرفع العمليات المتخزنة للسيرفر بالترتيب لما النت يرجع،
/// وبيحدّث كاش الأعضاء (عشان التسجيل أوفلاين يشتغل لأي عضو).
class SyncService {
  SyncService(this._api);

  final ApiService _api;
  final OfflineStore _store = OfflineStore.instance;

  /// true وقت ما بنرفع.
  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);

  /// آخر محاولة كانت بسبب انقطاع النت.
  final ValueNotifier<bool> isOffline = ValueNotifier<bool>(false);

  static const _interval = Duration(seconds: 30);
  static const _warmInterval = Duration(minutes: 2);
  static const _maxServerErrorAttempts = 5;

  Timer? _timer;
  bool _running = false;
  bool _rerun = false;
  DateTime? _lastWarm;

  /// آخر مرة حمّلنا فيها أنشطة كل عضو (في الذاكرة بس).
  final Map<String, DateTime> _actsAt = {};
  static const _actsRefresh = Duration(minutes: 10);
  static const _actsBudget = Duration(seconds: 20);

  Future<void> start() async {
    await _store.init();
    _store.onEnqueue = flushSoon;
    _timer?.cancel();
    _timer = Timer.periodic(_interval, (_) => flush());
    unawaited(flush());
  }

  void dispose() => _timer?.cancel();

  /// بعد ما نضيف عملية للطابور نحاول نرفعها على طول (لو النت رجع هتعدي).
  void flushSoon() => unawaited(flush());

  /// سحب جديد من السيرفر دلوقتي (بيتخطى لو آخر سحب كان من أقل من 30 ثانية).
  void pullNow() {
    final last = _lastWarm;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return;
    }
    _lastWarm = null;
    flushSoon();
  }

  /// مفيش تسجيل دخول = مفيش توكن = ما نرفعش (عشان ما نطلّعش المستخدم بالغلط).
  Future<bool> _hasSession() async {
    final token = await SharedPrefHelper.getSecuredString(
      SharedPrefKeys.userToken,
    );
    return token.isNotEmpty;
  }

  Future<void> flush() async {
    if (_running) {
      // فيه رفع شغال: نعيد بعد ما يخلص عشان العمليات الجديدة ماتستناش 30 ثانية.
      _rerun = true;
      return;
    }
    _running = true;
    isSyncing.value = true;
    try {
      if (!await _hasSession()) return;
      final ops = await _store.queue();
      for (final op in ops) {
        final r = await _execute(op);
        switch (r.outcome) {
          case _Outcome.done:
            isOffline.value = false;
            await _store.removeFromQueue(op.id);
            _lastWarm = null; // السيرفر اتغير: نسحب نسخة جديدة بعد الرفع
            break;
          case _Outcome.failed:
            isOffline.value = false;
            await _store.moveToFailed(op, r.message ?? 'فشل غير معروف');
            break;
          case _Outcome.retryLater:
            // بنوقف هنا عشان نحافظ على الترتيب (العضو قبل اشتراكه).
            await _store.updateInQueue(op);
            return;
        }
      }
      // بعد ما رفعنا اللي قدرنا نرفعه: نسحب آخر بيانات من السيرفر
      // (أول ما التطبيق يفتح، وكل ما النت يرجع).
      await _pullReferenceData();
    } catch (e, st) {
      debugPrint('SyncService.flush: $e\n$st');
    } finally {
      _running = false;
      isSyncing.value = false;
      if (_rerun) {
        _rerun = false;
        unawaited(flush());
      }
    }
  }

  // ───────────────────────── Execute one op ─────────────────────────

  Future<_Result> _execute(PendingOp op) async {
    try {
      switch (op.type) {
        case OpType.memberCheckin:
          await _api.memberLogedin(
            MemberLogedinRequestModel(
              memberCode: op.payload['memberCode'] as String,
            ),
          );
          break;

        case OpType.dailySession:
          await _api.sessionsCheckIn();
          break;

        case OpType.activityCheckin:
          await _api.activitiesCheckin(
            ActivityCheckinRequestModel(
              memberCode: op.payload['memberCode'] as String,
              activityId: op.payload['activityId'] as int,
            ),
          );
          break;

        case OpType.createMember:
          final created = await _api.createNewMember(
            CreateMemberModel.fromJson(
              Map<String, dynamic>.from(op.payload['member'] as Map),
            ),
          );
          final tempId = op.payload['tempId'];
          if (tempId is int) await _store.mapTempId(tempId, created.id);
          break;

        case OpType.gymSubscription:
          final memberId = await _store.resolveId(
            op.payload['memberId'] as int,
          );
          if (memberId == null) return _memberMissing();
          await _api.createNewSubscription(
            GymSubscriptionModel(
              memberId: memberId,
              packageId: op.payload['packageId'] as int,
              trainerId: op.payload['trainerId'] as int?,
            ),
          );
          break;

        case OpType.activitySubscription:
          final memberId = await _store.resolveId(
            op.payload['memberId'] as int,
          );
          if (memberId == null) return _memberMissing();
          await _api.activitiesSubscriptions(
            MakeActivitySubRequestModel(
              memberId: memberId,
              activityId: op.payload['activityId'] as int,
            ),
          );
          break;

        case OpType.renewSubscription:
          final memberId = await _store.resolveId(
            op.payload['memberId'] as int,
          );
          if (memberId == null) return _memberMissing();
          await _api.renewSubscription(MemberRenewSubModel(memberId: memberId));
          break;

        default:
          return _Result(_Outcome.failed, 'نوع عملية غير معروف: ${op.type}');
      }
      return const _Result(_Outcome.done);
    } on DioException catch (e) {
      return _fromDioError(op, e);
    } catch (e) {
      return _Result(_Outcome.failed, 'خطأ غير متوقع: $e');
    }
  }

  _Result _memberMissing() => const _Result(
    _Outcome.failed,
    'العضو الجديد لم يتم تسجيله على السيرفر، فتعذّر تنفيذ العملية.',
  );

  Future<_Result> _fromDioError(PendingOp op, DioException e) async {
    final handler = ErrorHandler.handle(e);

    // لسه مفيش نت: نسيب العملية ونحاول بعدين.
    if (isOfflineFailure(handler)) {
      isOffline.value = true;
      return const _Result(_Outcome.retryLater);
    }

    // مهلة الإرسال/الاستلام: ممكن السيرفر نفّذها فعلاً، فمنكررهاش تلقائياً
    // عشان ما نسجلش حصة أو اشتراك مرتين. بتروح لقايمة المراجعة.
    final status = handler.apiErrorModel.status;
    if (status == ResponseCode.sendTimeout ||
        status == ResponseCode.receiveTimeout) {
      return const _Result(
        _Outcome.failed,
        'انتهت المهلة، ممكن تكون اتسجلت على السيرفر. راجعها قبل ما تعيدها.',
      );
    }

    // خطأ سيرفر مؤقت: نحاول كام مرة وبعدين نحوّلها للمراجعة.
    final code = e.response?.statusCode ?? 0;
    if (code >= 500) {
      op.attempts++;
      if (op.attempts >= _maxServerErrorAttempts) {
        return _Result(
          _Outcome.failed,
          'السيرفر رجّع خطأ $code بعد ${op.attempts} محاولات.',
        );
      }
      return const _Result(_Outcome.retryLater);
    }

    // السيرفر رفضها (400/404/409/422...): محتاجة مراجعة يدوية.
    return _Result(_Outcome.failed, handler.apiErrorModel.getAllErrorMessages());
  }

  /// الباقات والمدربين والأنشطة وسعر الحصة الفردية: بنخزنها عشان تسجيل
  /// عضو/اشتراك أوفلاين يلاقي حاجة يختار منها. (نفس الـ keys بتاعة الـ repos.)
  Future<void> _warmLookups() async {
    for (final gender in const [1, 2]) {
      await _guarded('packages_$gender', () async {
        final packages = await _api.getAvailablePackages(gender);
        await _store.cacheLookup(
          'packages_$gender',
          packages.map((e) => e.toJson()).toList(),
        );
      });
      await _guarded('trainers_$gender', () async {
        final trainers = await _api.getAvailableTrainers(gender);
        await _store.cacheLookup(
          'trainers_$gender',
          trainers.map((e) => e.toJson()).toList(),
        );
      });
    }
    await _guarded('activities', () async {
      final activities = await _api.getAvailableActivities();
      await _store.cacheLookup(
        'activities',
        activities.map((e) => e.toJson()).toList(),
      );
    });
    // السيرفر بيرجّع 404 لما مفيش زوار النهاردة، وده طبيعي مش خطأ.
    await _guarded('dailyVisitors', () async {
      final daily = await _api.dailyVisitorsToday();
      await _store.cacheLookup('dailyVisitors', [daily.toJson()]);
    });
  }

  /// بنحمّل اشتراكات الأنشطة لكل عضو (طلب لكل عضو) ونخزنها على الجهاز.
  /// الأعضاء اللي مالهمش بيانات محفوظة الأول، وبعدها اللي عدّى عليهم 10 دقايق.
  /// بنقف بعد 20 ثانية عشان الدورة ما تطولش، والباقي بيتكمل في الدورة الجاية.
  /// الأعضاء اللي عليهم عمليات معلقة بنسيبهم (نسخة الجهاز هي الأحدث).
  Future<void> _warmMemberActivities() async {
    final members = await _store.allSyncedMembers();
    if (members.isEmpty) return;
    final have = await _store.lookupNamesWithPrefix(OfflineActivities.keyPrefix);
    final protected = await _store.pendingMemberKeys();
    final now = DateTime.now();

    final due = <({String code, int id})>[];
    for (final m in members) {
      final key = m.code.trim().toLowerCase();
      if (protected.codes.contains(key) || protected.ids.contains(m.id)) {
        continue;
      }
      final t = _actsAt[key];
      final missing = !have.contains('${OfflineActivities.keyPrefix}$key');
      if (t == null || now.difference(t) > _actsRefresh) {
        due.add(m);
        if (missing) _actsAt.remove(key);
      }
    }
    due.sort((a, b) {
      final ka = a.code.trim().toLowerCase();
      final kb = b.code.trim().toLowerCase();
      final ma = !have.contains('${OfflineActivities.keyPrefix}$ka');
      final mb = !have.contains('${OfflineActivities.keyPrefix}$kb');
      if (ma != mb) return ma ? -1 : 1;
      final ta = _actsAt[ka];
      final tb = _actsAt[kb];
      if (ta == null && tb == null) return 0;
      if (ta == null) return -1;
      if (tb == null) return 1;
      return ta.compareTo(tb);
    });

    final deadline = now.add(_actsBudget);
    for (final m in due) {
      if (DateTime.now().isAfter(deadline)) break;
      final key = m.code.trim().toLowerCase();
      try {
        final list = await _api.memberActivitiesAttendance(m.code);
        await OfflineActivities.save(m.code, list);
        _actsAt[key] = DateTime.now();
      } on DioException catch (e) {
        if (isOfflineFailure(ErrorHandler.handle(e))) return; // النت قطع
        // 404 = مفيش أنشطة للعضو ده (طبيعي). غيره بنتخطاه ونعيد بعد شوية.
        if (e.response?.statusCode == 404) {
          await OfflineActivities.save(m.code, const []);
        }
        _actsAt[key] = DateTime.now();
      } catch (e) {
        debugPrint('SyncService: activities of ${m.code} skipped: $e');
        _actsAt[key] = DateTime.now();
      }
    }
  }

  /// بينفّذ طلب واحد من الطلبات الجانبية. أي فشل غير انقطاع النت بيتسجّل
  /// في اللوج بس، وما بيوقفش باقي السحب (خصوصاً سحب المشتركين).
  /// لو الفشل بسبب النت بنرميه عشان السحب كله يتوقف ويتعاد بعدين.
  Future<void> _guarded(String name, Future<void> Function() load) async {
    try {
      await load();
    } on DioException catch (e) {
      if (isOfflineFailure(ErrorHandler.handle(e))) rethrow;
      debugPrint(
        'SyncService: skipped "$name" (${e.response?.statusCode ?? e.type})',
      );
    } catch (e, st) {
      debugPrint('SyncService: skipped "$name": $e\n$st');
    }
  }

  // ───────────────────────── Members cache warm-up ─────────────────────────

  /// بنسحب قايمة الأعضاء كلها (مع المدربين والباقات والأنشطة) ونخزنها في
  /// SQLite، عشان أي عضو يتسجّل له حصة أوفلاين حتى لو ما اتعملوش له scan قبل كده.
  /// بتتنفذ أول ما التطبيق يفتح وبعدين كل 10 دقايق، ولو فشلت (مفيش نت)
  /// بتتعاد كل 30 ثانية لحد ما تنجح.
  /// الأعضاء اللي عليهم عمليات معلقة ما بنكتبش فوقهم، عشان ما نضيّعش تعديلاتهم.
  Future<void> _pullReferenceData() async {
    final now = DateTime.now();
    if (_lastWarm != null &&
        now.difference(_lastWarm!) < _warmInterval &&
        _store.membersCount.value > 0) {
      return;
    }
    try {
      final protected = await _store.pendingMemberKeys();
      final gen = await _store.beginMembersPull();
      const pageSize = 100;
      const maxPages = 200;
      var page = 1;
      var totalPages = 1;
      const conv = UtcDateTimeConverter();
      while (page <= totalPages && page <= maxPages) {
        final res = await _api.getClientsTable(page, pageSize, null);
        totalPages = res.totalPages;
        // بيانات صف الجدول كاملة (الإيميل وتاريخ الميلاد...) عشان شاشة المشتركين أوفلاين.
        final rows = <String, Map<String, dynamic>>{
          for (final m in res.items) m.code.trim().toLowerCase(): m.toJson(),
        };
        final cards = res.items.map((m) {
          DateTime? end;
          try {
            end = conv.fromJson(m.subscriptionEndDate);
          } catch (_) {}
          return MemberShowCardModel(
            id: m.id,
            code: m.code,
            name: m.name,
            phone: m.phone,
            gender: m.gender,
            packageName: m.packageName,
            subscriptionEndDate: end,
            subscriptionStatus: m.subscriptionStatus,
            remainingDays: m.remainingDays,
            totalSessions: m.totalSessions,
            remainingSessions: m.remainingSessions,
            trainerName: m.trainerName,
          );
        }).toList();
        await _store.cacheMembers(
          cards,
          gen: gen,
          skipCodes: protected.codes,
          skipIds: protected.ids,
          rows: rows,
        );
        page++;
      }
      // سحب كامل: نمسح من الجهاز أي عضو مش موجود على السيرفر (اتحذف).
      // الاستثناء: أعضاء لسه عملية تسجيلهم في الطابور وما اترفعتش.
      if (totalPages <= maxPages) {
        await _store.purgeMembersBefore(
          gen,
          keepCodes: (await _store.pendingMemberKeys()).codes,
        );
      }
      debugPrint(
        'SyncService: members pull done (${_store.membersCount.value} members cached)',
      );
      // الباقات والمدربين والأنشطة (كل طلب مستقل، وفشل واحد منهم ما بيأثرش على الباقي).
      await _warmLookups();
      // اشتراكات الأنشطة لكل عضو (بتتحمّل على دفعات عشان ما نبطّئش السيرفر).
      await _warmMemberActivities();
      _lastWarm = now;
      isOffline.value = false;
    } on DioException catch (e) {
      if (isOfflineFailure(ErrorHandler.handle(e))) {
        isOffline.value = true;
      } else {
        debugPrint(
          'SyncService: pull failed ${e.requestOptions.uri} '
          '(${e.response?.statusCode ?? e.type}): ${e.response?.data}',
        );
      }
    } catch (e, st) {
      debugPrint('SyncService._pullReferenceData: $e\n$st');
    }
  }
}
