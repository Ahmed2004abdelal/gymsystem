import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gymsystem/core/di/dependency_injection.dart';
import 'package:gymsystem/core/helper/spacer.dart';
import 'package:gymsystem/core/theme/app_colors.dart';
import 'package:gymsystem/core/theme/app_text_style.dart';
import 'package:gymsystem/core/widgets/snakebar.dart';
import 'package:gymsystem/features/activities/data/models/member_activity_logedin_model.dart';
import 'package:gymsystem/features/activities/data/repos/activities_repo.dart';
import 'package:gymsystem/features/home/logic/member_activities_cubit.dart';
import 'package:gymsystem/features/home/ui/widgets/sessions_bar.dart';

/// بيوفّر الـ cubit بتاع أنشطة العضو لكل البطاقة (الحالة العامة + قسم الأنشطة).
class MemberActivitiesScope extends StatelessWidget {
  final String memberCode;
  final Widget child;
  const MemberActivitiesScope({
    super.key,
    required this.memberCode,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      // مفتاح بالكود: لما العضو يتغير الـ cubit يتعمل من جديد.
      key: ValueKey('member-acts-$memberCode'),
      create: (_) => MemberActivitiesCubit(getIt<ActivitiesRepo>(), memberCode),
      child: child,
    );
  }
}

/// اشتراكات العضو في الأنشطة (حصص تدريبية) جوه بطاقة الاستقبال،
/// مع زر "خصم حصة" لكل نشاط. بيشتغل أوفلاين من بيانات الجهاز.
class MemberActivitiesSection extends StatelessWidget {
  const MemberActivitiesSection({super.key});

  @override
  Widget build(BuildContext context) => const _Body();
}

/// النشاط ينفع يتخصم منه حصة؟ (مش منتهي وفيه حصص)
bool activityUsable(MemberActivityLogedinModel a) =>
    a.status.toLowerCase() != 'expired' &&
    a.remainingDays >= 0 &&
    (a.totalSessions <= 0 || a.remainingSessions > 0);

class _Body extends StatelessWidget {
  const _Body();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MemberActivitiesCubit, MemberActivitiesState>(
      builder: (context, state) {
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surfaceDim,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.strokeDefault),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('الأنشطة', style: AppTextStyle.caption),
              verticalSpace(8),
              if (state.loading)
                const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (state.loadError != null)
                Text(
                  state.loadError!,
                  style: AppTextStyle.caption.copyWith(
                    color: AppColors.statusExpiring,
                  ),
                )
              else if (state.items.isEmpty)
                Text('غير مشترك في أي نشاط', style: AppTextStyle.caption)
              else
                for (final item in state.items) ...[
                  _ActivityRow(
                    item: item,
                    busy: state.checkingId == item.activityId,
                    anyBusy: state.checkingId != null,
                  ),
                  if (item != state.items.last) verticalSpace(8),
                ],
            ],
          ),
        );
      },
    );
  }
}

class _ActivityRow extends StatelessWidget {
  final MemberActivityLogedinModel item;
  final bool busy;
  final bool anyBusy;

  const _ActivityRow({
    required this.item,
    required this.busy,
    required this.anyBusy,
  });

  bool get _expired =>
      item.status.toLowerCase() == 'expired' || item.remainingDays < 0;
  bool get _hasSessions =>
      item.totalSessions <= 0 || item.remainingSessions > 0;
  bool get _canCheckin => activityUsable(item);

  Future<void> _checkin(BuildContext context) async {
    final res = await context.read<MemberActivitiesCubit>().checkin(
      item.activityId,
    );
    if (!context.mounted || res.message.isEmpty) return;
    AppSnackBar.show(
      context,
      message: res.message,
      type: res.ok ? SnackType.success : SnackType.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    final Color color;
    final String label;
    if (_expired) {
      color = AppColors.statusExpired;
      label = 'منتهي';
    } else if (!_hasSessions) {
      color = AppColors.statusExpired;
      label = 'الحصص خلصت';
    } else if (item.status.toLowerCase() == 'endingsoon') {
      color = AppColors.statusExpiring;
      label = 'قارب على الانتهاء';
    } else {
      color = AppColors.statusActive;
      label = 'نشط';
    }

    final days = _expired ? 'منتهي' : 'متبقي ${item.remainingDays} يوم';
    final sessions = item.totalSessions > 0
        ? 'متبقي ${item.remainingSessions} من ${item.totalSessions} حصة'
        : 'حصص مفتوحة';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.strokeStrong),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.activityName,
                      style: AppTextStyle.labelLarge.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: color.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        label,
                        style: AppTextStyle.caption.copyWith(color: color),
                      ),
                    ),
                  ],
                ),
                verticalSpace(4),
                Text('$sessions  •  $days', style: AppTextStyle.caption),
                if (item.totalSessions > 0) ...[
                  verticalSpace(8),
                  SessionsBar(
                    remaining: item.remainingSessions,
                    total: item.totalSessions,
                    showLegend: false,
                    height: 8,
                  ),
                ],
              ],
            ),
          ),
          horizontalSpace(10),
          FilledButton.icon(
            onPressed: (_canCheckin && !anyBusy) ? () => _checkin(context) : null,
            icon: busy
                ? const SizedBox(
                    height: 14,
                    width: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_circle_outline_rounded, size: 18),
            label: const Text('خصم حصة'),
          ),
        ],
      ),
    );
  }
}
