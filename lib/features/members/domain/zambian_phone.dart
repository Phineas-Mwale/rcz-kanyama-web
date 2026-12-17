/// Normalises a Zambian mobile number to the local `0XXXXXXXXX` form used by
/// the database and member profiles.
///
/// Accepts local (`0...`), international (`+260...` / `260...`) and 9-digit
/// subscriber numbers, with spaces, dashes or parentheses ignored.
String normalizeZambianPhone(String phone) {
  final trimmed = phone.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Enter a valid 10-digit Zambian phone number.');
  }

  // Reject letters or other unexpected characters early; common phone
  // separators are allowed around the digits.
  if (!RegExp(r'^\+?[0-9\s().-]+$').hasMatch(trimmed)) {
    throw const FormatException('Enter a valid 10-digit Zambian phone number.');
  }

  final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
  final localNumber = switch (digits) {
    _ when digits.startsWith('260') && digits.length == 12 =>
      '0${digits.substring(3)}',
    _ when digits.length == 9 => '0$digits',
    _ => digits,
  };

  if (!RegExp(r'^0[0-9]{9}$').hasMatch(localNumber)) {
    throw const FormatException('Enter a valid 10-digit Zambian phone number.');
  }

  return localNumber;
}

String zambianPhoneToE164(String phone) {
  final localNumber = normalizeZambianPhone(phone);
  return '+260${localNumber.substring(1)}';
}
