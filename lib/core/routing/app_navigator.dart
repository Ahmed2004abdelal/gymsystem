import 'package:flutter/material.dart';

/// مفتاح الـ Navigator العام: بنستخدمه نرجّع المستخدم لشاشة الدخول
/// من أي مكان (مثلاً لما جلسته تنتهي).
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
