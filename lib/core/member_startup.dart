import 'package:flutter/foundation.dart';

/// Startup routing and session-safety rules for RCZ Kanyama.
///
/// This is deliberately pure so the guarantees can be tested without Supabase
/// or a widget tree: a cached member always routes to the member experience,
/// even when the auth session is missing, expired or a background
/// reconciliation just failed. That is what prevents a silent guest downgrade.
enum AppStartupScreen { firstWelcome, member, guest, registration, onboarding }

@immutable
class MemberStartupState {
  const MemberStartupState({
    required this.hasCachedMember,
    required this.isGuest,
    required this.hasAuthSession,
    required this.reconciliationFailed,
    required this.showFirstWelcome,
    required this.registeringAsMember,
  });

  final bool hasCachedMember;
  final bool isGuest;
  final bool hasAuthSession;
  final bool reconciliationFailed;
  final bool showFirstWelcome;
  final bool registeringAsMember;

  AppStartupScreen get screen {
    if (showFirstWelcome) return AppStartupScreen.firstWelcome;
    if (registeringAsMember) return AppStartupScreen.registration;
    if (hasCachedMember) return AppStartupScreen.member;
    if (isGuest) return AppStartupScreen.guest;
    return AppStartupScreen.onboarding;
  }

  /// Cached member state is retained regardless of auth/network problems.
  bool get keepCachedMember => hasCachedMember;

  /// A new registration may create an anonymous identity only when the device
  /// has no session at all. Guests and members always reuse their session.
  bool get createAnonymousSessionForRegistration => !hasAuthSession;

  /// Existing-account recovery is never automatic.
  static bool shouldRequestRecovery({
    required bool userConfirmed,
    required bool existingMemberDetected,
  }) => userConfirmed && existingMemberDetected;
}
