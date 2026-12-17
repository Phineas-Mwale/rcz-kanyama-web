import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/app_error.dart';

/// Result of a validated Secretariat recovery review RPC.
class RecoveryReviewResult {
  const RecoveryReviewResult({required this.status, this.deviceId});

  final String status;
  final String? deviceId;
}

/// Raised when the review RPC completed but its response could not be
/// interpreted confidently.
///
/// The database may already have applied the review, so callers must refresh
/// the queue before retrying. Extending [FormatException] keeps the existing
/// invalid-response handling intact while allowing the dashboard to tell an
/// unconfirmed write apart from a rejected one.
class RecoveryReviewUnconfirmedException extends FormatException {
  RecoveryReviewUnconfirmedException(super.message, {this.responseShape});

  /// Key/collection shape of the response, never its values.
  final String? responseShape;
}

/// The exact recovery request UUID that must reach the review RPC.
String recoveryRequestId(Map<String, dynamic> request) {
  final value = request['request_id'];
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('A recovery request id was missing.');
  }
  return value.trim();
}

/// The exact `members.device_id` that identifies a selected candidate.
///
/// The canonical key is `device_id`; the aliases keep the client compatible
/// with list responses that name the same identifier `member_device_id` or
/// `candidate_device_id`. The selected value is still sent verbatim as
/// `p_candidate_device_id`, so this never changes which record is approved.
String recoveryCandidateDeviceId(Map<String, dynamic> candidate) {
  final value = _candidateDeviceIdValue(candidate);
  if (value == null) {
    throw const FormatException('A recovery candidate was invalid.');
  }
  return value;
}

