import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/app_error.dart';
import '../../../core/member_reconnection.dart';
import '../../../core/member_registration.dart';
import '../../members/domain/member_sections.dart';
import '../../members/domain/zambian_phone.dart';

/// Owns the Supabase Auth and member RPC journey for registration, recovery,
/// guest entry and approved-profile reconciliation.
///
/// Keeping this logic outside the widget tree makes the real request contracts
/// testable with a mocked [SupabaseClient].
class MemberRecoveryService {
  MemberRecoveryService({
    required SupabaseClient client,
    required SharedPreferences preferences,
    String Function()? deviceIdGenerator,
    String appVersion = '1.0.0',
    // The public parameter names are part of this service's API, so the
    // private fields cannot be initializing formals here.
    // ignore: prefer_initializing_formals
  }) : _client = client,
       // ignore: prefer_initializing_formals
       _preferences = preferences,
       _deviceIdGenerator = deviceIdGenerator ?? (() => const Uuid().v4()),
       // ignore: prefer_initializing_formals
       _appVersion = appVersion;

  final SupabaseClient _client;
  final SharedPreferences _preferences;
  final String Function() _deviceIdGenerator;
  final String _appVersion;

  SupabaseClient get client => _client;
  SharedPreferences get preferences => _preferences;

  /// Reuses or refreshes an existing Supabase Auth session. A new anonymous
  /// identity is created only when no session exists at all.
  ///
  /// If an existing session cannot be refreshed, this throws a safe member
  /// message instead of silently creating another account.
  Future<User> ensureAppSession() async {
    Session? session;
    try {
      session = await _client.auth.getSession();
    } catch (error, stackTrace) {
      logAppError('Restore app session', error, stackTrace);
      throw AppMessageException(memberReconnectionErrorMessage(error));
    }

    if (session != null) {
      if (session.isExpired) {
        logAppError(
          'Restore app session',
          StateError('The restored Supabase session is still expired.'),
        );
        throw const AppMessageException(memberSessionUnavailableMessage);
      }
      final user = session.user;
      if (user.id.trim().isEmpty) {
        throw const AppMessageException(memberSessionUnavailableMessage);
      }
      return user;
    }

    try {
      final response = await _client.auth.signInAnonymously();
      final user = response.user ?? _client.auth.currentUser;
      if (response.session == null || user == null || user.id.trim().isEmpty) {
        logAppError(
          'Create app session',
          StateError('Supabase did not return a complete anonymous session.'),
        );
        throw const AppMessageException(memberSessionUnavailableMessage);
      }
      return user;
    } catch (error, stackTrace) {
      if (error is AppMessageException) rethrow;
      logAppError('Create app session', error, stackTrace);
      throw AppMessageException(memberReconnectionErrorMessage(error));
    }
  }

  /// Registers or reconnects the member row for the current Auth identity.
  ///
  /// A device-id collision is retried once with a fresh local id. Existing
  /// name+phone matches are reported explicitly and never auto-reconnected.
  Future<MemberRegistrationResult> registerMember({
    required String name,
    required String phone,
    required String section,
    bool confirmNewMember = false,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.length < 2) {
      throw const AppMessageException('Please enter your full name.');
    }
    if (!memberSections.contains(section)) {
      throw const AppMessageException('Please choose a valid section.');
    }
    final normalizedPhone = _normalizePhone(phone);

    await ensureAppSession();

    var deviceId = _preferences.getString('device_id')?.trim() ?? '';
    if (deviceId.isEmpty) {
      deviceId = _deviceIdGenerator();
      await _preferences.setString('device_id', deviceId);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await _callRegisterMember(
          deviceId: deviceId,
          name: normalizedName,
          phone: normalizedPhone,
          section: section,
          confirmNewMember: confirmNewMember,
        );
        final result = MemberRegistrationResult.fromResponse(response);
        if (result.status == MemberRegistrationStatus.deviceInUse) {
          if (attempt == 0) {
            deviceId = _deviceIdGenerator();
            await _preferences.setString('device_id', deviceId);
            continue;
          }
          break;
        }
        if (result.status == MemberRegistrationStatus.existingMemberFound) {
          throw MemberExistingRecordDetected(
            secretariatReview: false,
            matchCount: result.matchCount,
            memberName: result.memberName,
            memberSection: result.memberSection,
          );
        }
        return result;
      } on PostgrestException catch (error, stackTrace) {
        if (error.message.contains('MEMBER_SECRETARIAT_REVIEW')) {
          logAppError('Register member review', error, stackTrace);
          throw const MemberSecretariatReviewRequired();
        }
        if (error.message.contains('MEMBER_VERIFICATION_REQUIRED')) {
          logAppError('Register member verification', error, stackTrace);
          throw const MemberExistingRecordDetected(secretariatReview: false);
        }
        rethrow;
      } on FormatException catch (error, stackTrace) {
        logAppError('Register member response', error, stackTrace);
        throw const AppMessageException(memberRegistrationNotConfirmedMessage);
      }
    }

