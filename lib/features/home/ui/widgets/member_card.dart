import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:gymsystem/core/helper/extensions.dart';
import 'package:gymsystem/core/helper/responsive.dart';
import 'package:gymsystem/core/helper/spacer.dart';
import 'package:gymsystem/core/helper/timezone_helper.dart' show EgyptTime;
import 'package:gymsystem/core/routing/routes.dart';
import 'package:gymsystem/core/theme/app_colors.dart';
import 'package:gymsystem/core/theme/app_text_style.dart';
import 'package:gymsystem/features/home/data/models/member_show_card_model.dart';
import 'package:gymsystem/features/home/logic/reception_cubit.dart';
import 'package:gymsystem/features/home/logic/member_activities_cubit.dart';
import 'package:gymsystem/features/home/logic/reception_state.dart';
import 'package:gymsystem/features/home/ui/widgets/member_activities_section.dart';
import 'package:gymsystem/features/home/ui/widgets/sessions_bar.dart';
import 'package:intl/intl.dart' show DateFormat;

bool _sessionsExhausted(MemberShowCardModel m) =>
    m.totalSessions != null &&
    m.totalSessions! > 0 &&
    (m.remainingSessions ?? 0) <= 0;

/// يعرض بطاقة العضو لو في عضو، وإلا يعرض placeholder (أو loading / خطأ).
class MemberCard extends StatelessWidget {
  const MemberCard({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ReceptionCubit, ReceptionState>(
      builder: (context, state) {
        final isLoading =
            state.memberCheckinStatus == ReceptionStatus.loading ||
            state.memberShowCardStatus == ReceptionStatus.loading;
        if (isLoading) return const _MemberPlaceholder(isLoading: true);

        final hasError =
            state.memberCheckinStatus == ReceptionStatus.failure ||
            state.memberShowCardStatus == ReceptionStatus.failure;
        if (hasError) {
          return _MemberPlaceholder(errorMessage: state.errorMessage);
        }

        final member = state.memberShowCardData;
        if (member == null) return const _MemberPlaceholder();

        return _MemberCardContent(member: member);
      },
    );
  }
}

// ───────────────────────────── Placeholder ─────────────────────────────

class _MemberPlaceholder extends StatelessWidget {
  final bool isLoading;
  final String? errorMessage;

  const _MemberPlaceholder({this.isLoading = false, this.errorMessage});