String? _candidateDeviceIdValue(Map candidate) {
  for (final key in const [
    'device_id',
    'member_device_id',
    'candidate_device_id',
  ]) {
    final value = candidate[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

/// True when the list says the candidate is currently owned by a different
/// app account.
///
/// The transfer is allowed after a strong identity match and Secretariat
/// approval, but the reviewing officer should see that the record is moving
/// between accounts before confirming.
bool recoveryCandidateLinkedToAnotherAccount(Map<String, dynamic> candidate) =>
    candidate['linked_to_another_account'] == true;

/// Confirms that the selected candidate still belongs to the request being
/// reviewed.
///
/// This prevents a stale queue from sending another request's device id to the
/// review RPC.
String validateRecoveryCandidate(
  Map<String, dynamic> request,
  String candidateDeviceId,
) {
  final normalized = candidateDeviceId.trim();
  if (normalized.isEmpty) {
    throw const FormatException(
      'Choose an existing member record to reconnect.',
    );
  }
  final candidates = request['candidates'];
  if (candidates is! List) {
    throw const FormatException(
      'A recovery request candidate list was invalid.',
    );
  }
  final belongs = candidates.any(
    (candidate) =>
        candidate is Map && _candidateDeviceIdValue(candidate) == normalized,
  );
  if (!belongs) {
    throw const FormatException(
      'The selected member record is not part of this recovery request. '
      'Refresh the list and choose the current record.',
    );
  }
  return normalized;
}

/// Removes a reviewed request from the locally displayed queue.
List<Map<String, dynamic>> removeRecoveryRequest(
  List<Map<String, dynamic>> requests,
  String requestId,
) {
  final normalized = requestId.trim();
  return requests
      .where(
        (request) => request['request_id']?.toString().trim() != normalized,
      )
      .toList(growable: false);
}

/// Builds a developer-facing diagnostic for a failed review RPC.
///
/// Only the RPC name, argument names/values and PostgREST error fields are
/// included. No credentials or tokens are ever added.
String recoveryReviewDiagnostic(
  Object error, {
  required String rpc,
  required Map<String, Object?> args,
}) {
  final buffer = StringBuffer('rpc=$rpc');
  buffer.write(' args={');
  buffer.write(
    args.entries.map((entry) => '${entry.key}=${entry.value}').join(', '),
  );
  buffer.write('}');
  if (error is PostgrestException) {
    buffer.write(' code=${error.code}');
    buffer.write(' message=${error.message}');
    buffer.write(' details=${error.details}');
    buffer.write(' hint=${error.hint}');
  } else {
    buffer.write(' error=$error');
  }
  return buffer.toString();
}

/// Converts a review-RPC failure into a clear Secretariat-facing message.
String recoveryReviewErrorMessage(Object error) {
  if (error is RecoveryReviewUnconfirmedException) {
    return 'The reconnection was submitted, but its confirmation could not be '
        'read. Refresh the Recoveries list before trying again.';
  }
  if (error is PostgrestException) {
    final text = '${error.message} ${error.details ?? ''} ${error.hint ?? ''}'
        .toLowerCase();
    if (text.contains('no longer pending')) {
      return 'This recovery request has already been reviewed. Refresh the '
          'Recoveries list.';
    }
    if (text.contains('more than one member record matches')) {
      return 'More than one member record matches these details. The '
          'Secretariat must resolve the duplicate records before reconnecting.';
    }
    if (text.contains('not a valid match')) {
      return 'These details do not match the selected member record. Check the '
          'name and phone number, or ask the Secretariat to verify the record.';
    }
    if (text.contains('linked to another app account')) {
      return 'This member record is linked to another app account, so it '
          'cannot be reconnected to this requester.';
    }
    if (text.contains('already connected to another member record')) {
      return 'This app account is already connected to a different member '
          'record.';
    }
    if (text.contains('active secretariat access')) {
      return permissionDeniedMessage;
    }
  }
  return friendlyErrorMessage(error);
}

/// Validated Supabase contract for the Secretariat recovery queue.
///
/// The dashboard never shows a success message until the RPC response has the
/// status that matches the action it submitted.
class SecretariatRecoveryService {
  SecretariatRecoveryService({SupabaseClient? client})
    // The optional `client` parameter is public API; the field is private.
    // ignore: prefer_initializing_formals
    : _client = client;

  final SupabaseClient? _client;

  SupabaseClient get _supabase => _client ?? Supabase.instance.client;

  Future<List<Map<String, dynamic>>> listRecoveryRequests() async {
    final response = await _supabase.rpc('list_member_recovery_requests');
    return parseRecoveryRequestsResponse(response);
  }

  Future<RecoveryReviewResult> reviewRecoveryRequest({
    required String requestId,
    required String action,
    String? candidateDeviceId,
  }) async {
    final normalizedRequestId = requestId.trim();
    if (normalizedRequestId.isEmpty) {
      throw const FormatException('The recovery request id was missing.');
    }
    if (action != 'reconnect' &&
        action != 'register_new' &&
        action != 'reject') {
      throw const FormatException('The recovery action was invalid.');
    }
    final normalizedCandidate = candidateDeviceId?.trim();
    if (action == 'reconnect') {
      if (normalizedCandidate == null || normalizedCandidate.isEmpty) {
        throw const FormatException(
          'Choose an existing member record to reconnect.',
        );
      }
    } else if (normalizedCandidate != null && normalizedCandidate.isNotEmpty) {
      throw const FormatException(
        'A candidate member is only valid when reconnecting.',
      );
    }

    final response = await _supabase.rpc(
      'review_member_recovery_request',
      params: {
        'p_request_id': normalizedRequestId,
        'p_action': action,
        'p_candidate_device_id': action == 'reconnect'
            ? normalizedCandidate
            : null,
      },
    );
    try {
      return parseReviewRecoveryResponse(
        response,
        action: action,
        candidateDeviceId: normalizedCandidate,
      );
    } on FormatException catch (error) {
      // The RPC has already run. An unreadable response is not proof that the
      // review failed, so the caller must refresh instead of retrying blindly.
      throw RecoveryReviewUnconfirmedException(
        error.message,
        responseShape: _responseShape(response),
      );
    }
  }
}

String _responseShape(dynamic response) {
  if (response is Map) {
    return 'Map(keys=${response.keys.join(',')})';
  }
  if (response is List) {
    return 'List(length=${response.length})';
  }
  return response.runtimeType.toString();
}

List<Map<String, dynamic>> parseRecoveryRequestsResponse(dynamic response) {
  if (response is! List) {
    throw const FormatException('The recovery request response was invalid.');
  }
  return response.map(validateRecoveryRequestRow).toList(growable: false);
}

Map<String, dynamic> validateRecoveryRequestRow(dynamic row) {
  if (row is! Map) {
    throw const FormatException('A recovery request was invalid.');
  }
  final Map<String, dynamic> values;
  try {
    values = Map<String, dynamic>.from(row);
  } catch (_) {
    throw const FormatException('A recovery request was invalid.');
  }
  final requestId = values['request_id'];
  if (requestId is! String || requestId.trim().isEmpty) {
    throw const FormatException('A recovery request id was missing.');
  }
  final candidates = values['candidates'];
  if (candidates is! List) {
    throw const FormatException(
      'A recovery request candidate list was invalid.',
    );
  }
  for (final candidate in candidates) {
    if (candidate is! Map) {
      throw const FormatException('A recovery candidate was invalid.');
    }
    final Map<String, dynamic> candidateValues;
    try {
      candidateValues = Map<String, dynamic>.from(candidate);
    } catch (_) {
      throw const FormatException('A recovery candidate was invalid.');
    }
    if (_candidateDeviceIdValue(candidateValues) == null) {
      throw const FormatException('A recovery candidate was invalid.');
    }
  }
  return values;
}

RecoveryReviewResult parseReviewRecoveryResponse(
  dynamic response, {
  required String action,
  String? candidateDeviceId,
}) {
  final values = _reviewResponseMap(response);
  final expectedStatus = switch (action) {
    'reject' => 'rejected',
    'register_new' => 'registered_new',
    'reconnect' => 'reconnected',
    _ => null,
  };
  if (expectedStatus == null) {
    throw const FormatException('The recovery review action was invalid.');
  }

  // The live function may report the outcome either as `status` or as
  // `outcome` alongside an `approved` status. Accept both without accepting a
  // different action's success.
  final signals = <String>{
    ?_textValue(values['status']),
    ?_textValue(values['outcome']),
  };
  if (!signals.contains(expectedStatus)) {
    throw const FormatException(
      'The recovery review response did not match the requested action.',
    );
  }
  if (action != 'reconnect') {
    return RecoveryReviewResult(status: expectedStatus);
  }

  final echoedDeviceId =
      _textValue(values['device_id']) ??
      _textValue(values['member_device_id']) ??
      _textValue(values['candidate_device_id']);
  // A confirmed reconnection may omit the echoed device id. The RPC was given
  // the selected device id, so fall back to it only after success is proven.
  final confirmedDeviceId = echoedDeviceId ?? candidateDeviceId?.trim();
  if (confirmedDeviceId == null || confirmedDeviceId.isEmpty) {
    throw const FormatException('The reconnected member was not confirmed.');
  }
  if (candidateDeviceId != null &&
      candidateDeviceId.trim().isNotEmpty &&
      confirmedDeviceId != candidateDeviceId.trim()) {
    throw const FormatException(
      'The reconnected member did not match the selected record.',
    );
  }
  return RecoveryReviewResult(
    status: expectedStatus,
    deviceId: confirmedDeviceId,
  );
}

Map<String, dynamic> _reviewResponseMap(dynamic response) {
  dynamic decoded = response;
  if (decoded is String) {
    try {
      decoded = jsonDecode(decoded);
    } catch (_) {
      throw const FormatException('The recovery review response was invalid.');
    }
  }
  if (decoded is List) {
    if (decoded.length != 1) {
      throw const FormatException('The recovery review response was invalid.');
    }
    decoded = decoded.single;
  }
  if (decoded is! Map) {
    throw const FormatException('The recovery review response was invalid.');
  }
  try {
    return Map<String, dynamic>.from(decoded);
  } catch (_) {
    throw const FormatException('The recovery review response was invalid.');
  }
}

String? _textValue(dynamic value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
