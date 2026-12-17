/// Pure helpers shared by the Secretariat destinations and their tests.
library;

const secretariatAllSections = 'All sections';

List<Map<String, dynamic>> filterSecretariatMembers(
  List<Map<String, dynamic>> members, {
  String section = secretariatAllSections,
  String query = '',
}) {
  final needle = query.trim().toLowerCase();
  return members
      .where((member) {
        if (section != secretariatAllSections &&
            member['section']?.toString() != section) {
          return false;
        }
        if (needle.isEmpty) return true;
        final haystack = [
          member['name']?.toString() ?? '',
          member['phone']?.toString() ?? '',
          member['section']?.toString() ?? '',
        ].join(' ').toLowerCase();
        return haystack.contains(needle);
      })
      .toList(growable: false);
}

String largestSecretariatSection(List<Map<String, dynamic>> members) {
  if (members.isEmpty) return '—';
  final counts = <String, int>{};
  for (final member in members) {
    final section = member['section']?.toString() ?? 'Unknown';
    counts[section] = (counts[section] ?? 0) + 1;
  }
  return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
}

String secretariatRecoveryReasonLabel(String reason) {
  switch (reason) {
    case 'phone_verification':
      return 'Phone verification was unavailable or incomplete';
    case 'member_profile_change':
      return 'A change to an existing profile needs review';
    default:
      return 'A possible existing member needs verification';
  }
}

String secretariatMemberInitials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList(growable: false);
  if (parts.isEmpty) return '?';
  final first = parts.first.substring(0, 1).toUpperCase();
  if (parts.length == 1) return first;
  return '$first${parts.last.substring(0, 1).toUpperCase()}';
}
