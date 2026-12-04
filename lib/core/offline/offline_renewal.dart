import 'package:gymsystem/core/offline/offline_store.dart';
import 'package:gymsystem/core/offline/pending_op.dart';
import 'package:gymsystem/features/register%20screen/data/models/package_model.dart';
import 'package:gymsystem/features/register%20screen/data/models/trainers_model.dart';

/// بعد تجديد/اشتراك اتحفظ أوفلاين: بنحدّث بيانات العضو المحفوظة على الجهاز
/// عشان تسجيل حصصه أوفلاين يشتغل على طول.
///
/// الافتراض (السيرفر هو اللي بيحسم الأرقام الحقيقية بعد الرفع):
/// - بنحدّث بس لو الاشتراك الحالي منتهي أو مفيش اشتراك. لو لسه شغال منلمسوش.
/// - البداية من دلوقتي، والنهاية بعد durationDays، والحصص ترجع maxSessions.
///
/// [package]: الباقة الجديدة (اشتراك جيم جديد).
/// من غيرها (تجديد نفس الاشتراك): بندوّر على باقة العضو الحالية بالاسم.
/// لو ملقيناش الباقة ما بنعملش حاجة (مش هنخمّن).
/// بيرجّع true لو الكاش اتحدّث.
Future<bool> applyRenewalToCache({
  required int memberId,
  PackageModel? package,
  int? trainerId,
}) async {
  final store = OfflineStore.instance;
  final member = await store.cachedMemberById(memberId);
  if (member == null) return false;

  final now = DateTime.now().toUtc();
  final end = member.subscriptionEndDate;
  // لسه شغال فعلاً = التاريخ ما خلصش *و* الحصص ما خلصتش.
  // (حصص خلصت مع تاريخ ساري = اشتراك منتهي برضه، زي ما السيرفر بيعتبره.)
  final exhausted = (member.totalSessions ?? 0) > 0 &&
      (member.remainingSessions ?? 0) <= 0;
  if (end != null && end.isAfter(now) && !exhausted) return false;

  var pkg = package;
  if (pkg == null && member.packageName != null) {
    for (final gender in const [1, 2]) {
      final list = await store.cachedLookup('packages_$gender') ?? const [];
      for (final p in list) {
        if (p['name'] == member.packageName) {
          pkg = PackageModel.fromJson(p);
          break;
        }
      }
      if (pkg != null) break;
    }
  }
  if (pkg == null) return false;

  String? trainerName = member.trainerName;
  if (trainerId != null) {
    trainerName = null;
    for (final gender in const [1, 2]) {
      final list = await store.cachedLookup('trainers_$gender') ?? const [];
      for (final t in list) {
        if (t['id'] == trainerId) {
          trainerName = TrainersModel.fromJson(t).name;
          break;
        }
      }
      if (trainerName != null) break;
    }
  }

  await store.cacheMember(
    withFreshStatus(
      member.copyWith(
        packageName: pkg.name,
        subscriptionEndDate: now.add(Duration(days: pkg.durationDays)),
        totalSessions: pkg.maxSessions,
        remainingSessions: pkg.maxSessions,
        subscriptionStatus: 'Active',
        trainerName: trainerName,
      ),
    ),
  );
  return true;
}

/// فيه تجديد/اشتراك للعضو ده لسه في الطابور ما اترفعش؟
/// بنستخدمه عشان ما نسجلش تجديد مرتين لنفس العضو أوفلاين.
Future<bool> hasPendingRenewal(int memberId) async {
  final ops = await OfflineStore.instance.queue();
  for (final op in ops) {
    if (op.type != OpType.renewSubscription &&
        op.type != OpType.gymSubscription) {
      continue;
    }
    if (op.payload['memberId'] == memberId) return true;
  }
  return false;
}