  @override
  Widget build(BuildContext context) {
    final hasError = errorMessage != null;

    final String title = isLoading
        ? 'جاري التحقق من العضو...'
        : hasError
        ? 'تعذر تحميل بيانات العضو'
        : 'لا يوجد عضو حالياً';
    final String subtitle = hasError
        ? errorMessage!
        : 'امسح بطاقة العضو أو أدخل الكود لعرض بياناته هنا';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 40),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.strokeDefault),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isLoading)
            const SpinKitFadingCircle(color: AppColors.primary, size: 48)
          else
            Icon(
              hasError ? Icons.error_outline_rounded : Icons.badge_outlined,
              size: 56,
              color: hasError
                  ? AppColors.statusExpired
                  : AppColors.textTertiary,
            ),
          verticalSpace(12),
          Text(title, style: AppTextStyle.titleMedium),
          verticalSpace(4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: AppTextStyle.caption,
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Status ─────────────────────────────

enum _SubStatus { active, expiring, expired, noSessions, none }

/// الحالة بتتحسب من subscriptionStatus والباقة وعدد الأيام المتبقية.
_SubStatus _statusOf(MemberShowCardModel m) {
  if (m.subscriptionStatus == 'No Subscription' ||
      (m.packageName == null && m.subscriptionEndDate == null)) {
    return _SubStatus.none;
  }
  final days = m.remainingDays ?? 0;
  if (days <= 0) return _SubStatus.expired;
  if (_sessionsExhausted(m)) return _SubStatus.noSessions;
  if (days <= 7) return _SubStatus.expiring;
  return _SubStatus.active;
}

class _StatusStyle {
  final Color color;
  final Color bg;
  final Color border;
  final IconData chipIcon;
  final IconData passIcon;
  final String chipText;
  final String passTitle;
  final String passMessage;
  final String passTag;

  const _StatusStyle({
    required this.color,
    required this.bg,
    required this.border,
    required this.chipIcon,
    required this.passIcon,
    required this.chipText,
    required this.passTitle,
    required this.passMessage,
    required this.passTag,
  });
}

/// حالة اشتراكات الأنشطة للعضو (بتأثر على رسالة التنبيه).
enum _ActsState { unknown, none, usable, unusable }

_ActsState _actsStateOf(MemberActivitiesState s) {
  if (s.loading || s.loadError != null) return _ActsState.unknown;
  if (s.items.isEmpty) return _ActsState.none;
  return s.items.any(activityUsable) ? _ActsState.usable : _ActsState.unusable;
}

bool _gymAllowed(_SubStatus s) =>
    s == _SubStatus.active || s == _SubStatus.expiring;

/// لكل حالة (اشتراك الجيم × اشتراك الأنشطة) تنبيه خاص بيها.
_StatusStyle _styleOf(_SubStatus s, _ActsState a) {
  const actsOnlyColor = AppColors.statusFrozen;

  // ── الجيم ساري: الدخول مسموح، والتنبيه بيذكر حالة الأنشطة ──
  if (_gymAllowed(s)) {
    final expiring = s == _SubStatus.expiring;
    final base = expiring
        ? 'يرجى تنبيه العضو بقرب انتهاء اشتراك الجيم'
        : 'الاشتراك ساري ويمكن للعضو دخول الصالة';
    final extra = switch (a) {
      _ActsState.usable => '، وله حصص متاحة في الأنشطة',
      _ActsState.unusable => '، (اشتراكات الأنشطة منتهية أو حصصها خلصت)',
      _ => '',
    };
    return _StatusStyle(
      color: expiring ? AppColors.onStatusExpiring : AppColors.onStatusActive,
      bg: expiring ? AppColors.statusExpiringBg : AppColors.statusActiveBg,
      border: expiring
          ? AppColors.statusExpiringBorder
          : AppColors.statusActiveBorder,
      chipIcon: expiring
          ? Icons.warning_amber_rounded
          : Icons.check_circle_outline_rounded,
      passIcon: Icons.meeting_room_rounded,
      chipText: expiring
          ? 'الاشتراك على وشك الانتهاء'
          : (a == _ActsState.usable
                ? 'اشتراك جيم نشط + أنشطة'
                : 'اشتراك نشط وصالح'),
      passTitle: expiring
          ? 'الدخول مسموح مع تنبيه بالتجديد'
          : 'تصريح دخول فوري مسموح به',
      passMessage: '$base$extra',
      passTag: expiring ? 'PASS:\nEXPIRING' : 'PASS:\nVALID',
    );
  }

  // ── الجيم مش ساري: سبب المنع حسب الحالة ──
  final String gymReason;
  final String chip;
  final IconData chipIcon;
  switch (s) {
    case _SubStatus.noSessions:
      gymReason = 'حصص الجيم خلصت';
      chip = 'نفدت الحصص';
      chipIcon = Icons.block_rounded;
    case _SubStatus.expired:
      gymReason = 'اشتراك الجيم منتهي';
      chip = 'الاشتراك منتهي';
      chipIcon = Icons.cancel_outlined;
    default:
      gymReason = 'العضو ليس لديه اشتراك جيم';
      chip = 'لا يوجد اشتراك';
      chipIcon = Icons.block_rounded;
  }

  // مشترك في أنشطة (ساري) بدون جيم: ممنوع من الجيم ومسموح له بالأنشطة.
  if (a == _ActsState.usable) {
    return _StatusStyle(
      color: actsOnlyColor,
      bg: AppColors.statusFrozenBg,
      border: AppColors.statusFrozenBorder,
      chipIcon: Icons.sports_gymnastics_rounded,
      passIcon: Icons.no_meeting_room_rounded,
      chipText: s == _SubStatus.none ? 'أنشطة فقط (بدون جيم)' : '$chip • أنشطة سارية',
      passTitle: 'دخول الجيم غير مسموح',
      passMessage:
          '$gymReason، والعضو مشترك في أنشطة فقط. يمكن خصم حصة من النشاط من قسم الأنشطة',
      passTag: 'GYM:\nDENIED',
    );
  }

  final actsNote = a == _ActsState.unusable
      ? '، واشتراكات الأنشطة منتهية أو حصصها خلصت'
      : '';
  final String message = switch (s) {
    _SubStatus.noSessions => 'تم نفاد الحصص المتاحة، يجب تجديد الاشتراك',
    _SubStatus.expired => 'يجب تجديد الاشتراك قبل دخول الصالة',
    _ => 'العضو مسجل لكن ليس لديه اشتراك فعّال',
  };
  return _StatusStyle(
    color: AppColors.statusExpired,
    bg: AppColors.statusExpired.withValues(alpha: 0.12),
    border: AppColors.statusExpired.withValues(alpha: 0.35),
    chipIcon: chipIcon,
    passIcon: Icons.no_meeting_room_rounded,
    chipText: chip,
    passTitle: 'الدخول غير مسموح',
    passMessage: actsNote.isEmpty ? message : '$gymReason$actsNote',
    passTag: 'PASS:\nDENIED',
  );
}

// ───────────────────────────── Card ─────────────────────────────

/// بيوفّر أنشطة العضو لكل البطاقة، عشان التنبيهات تتحسب من اشتراك الجيم
/// واشتراك الأنشطة مع بعض.
class _MemberCardContent extends StatelessWidget {
  final MemberShowCardModel member;
  const _MemberCardContent({required this.member});

  @override
  Widget build(BuildContext context) {
    return MemberActivitiesScope(
      memberCode: member.code,
      child: BlocBuilder<MemberActivitiesCubit, MemberActivitiesState>(
        builder: (context, acts) =>
            _MemberCardBody(member: member, acts: _actsStateOf(acts)),
      ),
    );
  }
}

class _MemberCardBody extends StatelessWidget {
  final MemberShowCardModel member;
  final _ActsState acts;
  const _MemberCardBody({required this.member, required this.acts});

  @override
  Widget build(BuildContext context) {
    final status = _statusOf(member);
    final style = _styleOf(status, acts);

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.strokeDefault),
        ),
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsets.all(context.isMobile ? 16 : 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Header(member: member, style: style),
                  verticalSpace(14),
                  _PassBanner(style: style),
                  verticalSpace(14),
                  _Panels(member: member, status: status, style: style),
                  verticalSpace(12),
                  _MetaLine(member: member),
                  verticalSpace(16),
                  _Actions(member: member, status: status, acts: acts),
                ],
              ),
            ),
            // شريط ملوّن على الحافة بلون حالة العضو
            PositionedDirectional(
              top: 0,
              bottom: 0,
              end: 0,
              child: SizedBox(width: 5, child: ColoredBox(color: style.color)),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Header ─────────────────────────────

/// الاسم والكود وشارة الحالة بس.
class _Header extends StatelessWidget {
  final MemberShowCardModel member;
  final _StatusStyle style;
  const _Header({required this.member, required this.style});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: style.bg,
            shape: BoxShape.circle,
            border: Border.all(color: style.border, width: 1.5),
          ),
          child: Icon(Icons.person_rounded, size: 24, color: style.color),
        ),
        horizontalSpace(12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                member.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.headlineMedium.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              verticalSpace(2),
              Text(
                '#${member.code}  •  ${member.phone}',
                textDirection: TextDirection.ltr,
                style: AppTextStyle.caption,
              ),
            ],
          ),
        ),
        horizontalSpace(8),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: style.bg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: style.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(style.chipIcon, size: 16, color: style.color),
                horizontalSpace(6),
                Flexible(
                  child: Text(
                    style.chipText,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.labelMedium.copyWith(
                      color: style.color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ───────────────────────────── Panels ─────────────────────────────

/// اشتراك الجيم + الأنشطة: جنب بعض في الشاشة العريضة، وتحت بعض في الضيقة.
class _Panels extends StatelessWidget {
  final MemberShowCardModel member;
  final _SubStatus status;
  final _StatusStyle style;
  const _Panels({
    required this.member,
    required this.status,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final gym = _GymPanel(member: member, status: status, style: style);
    const acts = MemberActivitiesSection();
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth >= 640) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(child: acts),
              horizontalSpace(12),
              Expanded(child: gym),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [acts, verticalSpace(12), gym],
        );
      },
    );
  }
}