    throw const AppMessageException(memberDeviceInUseMessage);
  }

  Future<dynamic> _callRegisterMember({
    required String deviceId,
    required String name,
    required String phone,
    required String section,
    required bool confirmNewMember,
  }) async {
    try {
      return await _client.rpc(
        'register_member',
        params: {
          'p_device_id': deviceId,
          'p_name': name,
          'p_phone': phone,
          'p_section': section,
          'p_app_version': _appVersion,
          'p_confirm_new_member': confirmNewMember,
        },
      );
    } on PostgrestException catch (error) {
      // The legacy five-argument signature is only used when the six-argument
      // function is genuinely missing. Other RPC errors must surface normally.
      if (!isMissingSixArgumentRegisterMemberFunction(error)) rethrow;
      return _client.rpc(
        'register_member',
        params: {
          'p_device_id': deviceId,
          'p_name': name,
          'p_phone': phone,
          'p_section': section,
          'p_app_version': _appVersion,
        },
      );
    }
  }

  /// Persists a confirmed member profile using the same normalised values that
  /// were sent to the database.
  Future<void> saveMemberProfile({
    required String name,
    required String phone,
    required String section,
    String? deviceId,
  }) async {
    final normalizedName = name.trim();
    final normalizedPhone = _normalizePhone(phone);
    if (!memberSections.contains(section)) {
      throw const AppMessageException('Please choose a valid section.');
    }
    await _preferences.setString('member_name', normalizedName);
    await _preferences.setString('member_phone', normalizedPhone);
    await _preferences.setString('member_section', section);
    if (deviceId != null && deviceId.trim().isNotEmpty) {
      await _preferences.setString('device_id', deviceId.trim());
    }
    await _preferences.remove('is_guest');
  }

  /// Records guest-to-member conversion after registration. Registration also
  /// does this server-side; the client update is best-effort and never fails
  /// the successful registration.
  Future<void> recordGuestConversion() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    try {
      await _client
          .from('guest_sessions')
          .update({'converted_at': DateTime.now().toUtc().toIso8601String()})
          .eq('user_id', userId);
    } catch (error, stackTrace) {
      logAppError('Record guest conversion', error, stackTrace);
    }
  }

  /// Immediately reconnects an existing member using their full name, phone
  /// number and section.
  ///
  /// The existing app session is reused or an anonymous one is created. The
  /// database preserves and returns the member's original `device_id`, which
  /// is persisted locally together with the restored profile so the member's
  /// Treasury and tithing history remains available.
  Future<ApprovedMemberProfile> reconnectMemberDirect({
    required String name,
    required String phone,
    required String section,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.length < 2) {
      throw const AppMessageException('Please enter your full name.');
    }
    if (!memberSections.contains(section)) {
      throw const AppMessageException('Please choose a valid section.');
    }
    final normalizedPhone = _normalizePhone(phone);

    await ensureAppSession();
    final deviceId = await _persistentDeviceId();

    final dynamic response;
    try {
      response = await _client.rpc(
        'reconnect_member_direct',
        params: {
          'p_device_id': deviceId,
          'p_name': normalizedName,
          'p_phone': normalizedPhone,
          'p_section': section,
        },
      );
    } catch (error, stackTrace) {
      logAppError('Reconnect member directly', error, stackTrace);
      throw AppMessageException(memberReconnectionErrorMessage(error));
    }

    final DirectMemberReconnection parsed;
    try {
      parsed = parseDirectReconnectResponse(response);
    } on FormatException catch (error, stackTrace) {
      logAppError('Reconnect member response', error, stackTrace);
      throw const AppMessageException(memberRecoveryNotConfirmedMessage);
    }

    final profile = parsed.profile;
    if (profile != null) {
      await _persistApprovedProfile(profile);
      return profile;
    }

    // Some deployments return only the confirmed status and original device
    // id. Confirm the complete authoritative profile before reporting success.
    final MemberRecoveryStatusResponse status;
    try {
      status = await checkMemberRecoveryStatus();
    } catch (error, stackTrace) {
      if (error is AppMessageException) rethrow;
      logAppError('Confirm member reconnection', error, stackTrace);
      throw AppMessageException(memberReconnectionErrorMessage(error));
    }
    final confirmed = status.profile;
    if (status.status != MemberRecoveryStatus.approved ||
        confirmed == null ||
        confirmed.deviceId != parsed.deviceId) {
      logAppError(
        'Confirm member reconnection',
        StateError(
          'The recovery status did not confirm the returned member device id.',
        ),
      );
      throw const AppMessageException(memberRecoveryNotConfirmedMessage);
    }
    return confirmed;
  }

  /// Checks the authoritative recovery status and persists a complete
  /// approved profile. Pending/rejected/guest responses never clear local
  /// member state.
  Future<MemberRecoveryStatusResponse> checkMemberRecoveryStatus() async {
    await _requireExistingSession();
    final response = await _client.rpc('get_member_recovery_status');

    final MemberRecoveryStatusResponse parsed;
    try {
      parsed = parseMemberRecoveryStatusResponse(response);
    } on FormatException catch (error, stackTrace) {
      logAppError('Member recovery status response', error, stackTrace);
      throw const AppMessageException(memberRecoveryStatusUnavailableMessage);
    }

    final profile = parsed.profile;
    if (parsed.status == MemberRecoveryStatus.approved && profile != null) {
      await _persistApprovedProfile(profile);
    }
    return parsed;
  }

  /// Non-destructive startup reconciliation for a cached member.
  ///
  /// Never creates an anonymous session, never calls `register_member`, and
  /// never clears cached details on failure. Returns the approved profile when
  /// the server confirms a reconnection.
  Future<ApprovedMemberProfile?> reconcileCachedMember() async {
    try {
      final session = await _client.auth.getSession();
      if (session == null || session.isExpired) return null;
      final response = await _client.rpc('get_member_recovery_status');
      final parsed = parseMemberRecoveryStatusResponse(response);
      final profile = parsed.profile;
      if (parsed.status != MemberRecoveryStatus.approved || profile == null) {
        return null;
      }
      await _persistApprovedProfile(profile);
      return profile;
    } catch (error, stackTrace) {
      // Offline, expired-session and malformed-response failures must leave
      // the cached member signed in and intact.
      logAppError('Reconcile cached member', error, stackTrace);
      return null;
    }
  }

  /// Creates or reuses an authenticated guest identity and records the guest
  /// session without inserting anything into the member register.
  Future<void> enterGuest() async {
    final user = await ensureAppSession();
    await _client
        .from('guest_sessions')
        .upsert(
          {'user_id': user.id},
          onConflict: 'user_id',
          ignoreDuplicates: true,
        );
    await _preferences.setBool('is_guest', true);
  }

  Future<String> _persistentDeviceId() async {
    var deviceId = _preferences.getString('device_id')?.trim() ?? '';
    if (deviceId.isEmpty) {
      deviceId = _deviceIdGenerator();
      await _preferences.setString('device_id', deviceId);
    }
    return deviceId;
  }

  Future<void> _persistApprovedProfile(ApprovedMemberProfile profile) async {
    await _preferences.setString('member_name', profile.name);
    await _preferences.setString('member_phone', profile.phone);
    await _preferences.setString('member_section', profile.section);
    await _preferences.setString('device_id', profile.deviceId);
    await _preferences.remove('is_guest');
  }

  Future<void> _requireExistingSession() async {
    try {
      final session = await _client.auth.getSession();
      if (session == null) {
        throw const AuthException('Auth session missing!');
      }
      if (session.isExpired) {
        throw const AuthException('Session has expired.');
      }
    } catch (error, stackTrace) {
      if (error is AppMessageException) rethrow;
      logAppError('Check app session', error, stackTrace);
      throw AppMessageException(memberReconnectionErrorMessage(error));
    }
  }

  String _normalizePhone(String phone) {
    try {
      return normalizeZambianPhone(phone);
    } on FormatException catch (error) {
      throw AppMessageException(error.message);
    }
  }
}
