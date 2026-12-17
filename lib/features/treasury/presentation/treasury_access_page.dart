import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/app_error.dart';
import '../data/treasury_auth_session.dart';
import '../domain/treasury_models.dart';
import 'treasury_dashboard_page.dart';

class TreasuryAccessPage extends StatefulWidget {
  const TreasuryAccessPage({super.key});

  @override
  State<TreasuryAccessPage> createState() => _TreasuryAccessPageState();
}

class _TreasuryAccessPageState extends State<TreasuryAccessPage> {
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _checkingSession = true;
  bool _creating = true;
  bool _busy = false;
  bool _obscurePassword = true;
  String _requestedRole = 'treasurer';
  String? _requestedSection;
  String? _statusMessage;
  bool _statusIsError = false;
  SupabaseClient? _treasuryClient;
  TreasuryOfficer? _mainSessionOfficer;
  bool _checkingMainSession = true;

  SupabaseClient get _client => _treasuryClient!;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeTreasurySession());
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _initializeTreasurySession() async {
    try {
      _treasuryClient = await TreasuryAuthSession.instance.getClient();
      await _detectMainSessionOfficer();
      await _inspectCurrentSession();
    } catch (error, stackTrace) {
      logAppError('Prepare Treasury sign-in', error, stackTrace);
      _setStatus(friendlyErrorMessage(error), isError: true);
      if (mounted) {
        setState(() {
          _checkingSession = false;
          _checkingMainSession = false;
        });
      }
    }
  }

  /// A member whose app identity has already been appointed as a Treasury
  /// officer should not have to create or type a second Treasury password just
  /// to open the workspace. This check uses the main app client and never
  /// exposes the internal Auth identifier in the interface.
  Future<void> _detectMainSessionOfficer() async {
    try {
      final mainClient = Supabase.instance.client;
      final user = mainClient.auth.currentUser;
      if (user == null) {
        if (mounted) setState(() => _checkingMainSession = false);
        return;
      }
      final row = await mainClient
          .from('treasury_accounts')
          .select(
            'user_id,role,section,display_name,is_active,'
            'appointed_at,deactivated_at',
          )
          .eq('user_id', user.id)
          .maybeSingle();
      if (!mounted) return;
      if (row == null || row['is_active'] != true) {
        setState(() => _checkingMainSession = false);
        return;
      }
      final officer = TreasuryOfficer.fromMap(row);
      setState(() {
        _mainSessionOfficer = officer;
        _checkingMainSession = false;
      });
    } catch (error) {
      debugPrint('Main-session Treasury officer check failed: $error');
      if (mounted) setState(() => _checkingMainSession = false);
    }
  }

  void _openMainSessionWorkspace() {
    final officer = _mainSessionOfficer;
    if (officer == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TreasuryDashboardPage(
          client: Supabase.instance.client,
          signOutOnLeave: false,
        ),
      ),
    );
  }

  Future<void> _inspectCurrentSession() async {
    final user = _client.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => _checkingSession = false);
      return;
    }
    await _loadApplicationStatus(user.id);
  }

  Future<void> _loadApplicationStatus(
    String userId, {
    bool signOutWhenNotApproved = false,
  }) async {
    try {
      final application = await _client
          .from('treasury_applications')
          .select(
            'display_name,requested_role,assigned_section,status,rejection_reason',
          )
          .eq('user_id', userId)
          .maybeSingle();
      if (!mounted) return;
      if (application == null) {
        _setStatus(
          'This signed-in account has no Treasury application. Start a new '
          'application only when no existing member session is active.',
          isError: true,
        );
        if (signOutWhenNotApproved) await _client.auth.signOut();
        setState(() => _checkingSession = false);
        return;
      }

      final status = application['status']?.toString();
      if (status == 'active') {
        final account = await _client
            .from('treasury_accounts')
            .select('user_id,role,section,display_name,is_active')
            .eq('user_id', userId)
            .maybeSingle();
        if (!mounted) return;
        if (account != null && account['is_active'] == true) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => TreasuryDashboardPage(client: _client),
            ),
          );
          return;
        }
      }

      final message = switch (status) {
        'pending' =>
          'Your ${treasuryRoles[application['requested_role']]} application '
              'is awaiting System Admin approval.',
        'rejected' =>
          'Your Treasury application was not approved. '
              '${application['rejection_reason'] ?? 'Contact the church office for more information.'}',
        'inactive' =>
          'Your Treasury access is inactive. Please contact the System Admin.',
        'active' =>
          'Your application is approved, but no active Treasury account was '
              'returned. Contact the System Admin.',
        _ => 'Treasury application status is unavailable. Contact the System Admin.',
      };
      _setStatus(message, isError: status != 'pending');
      if (signOutWhenNotApproved) await _client.auth.signOut();
    } catch (error, stackTrace) {
      logAppError('Check Treasury application status', error, stackTrace);
      _setStatus(friendlyErrorMessage(error), isError: true);
    } finally {
      if (mounted) setState(() => _checkingSession = false);
    }
  }

  String _normalisePhone(String value) {
    var phone = value.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (phone.startsWith('0')) {
      phone = '+260${phone.substring(1)}';
    } else if (phone.startsWith('260')) {
      phone = '+$phone';
    }
    return phone;
  }

  Future<void> _submit() async {
    if (_busy) return;
    final name = _nameController.text.trim();
    final phone = _normalisePhone(_phoneController.text);
    final email = _emailController.text.trim().toLowerCase();
    final password = _passwordController.text;

    if (_creating && name.length < 2) {
      _setStatus('Enter your full name.', isError: true);
      return;
    }
    if (_creating && !RegExp(r'^\+260\d{9}$').hasMatch(phone)) {
      _setStatus(
        'Enter a valid Zambian phone number, for example 0971234567.',
        isError: true,
      );
      return;
    }
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      _setStatus('Enter a valid email address.', isError: true);
      return;
    }
    if (password.length < 8) {
      _setStatus(
        'Your password must be at least 8 characters long.',
        isError: true,
      );
      return;
    }
    if (_creating && password != _confirmPasswordController.text) {
      _setStatus('The passwords do not match.', isError: true);
      return;
    }
    if (_creating &&
        _requestedRole == 'atumiki' &&
        !treasurySections.contains(_requestedSection)) {
      _setStatus('Choose a valid requested section.', isError: true);
      return;
    }
    final client = _treasuryClient;
    if (client == null) {
      _setStatus(
        'Treasury sign-in is not ready. Return to this screen and try again.',
        isError: true,
      );
      return;
    }

    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      if (_creating) {
        final metadata = <String, dynamic>{
          'requested_treasury_role': _requestedRole,
          'full_name': name,
          'contact_phone': phone,
          if (_requestedRole == 'atumiki')
            'requested_treasury_section': _requestedSection,
        };
        final response = await client.auth.signUp(
          email: email,
          password: password,
          data: metadata,
        );
        if (response.user == null) {
          _setStatus(
            'Account creation did not complete. Please try again.',
            isError: true,
          );
        } else if (response.session == null) {
          _setStatus(
            'Your application has been submitted. Confirm your email, then '
            'sign in here to check its status. Treasury access requires '
            'System Admin approval.',
          );
          setState(() => _creating = false);
        } else {
          await _loadApplicationStatus(
            response.user!.id,
            signOutWhenNotApproved: true,
          );
        }
      } else {
        final response = await client.auth.signInWithPassword(
          email: email,
          password: password,
        );
        if (response.user == null) {
          _setStatus('Sign-in was unsuccessful.', isError: true);
        } else if (response.user!.emailConfirmedAt == null) {
          _setStatus(
            'Confirm your email address before signing in.',
            isError: true,
          );
          await _client.auth.signOut();
        } else {
          await _loadApplicationStatus(
            response.user!.id,
            signOutWhenNotApproved: true,
          );
        }
      }
    } catch (error, stackTrace) {
      logAppError('Submit Treasury access request', error, stackTrace);
      _setStatus(friendlyErrorMessage(error), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOutTreasury() async {
    try {
      await _client.auth.signOut();
      if (!mounted) return;
      setState(() {
        _statusMessage = null;
        _statusIsError = false;
      });
    } catch (error, stackTrace) {
      logAppError('Sign out of Treasury', error, stackTrace);
      _setStatus(friendlyErrorMessage(error), isError: true);
    }
  }

  void _setStatus(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final existingSession = _treasuryClient?.auth.currentUser != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Treasury access')),
      body: _checkingSession || _checkingMainSession
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF243B82), Color(0xFF182759)],
                        ),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.account_balance_wallet_outlined,
                            color: Color(0xFFE7CB86),
                            size: 30,
                          ),
                          SizedBox(height: 12),
                          Text(
                            'Serve with integrity.',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 23,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            'Treasury access is reviewed by the System Admin. '
                            'Submitting an application never grants access by itself.',
                            style: TextStyle(
                              color: Colors.white70,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_mainSessionOfficer != null) ...[
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colors.secondaryContainer,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.verified_user_outlined,
                                  color: colors.onSecondaryContainer,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Treasury workspace available',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w800,
                                          color: colors.onSecondaryContainer,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'This device is already signed in as '
                              '${_mainSessionOfficer!.displayName}, '
                              '${_mainSessionOfficer!.roleLabel}'
                              '${_mainSessionOfficer!.section == null ? '' : ' for section ${_mainSessionOfficer!.section}'}. '
                              'Open the workspace with this member account. '
                              'You do not need to enter a Treasury password.',
                              style: TextStyle(
                                color: colors.onSecondaryContainer,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: _openMainSessionWorkspace,
                              child: const _ButtonContent(
                                icon: Icon(
                                  Icons.account_balance_wallet_outlined,
                                ),
                                label: 'Open Treasury workspace',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (_statusMessage != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _statusIsError
                              ? colors.errorContainer
                              : colors.secondaryContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _statusMessage!,
                          style: TextStyle(
                            color: _statusIsError
                                ? colors.onErrorContainer
                                : colors.onSecondaryContainer,
                            height: 1.45,
                          ),
                        ),
                      ),
                    if (!existingSession) ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: true,
                              label: Text('Apply'),
                              icon: Icon(Icons.edit_note_rounded),
                            ),
                            ButtonSegment(
                              value: false,
                              label: Text('Check status'),
                              icon: Icon(Icons.login_rounded),
                            ),
                          ],
                          selected: {_creating},
                          onSelectionChanged: _busy
                              ? null
                              : (selection) => setState(() {
                                  _creating = selection.single;
                                  _statusMessage = null;
                                }),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            children: [
                              if (_creating) ...[
                                TextField(
                                  controller: _nameController,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(
                                    labelText: 'Full name',
                                    prefixIcon: Icon(Icons.person_outline),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _phoneController,
                                  keyboardType: TextInputType.phone,
                                  decoration: const InputDecoration(
                                    labelText: 'Phone number',
                                    hintText: '0971234567',
                                    prefixIcon: Icon(Icons.phone_outlined),
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              TextField(
                                controller: _emailController,
                                keyboardType: TextInputType.emailAddress,
                                autocorrect: false,
                                textCapitalization: TextCapitalization.none,
                                decoration: const InputDecoration(
                                  labelText: 'Email address',
                                  prefixIcon: Icon(Icons.email_outlined),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _passwordController,
                                obscureText: _obscurePassword,
                                decoration: InputDecoration(
                                  labelText: 'Password',
                                  prefixIcon: const Icon(Icons.lock_outline),
                                  suffixIcon: IconButton(
                                    onPressed: () => setState(
                                      () =>
                                          _obscurePassword = !_obscurePassword,
                                    ),
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                    ),
                                  ),
                                ),
                              ),
                              if (_creating) ...[
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _confirmPasswordController,
                                  obscureText: _obscurePassword,
                                  decoration: const InputDecoration(
                                    labelText: 'Confirm password',
                                    prefixIcon: Icon(Icons.lock_outline),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                DropdownButtonFormField<String>(
                                  initialValue: _requestedRole,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Treasury role requested',
                                  ),
                                  items: treasuryRoles.entries
                                      .map(
                                        (entry) => DropdownMenuItem(
                                          value: entry.key,
                                          child: Text(
                                            entry.value,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: _busy
                                      ? null
                                      : (value) => setState(() {
                                          if (value == null) return;
                                          _requestedRole = value;
                                          _requestedSection = null;
                                        }),
                                ),
                                if (_requestedRole == 'atumiki') ...[
                                  const SizedBox(height: 12),
                                  DropdownButtonFormField<String>(
                                    initialValue: _requestedSection,
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Requested section',
                                      helperText: 'The System Admin confirms the final assignment.',
                                    ),
                                    items: treasurySections
                                        .map(
                                          (section) => DropdownMenuItem(
                                            value: section,
                                            child: Text(section),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: _busy
                                        ? null
                                        : (value) => setState(
                                            () => _requestedSection = value,
                                          ),
                                  ),
                                ],
                              ],
                              const SizedBox(height: 18),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  onPressed: _busy ? null : _submit,
                                  child: _ButtonContent(
                                    icon: _busy
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : Icon(
                                            _creating
                                                ? Icons.send_rounded
                                                : Icons.login_rounded,
                                          ),
                                    label: _busy
                                        ? 'Please wait'
                                        : _creating
                                        ? 'Submit application'
                                        : 'Sign in and check status',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ] else if (!_client.auth.currentUser!.isAnonymous) ...[
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _loadApplicationStatus(
                                _client.auth.currentUser!.id,
                              ),
                        child: const _ButtonContent(
                          icon: Icon(Icons.refresh_rounded),
                          label: 'Refresh application status',
                        ),
                      ),
                      TextButton(
                        onPressed: _busy ? null : _signOutTreasury,
                        child: const _ButtonContent(
                          icon: Icon(Icons.logout_rounded),
                          label: 'Sign out of Treasury',
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      'Treasury permissions are granted only by the secured '
                      'Supabase approval workflow.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Button label that wraps within constrained widths instead of overflowing.
class _ButtonContent extends StatelessWidget {
  const _ButtonContent({required this.icon, required this.label});

  final Widget icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      icon,
      const SizedBox(width: 8),
      Flexible(child: Text(label, textAlign: TextAlign.center)),
    ],
  );
}