class _GymPanel extends StatelessWidget {
  final MemberShowCardModel member;
  final _SubStatus status;
  final _StatusStyle style;
  const _GymPanel({
    required this.member,
    required this.status,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final end = member.subscriptionEndDate;
    final endText = end == null ? '—' : DateFormat('yyyy-MM-dd').format(end);
    final days = member.remainingDays ?? 0;
    final remainingText = switch (status) {
      _SubStatus.none => '—',
      _SubStatus.expired => 'منتهي',
      _ => '$days يوم',
    };
    final remainingColor = status == _SubStatus.active
        ? AppColors.textPrimary
        : style.color;
    final hasSessions =
        member.totalSessions != null &&
        member.remainingSessions != null &&
        member.totalSessions! > 0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceDim,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.strokeDefault),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('اشتراك الجيم', style: AppTextStyle.caption),
          verticalSpace(4),
          Text(
            member.packageName ?? 'بدون باقة',
            style: AppTextStyle.titleMedium.copyWith(
              color: AppColors.textPrimary,
            ),
          ),
          if (status != _SubStatus.none) ...[
            verticalSpace(12),
            Row(
              children: [
                Expanded(child: _Stat(label: 'ينتهي في', value: endText)),
                Expanded(
                  child: _Stat(
                    label: 'المتبقي',
                    value: remainingText,
                    color: remainingColor,
                  ),
                ),
              ],
            ),
          ],
          if (hasSessions) ...[
            verticalSpace(14),
            Row(
              children: [
                Text('الحصص', style: AppTextStyle.caption),
                const Spacer(),
                Text(
                  '${member.remainingSessions} / ${member.totalSessions}',
                  textDirection: TextDirection.ltr,
                  style: AppTextStyle.titleMedium.copyWith(
                    color: (member.remainingSessions ?? 0) <= 0
                        ? AppColors.statusExpired
                        : AppColors.textPrimary,
                  ),
                ),
              ],
            ),
            verticalSpace(6),
            SessionsBar(
              remaining: member.remainingSessions!,
              total: member.totalSessions!,
            ),
          ],
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;
  const _Stat({required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTextStyle.caption),
        verticalSpace(2),
        Text(
          value,
          textDirection: TextDirection.ltr,
          style: AppTextStyle.titleMedium.copyWith(
            color: color ?? AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// المدرب وآخر دخول في سطر واحد صغير.
class _MetaLine extends StatelessWidget {
  final MemberShowCardModel member;
  const _MetaLine({required this.member});

  @override
  Widget build(BuildContext context) {
    final last = member.lastAttendanceTime == null
        ? 'لا يوجد'
        : DateFormat(
            'yyyy-MM-dd  hh:mm a',
          ).format(EgyptTime.from(member.lastAttendanceTime!));
    return Wrap(
      spacing: 22,
      runSpacing: 8,
      children: [
        _Meta(
          icon: Icons.sports_gymnastics_rounded,
          label: 'المدرب:',
          value: member.trainerName ?? 'بدون مدرب',
        ),
        _Meta(
          icon: Icons.history_rounded,
          label: 'آخر دخول:',
          value: last,
        ),
      ],
    );
  }
}

class _Meta extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _Meta({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AppColors.primary),
        horizontalSpace(8),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: AppTextStyle.caption),
            Text(
              value,
              style: AppTextStyle.labelMedium.copyWith(
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ───────────────────────────── Pass banner ─────────────────────────────

/// تنبيه واحد واضح: مسموح / غير مسموح + السبب.
class _PassBanner extends StatelessWidget {
  final _StatusStyle style;
  const _PassBanner({required this.style});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: style.border),
      ),
      child: Row(
        children: [
          Icon(style.passIcon, size: 26, color: style.color),
          horizontalSpace(12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  style.passTitle,
                  style: AppTextStyle.labelLarge.copyWith(color: style.color),
                ),
                verticalSpace(2),
                Text(
                  style.passMessage,
                  style: AppTextStyle.bodySmall.copyWith(
                    color: style.color.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Actions ─────────────────────────────

/// زر الدخول الأساسي كبير، وتجديد الاشتراك أزرار ثانوية أصغر.
class _Actions extends StatelessWidget {
  final MemberShowCardModel member;
  final _SubStatus status;
  final _ActsState acts;
  const _Actions({
    required this.member,
    required this.status,
    required this.acts,
  });

  @override
  Widget build(BuildContext context) {
    final isLoggingIn =
        context.watch<ReceptionCubit>().state.memberLogedinStatus ==
        ReceptionStatus.loading;

    // دخول الجيم مسموح بس لو اشتراك الجيم ساري وحصصه ما خلصتش.
    final Widget checkIn = !_gymAllowed(status)
        ? _NoSessionsNotice(text: _blockedText(status, acts))
        : _ActionButton(
            label: isLoggingIn ? 'جاري تسجيل الدخول...' : 'تسجيل دخول العضو',
            icon: Icons.check_circle_outline_rounded,
            onTap: isLoggingIn
                ? null
                : () => context.read<ReceptionCubit>().memberLogedin(),
            primary: true,
          );

    final renew = _ActionButton(
      label: 'تجديد الاشتراك',
      icon: Icons.desktop_windows_outlined,
      compact: true,
      onTap: () {
        context.pushNamed(
          Routes.renewSubscriptionScreen,
          arguments: {
            'member': member,
            'receptionCubit': context.read<ReceptionCubit>(),
          },
        );
      },
    );
    final pay = _ActionButton(
      label: 'تجديد بنفس الباقة',
      icon: Icons.repeat,
      compact: true,
      onTap: () => context.read<ReceptionCubit>().renewSubscription(),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        checkIn,
        verticalSpace(10),
        Row(
          children: [
            Expanded(child: renew),
            horizontalSpace(10),
            Expanded(child: pay),
          ],
        ),
      ],
    );
  }
}

String _blockedText(_SubStatus s, _ActsState a) {
  final tail = a == _ActsState.usable ? ' (الأنشطة متاحة من قسم الأنشطة)' : '';
  switch (s) {
    case _SubStatus.noSessions:
      return 'ممنوع تسجيل الدخول، تم نفاد الحصص المتاحة$tail';
    case _SubStatus.expired:
      return 'ممنوع تسجيل الدخول، اشتراك الجيم منتهي$tail';
    default:
      return 'ممنوع تسجيل الدخول، لا يوجد اشتراك جيم$tail';
  }
}

class _NoSessionsNotice extends StatelessWidget {
  final String text;
  const _NoSessionsNotice({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.statusExpired.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.statusExpired.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.block_rounded,
            size: 18,
            color: AppColors.statusExpired,
          ),
          horizontalSpace(8),
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: AppTextStyle.labelMedium.copyWith(
                color: AppColors.statusExpired,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool primary;
  final bool compact;
  final void Function()? onTap;

  const _ActionButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = primary ? AppColors.textOnPrimary : AppColors.textPrimary;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: primary
            ? const [
                BoxShadow(
                  color: AppColors.glowActive,
                  blurRadius: 20,
                  spreadRadius: -4,
                ),
              ]
            : null,
      ),
      child: Material(
        clipBehavior: Clip.antiAlias,
        color: primary ? AppColors.primary : AppColors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: primary
              ? BorderSide.none
              : const BorderSide(color: AppColors.strokeStrong),
        ),
        child: InkWell(
          onTap: () => onTap?.call(),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: compact ? 12 : 18,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: fg),
                horizontalSpace(8),
                Flexible(
                  child: Text(
                    label,
                    style: AppTextStyle.buttonMedium.copyWith(color: fg),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

