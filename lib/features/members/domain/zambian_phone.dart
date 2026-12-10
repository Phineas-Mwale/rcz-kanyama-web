String zambianPhoneToE164(String phone) {
  final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
  final localNumber = digits.startsWith('260') && digits.length == 12
      ? '0${digits.substring(3)}'
      : digits.length == 9
      ? '0$digits'
      : digits;

  if (!RegExp(r'^0[0-9]{9}$').hasMatch(localNumber)) {
    throw FormatException('Enter a valid 10-digit Zambian phone number.');
  }

  return '+260${localNumber.substring(1)}';
}
