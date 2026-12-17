import 'package:flutter/material.dart';

import '../../../core/app_error.dart';
import '../../../core/member_reconnection.dart';
import '../../../theme/app_theme.dart';
import '../domain/member_sections.dart';
import '../domain/zambian_phone.dart';

/// Simple, welcoming screen that immediately restores an existing membership
/// with the member's full name, phone number and church section.
class MemberRecoveryPage extends StatefulWidget {
  const MemberRecoveryPage({
    required this.onRecover,
    this.initialName,
    this.initialPhone,
    this.initialSection,
    super.key,
  });

  final Future<void> Function(String name, String phone, String section)
  onRecover;
  final String? initialName;
  final String? initialPhone;
  final String? initialSection;

  @override
  State<MemberRecoveryPage> createState() => _MemberRecoveryPageState();
}

class _MemberRecoveryPageState extends State<MemberRecoveryPage> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.initialName ?? '',
  );
  late final TextEditingController _phoneController = TextEditingController(
    text: widget.initialPhone ?? '',
  );
  late String? _section = memberSections.contains(widget.initialSection)
      ? widget.initialSection
      : null;
  bool _recovering = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  String? _normalizedPhone() {
    try {
      return normalizeZambianPhone(_phoneController.text);
    } on FormatException {
      return null;
    }
  }

  Future<void> _submit() async {
    if (_recovering) return;
    final name = _nameController.text.trim();
    if (name.length < 2) {
      _showValidationMessage('Please enter your full name.');
      return;
    }
    final phone = _normalizedPhone();
    if (phone == null) {
      _showValidationMessage(
        'Enter a valid Zambian number, for example 0971234567 or '
        '+260971234567.',
      );
      return;
    }
    final section = _section;
    if (section == null) {
      _showValidationMessage('Please choose your section.');
      return;
    }

    setState(() {
      _recovering = true;
      _error = null;
    });
    try {
      await widget.onRecover(name, phone, section);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error, stackTrace) {
      logAppError('Recover member membership', error, stackTrace);
      if (!mounted) return;
      final message = error is AppMessageException
          ? error.message
          : memberReconnectionErrorMessage(error);
      setState(() {
        _recovering = false;
        _error = message;
      });
    }
  }

  void _showValidationMessage(String message) {
    setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Recover My Membership')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 30),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [AppColors.navyMid, AppColors.navyDeep],
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.goldLight.withValues(alpha: .7),
                            ),
                          ),
                          child: const Icon(
                            Icons.restore_rounded,
                            color: AppColors.goldLight,
                            size: 25,
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Welcome back',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 21,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              SizedBox(height: 5),
                              Text(
                                'Enter the details you used when you joined '
                                'to restore your membership on this phone.',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    controller: _nameController,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    enabled: !_recovering,
                    decoration: const InputDecoration(
                      labelText: 'Full name',
                      hintText: 'e.g. Chanda Mwale',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    maxLength: 20,
                    enabled: !_recovering,
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(
                      labelText: 'Phone number',
                      hintText: '0971234567 or +260971234567',
                      prefixIcon: Icon(Icons.phone_outlined),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Church section',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Choose the section you worship with each Sunday.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 1.85,
                        ),
                    itemCount: memberSections.length,
                    itemBuilder: (_, index) {
                      final section = memberSections[index];
                      final selected = _section == section;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        decoration: BoxDecoration(
                          color: selected ? colors.primary : colors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: selected
                                ? colors.primary
                                : colors.outlineVariant,
                            width: selected ? 1.6 : 1,
                          ),
                        ),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: _recovering
                                ? null
                                : () => setState(() {
                                    _section = section;
                                    if (_error != null) _error = null;
                                  }),
                            child: Center(
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (selected) ...[
                                    Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                      color: colors.onPrimary,
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Text(
                                    section,
                                    style: TextStyle(
                                      color: selected
                                          ? colors.onPrimary
                                          : colors.onSurface,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: .3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            color: colors.onErrorContainer,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _error!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onErrorContainer,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _recovering ? null : _submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    icon: _recovering
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.onPrimary,
                            ),
                          )
                        : const Icon(Icons.restore_rounded),
                    label: Text(
                      _recovering
                          ? 'Recovering membership…'
                          : 'Recover My Membership',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 15,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          'Your existing profile and giving history stay '
                          'linked to you. No new member record is created.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
