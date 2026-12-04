import 'package:flutter/material.dart';
import 'package:gymsystem/core/helper/spacer.dart';
import 'package:gymsystem/core/theme/app_colors.dart';
import 'package:gymsystem/core/theme/app_text_style.dart';

/// شريط أفقي واحد مقسوم بلونين: الحصص المتبقية (أخضر) والحصص المستخدمة (أحمر).
class SessionsBar extends StatelessWidget {
  final int remaining;
  final int total;

  /// [showLegend]: التسميتين (المتبقي/المستخدم) تحت الشريط. [height]: سمك الشريط.
  final bool showLegend;
  final double height;

  const SessionsBar({
    super.key,
    required this.remaining,
    required this.total,
    this.showLegend = true,
    this.height = 10,
  });

  static const Color remainingColor = AppColors.statusActive;
  static const Color usedColor = AppColors.statusExpired;

  @override
  Widget build(BuildContext context) {
    if (total <= 0) return const SizedBox.shrink();
    final left = remaining.clamp(0, total);
    final used = total - left;

    Widget segment(Color c, int flex) =>
        Expanded(flex: flex, child: ColoredBox(color: c));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (left > 0) segment(remainingColor, left),
                if (used > 0) segment(usedColor, used),
              ],
            ),
          ),
        ),
        if (showLegend) ...[
          verticalSpace(6),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              _Legend(color: remainingColor, text: 'المتبقي: $left'),
              _Legend(color: usedColor, text: 'المستخدم: $used'),
            ],
          ),
        ],
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  final Color color;
  final String text;
  const _Legend({required this.color, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        horizontalSpace(6),
        Text(text, style: AppTextStyle.caption),
      ],
    );
  }
}
