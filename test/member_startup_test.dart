import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/core/member_startup.dart';

void main() {
  MemberStartupState state({
    bool hasCachedMember = false,
    bool isGuest = false,
    bool hasAuthSession = true,
    bool reconciliationFailed = false,
    bool showFirstWelcome = false,
    bool registeringAsMember = false,
  }) => MemberStartupState(
    hasCachedMember: hasCachedMember,
    isGuest: isGuest,
    hasAuthSession: hasAuthSession,
    reconciliationFailed: reconciliationFailed,
    showFirstWelcome: showFirstWelcome,
    registeringAsMember: registeringAsMember,
  );

  group('cached member startup', () {
    test('routes to the member app while auth is still being restored', () {
      final startup = state(hasCachedMember: true, hasAuthSession: false);
      expect(startup.screen, AppStartupScreen.member);
      expect(startup.keepCachedMember, isTrue);
    });

    test('expired or missing auth session never downgrades to guest', () {
      final startup = state(
        hasCachedMember: true,
        hasAuthSession: false,
        reconciliationFailed: true,
      );
      expect(startup.screen, AppStartupScreen.member);
      expect(startup.screen, isNot(AppStartupScreen.guest));
      expect(startup.screen, isNot(AppStartupScreen.onboarding));
    });

    test('a failed background reconciliation keeps the cached member', () {
      final startup = state(hasCachedMember: true, reconciliationFailed: true);
      expect(startup.keepCachedMember, isTrue);
      expect(startup.screen, AppStartupScreen.member);
    });

    test('member routing wins over a stale guest flag', () {
      final startup = state(hasCachedMember: true, isGuest: true);
      expect(startup.screen, AppStartupScreen.member);
      expect(startup.keepCachedMember, isTrue);
    });
  });

  group('registration and guest startup', () {
    test('a fresh install starts at onboarding', () {
      expect(state().screen, AppStartupScreen.onboarding);
    });

    test('a returning guest stays a guest', () {
      final startup = state(isGuest: true);
      expect(startup.screen, AppStartupScreen.guest);
      expect(startup.keepCachedMember, isFalse);
    });

    test('the first welcome screen has priority', () {
      final startup = state(isGuest: true, showFirstWelcome: true);
      expect(startup.screen, AppStartupScreen.firstWelcome);
    });

    test('registration screen appears only when explicitly requested', () {
      expect(
        state(registeringAsMember: true).screen,
        AppStartupScreen.registration,
      );
    });
  });

  group('session reuse', () {
    test('an existing session is never replaced during registration', () {
      expect(
        state(hasAuthSession: true).createAnonymousSessionForRegistration,
        isFalse,
      );
      expect(
        state(
          isGuest: true,
          hasAuthSession: true,
        ).createAnonymousSessionForRegistration,
        isFalse,
      );
    });

    test('an anonymous identity is created only when none exists', () {
      expect(
        state(hasAuthSession: false).createAnonymousSessionForRegistration,
        isTrue,
      );
    });
  });

  group('existing-account recovery', () {
    test('is never requested automatically', () {
      expect(
        MemberStartupState.shouldRequestRecovery(
          userConfirmed: false,
          existingMemberDetected: true,
        ),
        isFalse,
      );
      expect(
        MemberStartupState.shouldRequestRecovery(
          userConfirmed: false,
          existingMemberDetected: false,
        ),
        isFalse,
      );
    });

    test('runs only after the person confirms an existing record', () {
      expect(
        MemberStartupState.shouldRequestRecovery(
          userConfirmed: true,
          existingMemberDetected: true,
        ),
        isTrue,
      );
      expect(
        MemberStartupState.shouldRequestRecovery(
          userConfirmed: true,
          existingMemberDetected: false,
        ),
        isFalse,
      );
    });
  });
}
