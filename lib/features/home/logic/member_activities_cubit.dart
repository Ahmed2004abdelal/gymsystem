import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gymsystem/core/networking/api_result.dart';
import 'package:gymsystem/features/activities/data/models/activity_checkin_request_model.dart';
import 'package:gymsystem/features/activities/data/models/member_activity_logedin_model.dart';
import 'package:gymsystem/features/activities/data/repos/activities_repo.dart';

class MemberActivitiesState {
  final bool loading;
  final List<MemberActivityLogedinModel> items;

  /// رسالة لو تحميل الأنشطة فشل (مثلاً أوفلاين ومفيش بيانات محفوظة للعضو).
  final String? loadError;

  /// النشاط اللي بيتخصم منه حصة دلوقتي.
  final int? checkingId;

  const MemberActivitiesState({
    this.loading = true,
    this.items = const [],
    this.loadError,
    this.checkingId,
  });

  MemberActivitiesState copyWith({
    bool? loading,
    List<MemberActivityLogedinModel>? items,
    String? loadError,
    bool clearLoadError = false,
    int? checkingId,
    bool clearChecking = false,
  }) => MemberActivitiesState(
    loading: loading ?? this.loading,
    items: items ?? this.items,
    loadError: clearLoadError ? null : (loadError ?? this.loadError),
    checkingId: clearChecking ? null : (checkingId ?? this.checkingId),
  );
}

/// أنشطة العضو المعروض في بطاقة الاستقبال + خصم حصة من نشاط.
/// بيشتغل أونلاين/أوفلاين عن طريق ActivitiesRepo (اللي بيقرا من SQLite أوفلاين).
class MemberActivitiesCubit extends Cubit<MemberActivitiesState> {
  final ActivitiesRepo _repo;
  final String memberCode;

  MemberActivitiesCubit(this._repo, this.memberCode)
    : super(const MemberActivitiesState()) {
    load();
  }

  Future<void> load() async {
    final result = await _repo.memberActivitiesAttendance(memberCode);
    if (isClosed) return;
    result.when(
      success: (data) => emit(
        state.copyWith(loading: false, items: data, clearLoadError: true),
      ),
      failure: (error) => emit(
        state.copyWith(
          loading: false,
          items: const [],
          loadError: error.apiErrorModel.getAllErrorMessages(),
        ),
      ),
    );
  }

  /// بيخصم حصة من النشاط. بيرجّع (نجح؟، الرسالة) والشاشة بتعرضها.
  Future<({bool ok, String message})> checkin(int activityId) async {
    if (state.checkingId != null) {
      return (ok: false, message: 'استنى لحد ما العملية الحالية تخلص');
    }
    emit(state.copyWith(checkingId: activityId));
    final result = await _repo.activitiesCheckin(
      ActivityCheckinRequestModel(
        memberCode: memberCode,
        activityId: activityId,
      ),
    );
    if (isClosed) return (ok: false, message: '');
    final out = result.when(
      success: (data) => (
        ok: true,
        message: data.message.isEmpty ? 'تم خصم حصة' : data.message,
      ),
      failure: (error) =>
          (ok: false, message: error.apiErrorModel.getAllErrorMessages()),
    );
    emit(state.copyWith(clearChecking: true));
    await load(); // الحصص المتبقية تتحدّث
    return out;
  }
}
