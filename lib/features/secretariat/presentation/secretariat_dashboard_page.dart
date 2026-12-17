import 'dart:async';
import 'dart:typed_data';

import 'package:excel/excel.dart' hide Border, TextSpan;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/app_error.dart';
import '../../../theme/app_theme.dart';
import '../../members/domain/member_sections.dart';
import '../data/secretariat_recovery_service.dart';
import '../domain/secretariat_helpers.dart';

/// Secretariat workspace with four dedicated destinations:
/// Overview, Notices, Recoveries and Members.
///
/// All reads and writes keep using the existing Supabase tables, RPCs, RLS
/// policies and realtime subscription. Only the layout has been separated so
/// each management task has a focused screen.
class SecretariatDashboardPage extends StatefulWidget {
  const SecretariatDashboardPage({
    required this.role,
    required this.displayName,
    super.key,
  });

  final String role;
  final String displayName;

  @override
  State<SecretariatDashboardPage> createState() =>
      _SecretariatDashboardPageState();
}

class _SecretariatDashboardPageState extends State<SecretariatDashboardPage> {
  final TextEditingController _memberSearch = TextEditingController();
  bool _loadingNotices = true;
  bool _loadingMembers = true;
  bool _loadingRecoveries = true;
  int _destination = 0;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _members = [];
  List<Map<String, dynamic>> _recoveryRequests = [];
  String _memberSection = secretariatAllSections;
  String _memberQuery = '';
  String? _reviewingRequestId;
  RealtimeChannel? _membersChannel;
  late final SecretariatRecoveryService _recoveryService =
      SecretariatRecoveryService();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _membersChannel = Supabase.instance.client
        .channel('secretariat-members-${widget.displayName}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'members',
          callback: (_) {
            unawaited(_loadMembers());
            unawaited(_loadRecoveryRequests());
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _memberSearch.dispose();
    final channel = _membersChannel;
    if (channel != null) {
      Supabase.instance.client.removeChannel(channel);
    }
    super.dispose();
  }

  String get _roleLabel =>
      widget.role == 'SEC' ? 'Secretary' : 'Vice Secretary';

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loadingNotices = true;
        _loadingMembers = true;
        _loadingRecoveries = true;
      });
    }
    await Future.wait([
      _loadNotices(),
      _loadMembers(),
      _loadRecoveryRequests(),
    ]);
  }

  Future<void> _loadNotices() async {
    if (mounted) setState(() => _loadingNotices = true);
    try {
      await _cleanupExpiredPhotos();
      final rows = await Supabase.instance.client
          .from('church_notices')
          .select(
            'id,title,body,category,event_date,is_published,created_at,photo_url,photo_path,photo_expires_at',
          )
          .order('created_at', ascending: false);
      if (mounted) {
        setState(() => _items = List<Map<String, dynamic>>.from(rows));
      }
    } catch (error, stackTrace) {
      logAppError('Load Secretariat notices', error, stackTrace);
      _message(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loadingNotices = false);
    }
  }

  Future<void> _loadMembers() async {
    try {
      final members = await Supabase.instance.client
          .from('members')
          .select('name,phone,section,registered_at,app_version')
          .order('section')
          .order('name');
      if (mounted) {
        setState(() => _members = List<Map<String, dynamic>>.from(members));
      }
    } catch (error, stackTrace) {
      logAppError('Load Secretariat members', error, stackTrace);
    } finally {
      if (mounted) setState(() => _loadingMembers = false);
    }
  }

  Future<void> _loadRecoveryRequests() async {
    try {
      final requests = await _recoveryService.listRecoveryRequests();
      if (mounted) setState(() => _recoveryRequests = requests);
    } catch (error, stackTrace) {
      logAppError('Load member recovery requests', error, stackTrace);
      if (mounted) _message(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loadingRecoveries = false);
    }
  }

  List<Map<String, dynamic>> _recoveryCandidates(Map<String, dynamic> request) {
    final candidates = request['candidates'];
    if (candidates is! List) return [];
    return candidates.whereType<Map>().map(Map<String, dynamic>.from).toList();
  }

  Future<String?> _chooseRecoveryCandidate(
    List<Map<String, dynamic>> candidates,
  ) async {
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Choose the existing member record'),
        children: [
          for (final candidate in candidates)
            SimpleDialogOption(
              onPressed: () {
                final deviceId = recoveryCandidateDeviceId(candidate);
                Navigator.pop(dialogContext, deviceId);
              },
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_outline_rounded),
                title: Text(candidate['name']?.toString() ?? 'Unknown name'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${candidate['phone'] ?? 'No phone'} • '
                      '${candidate['section'] ?? 'No section'} • '
                      'Registered ${candidate['registered_at']?.toString().split('T').first ?? 'date unknown'}',
                    ),
                    if (recoveryCandidateLinkedToAnotherAccount(candidate))
                      Text(
                        'Currently linked to another app account. Verify the '
                        'person before reconnecting.',
                        style: TextStyle(
                          color: Theme.of(dialogContext).colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<bool> _confirmRecoveryAction(String action, String name) async {
    final title = switch (action) {
      'reconnect' => 'Reconnect existing membership?',
      'register_new' => 'Register as a new member?',
      _ => 'Reject recovery request?',
    };
    final message = switch (action) {
      'reconnect' =>
        'This reconnects $name to the selected record. The member ID, section, '
            'registration history and giving history remain unchanged. If the '
            'record is currently linked to an older app account, access '
            'transfers to the requester.',
      'register_new' =>
        'This creates a new member record for $name. Confirm that this is a different person from any matching existing records.',
      _ => 'This request will be rejected. No member record will be changed.',
    };
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(
                  action == 'register_new'
                      ? 'Approve new member'
                      : action == 'reconnect'
                      ? 'Reconnect'
                      : 'Reject',
                ),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _reviewRecoveryRequest(
    Map<String, dynamic> request,
    String action,
  ) async {
    if (_reviewingRequestId != null) return;
    final String requestId;
    try {
      requestId = recoveryRequestId(request);
    } on FormatException {
      _message('This recovery request is incomplete. Please refresh.');
      return;
    }
    final name = request['submitted_name']?.toString() ?? 'this person';
    String? candidateDeviceId;
    if (action == 'reconnect') {
      final candidates = _recoveryCandidates(request);
      if (candidates.isEmpty) return;
      candidateDeviceId = await _chooseRecoveryCandidate(candidates);
      if (candidateDeviceId == null || !mounted) return;
      try {
        candidateDeviceId = validateRecoveryCandidate(
          request,
          candidateDeviceId,
        );
      } on FormatException {
        _message(
          'The selected member record is no longer part of this recovery '
          'request. Refresh the list and choose again.',
        );
        return;
      }
    }

    if (!await _confirmRecoveryAction(action, name) || !mounted) return;

    setState(() => _reviewingRequestId = requestId);
    try {
      await _recoveryService.reviewRecoveryRequest(
        requestId: requestId,
        action: action,
        candidateDeviceId: candidateDeviceId,
      );
      if (!mounted) return;
      setState(() {
        _recoveryRequests = removeRecoveryRequest(_recoveryRequests, requestId);
      });
      _message(
        action == 'reject'
            ? 'Recovery request rejected.'
            : action == 'register_new'
            ? 'Recovery request approved. A new member record was created.'
            : 'Member reconnected successfully.',
      );
      await Future.wait([_loadMembers(), _loadRecoveryRequests()]);
    } on RecoveryReviewUnconfirmedException catch (error, stackTrace) {
      logAppError(
        'Review member recovery request (unconfirmed): ${error.message}; '
        'response=${error.responseShape}',
        error,
        stackTrace,
      );
      if (!mounted) return;
      // The RPC may already have committed even though its response was
      // unreadable. Refresh before offering another review.
      await Future.wait([_loadMembers(), _loadRecoveryRequests()]);
      if (!mounted) return;
      final stillPending = _recoveryRequests.any(
        (request) => request['request_id']?.toString().trim() == requestId,
      );
      _message(
        stillPending
            ? recoveryReviewErrorMessage(error)
            : action == 'reject'
            ? 'Recovery request reviewed. The list has been refreshed.'
            : action == 'register_new'
            ? 'Recovery request reviewed. The list has been refreshed.'
            : 'Member reconnected successfully. The list has been refreshed.',
      );
    } catch (error, stackTrace) {
      logAppError(
        recoveryReviewDiagnostic(
          error,
          rpc: 'review_member_recovery_request',
          args: {
            'p_request_id': requestId,
            'p_action': action,
            'p_candidate_device_id': candidateDeviceId,
          },
        ),
        error,
        stackTrace,
      );
      if (!mounted) return;
      _message(recoveryReviewErrorMessage(error));
      // Drop stale rows so the same request cannot be retried blindly.
      await _loadRecoveryRequests();
    } finally {
      if (mounted) setState(() => _reviewingRequestId = null);
    }
  }

  List<Map<String, dynamic>> get _visibleMembers => filterSecretariatMembers(
    _members,
    section: _memberSection,
    query: _memberQuery,
  );

  String _largestSection() => largestSecretariatSection(_members);

  void _selectDestination(int index) {
    if (_destination == index) return;
    FocusScope.of(context).unfocus();
    setState(() => _destination = index);
  }

  void _openComposeFromOverview() {
    setState(() => _destination = 1);
    unawaited(_compose());
  }

  Future<void> _exportMembers() async {
    final workbook = Excel.createExcel();
    final sheet = workbook['Members'];
    sheet.appendRow([
      TextCellValue('Name'),
      TextCellValue('Phone'),
      TextCellValue('Section'),
      TextCellValue('Registered'),
    ]);
    for (final member in _visibleMembers) {
      sheet.appendRow([
        TextCellValue(member['name']?.toString() ?? ''),
        TextCellValue(member['phone']?.toString() ?? ''),
        TextCellValue(member['section']?.toString() ?? ''),
        TextCellValue(member['registered_at']?.toString() ?? ''),
      ]);
    }
    final bytes = workbook.encode();
    if (bytes == null || !mounted) return;
    await SharePlus.instance.share(
      ShareParams(
        title: 'RCZ Kanyama members',
        text: 'RCZ - Kanyama member register',
        files: [
          XFile.fromData(
            Uint8List.fromList(bytes),
            name: 'rcz_kanyama_members.xlsx',
            mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          ),
        ],
      ),
    );
  }

  Future<void> _cleanupExpiredPhotos() async {
    final client = Supabase.instance.client;
    final expired = await client
        .from('church_notices')
        .select('id,photo_path')
        .not('photo_path', 'is', null)
        .lt('photo_expires_at', DateTime.now().toUtc().toIso8601String());
    for (final row in expired) {
      final path = row['photo_path']?.toString();
      if (path != null && path.isNotEmpty) {
        await client.storage.from('notice-photos').remove([path]);
      }
      await client
          .from('church_notices')
          .update({
            'photo_url': null,
            'photo_path': null,
            'photo_expires_at': null,
          })
          .eq('id', row['id']);
    }
  }

  Future<void> _compose([Map<String, dynamic>? existing]) async {
    final title = TextEditingController(
      text: existing?['title']?.toString() ?? '',
    );
    final body = TextEditingController(
      text: existing?['body']?.toString() ?? '',
    );
    var category = existing?['category']?.toString() ?? 'Announcement';
    XFile? photo;
    DateTime? eventDate = DateTime.tryParse(
      existing?['event_date']?.toString() ?? '',
    );
    final categories = [
      'Announcement',
      'Event',
      'Funeral',
      'Marriage',
      'Service update',
      'Other',
    ];
    final publish = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Create notice' : 'Edit notice'),
          content: SizedBox(
            width: double.maxFinite,
            height: MediaQuery.sizeOf(context).height * .62,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: categories.contains(category)
                        ? category
                        : 'Announcement',
                    decoration: const InputDecoration(labelText: 'Notice type'),
                    items: categories
                        .map(
                          (item) =>
                              DropdownMenuItem(value: item, child: Text(item)),
                        )
                        .toList(),
                    onChanged: (value) => setDialogState(
                      () => category = value ?? 'Announcement',
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: const Text('Event date (optional)'),
                    subtitle: Text(
                      eventDate == null
                          ? 'No date selected'
                          : '${eventDate!.day}/${eventDate!.month}/${eventDate!.year}',
                    ),
                    trailing: const Icon(Icons.edit_calendar_outlined),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: dialogContext,
                        initialDate: eventDate ?? DateTime.now(),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) {
                        setDialogState(() => eventDate = picked);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: title,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: body,
                    minLines: 10,
                    maxLines: 16,
                    onChanged: (_) => setDialogState(() {}),
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(labelText: 'Full notice'),
                  ),
                  const SizedBox(height: 14),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.photo_camera_outlined),
                    title: Text(
                      photo == null ? 'Add a photo' : 'Photo selected',
                    ),
                    subtitle: const Text('Photos are kept for 7 days'),
                    trailing: photo == null
                        ? const Icon(Icons.add_photo_alternate_outlined)
                        : IconButton(
                            tooltip: 'Remove photo',
                            onPressed: () => setDialogState(() => photo = null),
                            icon: const Icon(Icons.close),
                          ),
                    onTap: () async {
                      final picked = await ImagePicker().pickImage(
                        source: ImageSource.gallery,
                        imageQuality: 82,
                        maxWidth: 1800,
                      );
                      if (picked != null) {
                        setDialogState(() => photo = picked);
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: title.text.trim().isEmpty || body.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: const Text('Publish'),
            ),
          ],
        ),
      ),
    );
    if (publish != true) {
      title.dispose();
      body.dispose();
      return;
    }
    try {
      final client = Supabase.instance.client;
      final Map<String, dynamic> data = {
        'title': title.text.trim(),
        'body': body.text.trim(),
        'category': category,
        'event_date': eventDate?.toIso8601String(),
        'is_published': true,
      };
      if (photo != null) {
        final extension = photo!.name.split('.').last.toLowerCase();
        final path =
            '${client.auth.currentUser!.id}/${DateTime.now().microsecondsSinceEpoch}.$extension';
        final bytes = await photo!.readAsBytes();
        await client.storage
            .from('notice-photos')
            .uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(
                contentType: 'image/$extension',
                upsert: false,
              ),
            );
        data['photo_path'] = path;
        data['photo_url'] = client.storage
            .from('notice-photos')
            .getPublicUrl(path);
        data['photo_expires_at'] = DateTime.now()
            .toUtc()
            .add(const Duration(days: 7))
            .toIso8601String();
      }
      if (existing == null) {
        data['created_by'] = client.auth.currentUser!.id;
        await client.from('church_notices').insert(data);
      } else {
        await client
            .from('church_notices')
            .update(data)
            .eq('id', existing['id']);
      }
      _message('Notice published.');
      await _loadNotices();
    } catch (error, stackTrace) {
      logAppError('Publish notice', error, stackTrace);
      _message(friendlyErrorMessage(error));
    } finally {
      title.dispose();
      body.dispose();
    }
  }

  Future<void> _deleteNotice(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete notice?'),
        content: const Text(
          'This notice will be removed from the church notices page.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await Supabase.instance.client
          .from('church_notices')
          .delete()
          .eq('id', item['id']);
      await _loadNotices();
      _message('Notice deleted.');
    } catch (error, stackTrace) {
      logAppError('Delete notice', error, stackTrace);
      _message(friendlyErrorMessage(error));
    }
  }

  Future<void> _signOut() async {
    await Supabase.instance.client.auth.signOut();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    final pendingRecoveries = _recoveryRequests.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Secretariat'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            onPressed: _signOut,
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: IndexedStack(
        index: _destination,
        children: [
          _OverviewScreen(
            displayName: widget.displayName,
            roleLabel: _roleLabel,
            memberCount: _members.length,
            noticeCount: _items.length,
            recoveryCount: pendingRecoveries,
            largestSection: _largestSection(),
            loading: _loadingNotices || _loadingMembers || _loadingRecoveries,
            canExport: _members.isNotEmpty,
            onRefresh: _load,
            onCreateNotice: _openComposeFromOverview,
            onOpenNotices: () => _selectDestination(1),
            onOpenRecoveries: () => _selectDestination(2),
            onOpenMembers: () => _selectDestination(3),
            onExportMembers: _exportMembers,
          ),
          _NoticesScreen(
            notices: _items,
            loading: _loadingNotices,
            onRefresh: _load,
            onCreate: _compose,
            onEdit: _compose,
            onDelete: _deleteNotice,
          ),
          _RecoveriesScreen(
            requests: _recoveryRequests,
            loading: _loadingRecoveries,
            reviewingRequestId: _reviewingRequestId,
            candidatesFor: _recoveryCandidates,
            reasonLabel: secretariatRecoveryReasonLabel,
            onRefresh: _load,
            onReview: _reviewRecoveryRequest,
          ),
          _MembersScreen(
            members: _visibleMembers,
            totalMembers: _members.length,
            loading: _loadingMembers,
            searchController: _memberSearch,
            selectedSection: _memberSection,
            query: _memberQuery,
            onQueryChanged: (value) => setState(() => _memberQuery = value),
            onSectionChanged: (value) => setState(() => _memberSection = value),
            onRefresh: _load,
            onExport: _exportMembers,
          ),
        ],
      ),
      floatingActionButton: _destination == 1
          ? FloatingActionButton.extended(
              onPressed: _compose,
              icon: const Icon(Icons.add_rounded),
              label: const Text('New notice'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _destination,
        onDestinationSelected: _selectDestination,
        backgroundColor: Theme.of(context).colorScheme.surface,
        indicatorColor: Theme.of(context).colorScheme.primaryContainer,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard_rounded),
            label: 'Overview',
          ),
          const NavigationDestination(
            icon: Icon(Icons.campaign_outlined),
            selectedIcon: Icon(Icons.campaign_rounded),
            label: 'Notices',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: pendingRecoveries > 0,
              label: Text(pendingRecoveries > 9 ? '9+' : '$pendingRecoveries'),
              child: const Icon(Icons.fact_check_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: pendingRecoveries > 0,
              label: Text(pendingRecoveries > 9 ? '9+' : '$pendingRecoveries'),
              child: const Icon(Icons.fact_check_rounded),
            ),
            label: 'Recoveries',
          ),
          const NavigationDestination(
            icon: Icon(Icons.groups_outlined),
            selectedIcon: Icon(Icons.groups_rounded),
            label: 'Members',
          ),
        ],
      ),
    );
  }
}

class _OverviewScreen extends StatelessWidget {
  const _OverviewScreen({
    required this.displayName,
    required this.roleLabel,
    required this.memberCount,
    required this.noticeCount,
    required this.recoveryCount,
    required this.largestSection,
    required this.loading,
    required this.canExport,
    required this.onRefresh,
    required this.onCreateNotice,
    required this.onOpenNotices,
    required this.onOpenRecoveries,
    required this.onOpenMembers,
    required this.onExportMembers,
  });

  final String displayName;
  final String roleLabel;
  final int memberCount;
  final int noticeCount;
  final int recoveryCount;
  final String largestSection;
  final bool loading;
  final bool canExport;
  final Future<void> Function() onRefresh;
  final VoidCallback onCreateNotice;
  final VoidCallback onOpenNotices;
  final VoidCallback onOpenRecoveries;
  final VoidCallback onOpenMembers;
  final Future<void> Function() onExportMembers;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
            decoration: BoxDecoration(
              gradient: AppDecor.heroGradient(context),
              borderRadius: BorderRadius.circular(22),
              boxShadow: AppDecor.softShadow(context),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: Colors.white.withValues(alpha: .14),
                      child: const Icon(
                        Icons.church_rounded,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName.isEmpty ? 'Secretariat' : displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            roleLabel,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: .78),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: const Text(
                        'SECRETARIAT',
                        style: TextStyle(
                          color: AppColors.goldLight,
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Manage church notices, member records and account recoveries with care.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .8),
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const _ScreenHeading(
            title: 'At a glance',
            subtitle: 'Current congregation management summary',
          ),
          const SizedBox(height: 10),
          if (loading)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final width = (constraints.maxWidth - 10) / 2;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: width,
                      child: _MetricCard(
                        label: 'Registered members',
                        value: '$memberCount',
                        icon: Icons.groups_rounded,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _MetricCard(
                        label: 'Pending recoveries',
                        value: '$recoveryCount',
                        icon: Icons.fact_check_rounded,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _MetricCard(
                        label: 'Church notices',
                        value: '$noticeCount',
                        icon: Icons.campaign_rounded,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _MetricCard(
                        label: 'Largest section',
                        value: largestSection,
                        icon: Icons.insights_rounded,
                      ),
                    ),
                  ],
                );
              },
            ),
          const SizedBox(height: 22),
          const _ScreenHeading(
            title: 'Quick actions',
            subtitle: 'Frequently used Secretariat tasks',
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = (constraints.maxWidth - 10) / 2;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: width,
                    child: _QuickActionCard(
                      icon: Icons.add_alert_rounded,
                      title: 'Create notice',
                      subtitle: 'Publish to the congregation',
                      onTap: onCreateNotice,
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: _QuickActionCard(
                      icon: Icons.fact_check_outlined,
                      title: 'Review recoveries',
                      subtitle: recoveryCount == 0
                          ? 'No pending requests'
                          : '$recoveryCount awaiting review',
                      onTap: onOpenRecoveries,
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: _QuickActionCard(
                      icon: Icons.manage_search_rounded,
                      title: 'Find a member',
                      subtitle: 'Search the member register',
                      onTap: onOpenMembers,
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: _QuickActionCard(
                      icon: Icons.file_download_outlined,
                      title: 'Export register',
                      subtitle: canExport ? 'Share as Excel' : 'No members yet',
                      onTap: canExport ? onExportMembers : null,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 22),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.notifications_active_outlined,
                        size: 20,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Pending items',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _PendingItemRow(
                    label: 'Member recovery requests',
                    value: recoveryCount == 0
                        ? 'None awaiting review'
                        : '$recoveryCount awaiting review',
                    actionLabel: 'Review',
                    onTap: onOpenRecoveries,
                  ),
                  const Divider(height: 22),
                  _PendingItemRow(
                    label: 'Church notices',
                    value: noticeCount == 0
                        ? 'No notices published'
                        : '$noticeCount published and managed',
                    actionLabel: 'Manage',
                    onTap: onOpenNotices,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScreenHeading extends StatelessWidget {
  const _ScreenHeading({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 3),
          Text(
            subtitle!,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: colors.primary),
            ),
            const SizedBox(height: 10),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontSize: 11,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: enabled
                      ? colors.secondaryContainer
                      : colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  icon,
                  size: 19,
                  color: enabled
                      ? colors.onSecondaryContainer
                      : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: enabled ? colors.onSurface : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 10.5,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingItemRow extends StatelessWidget {
  const _PendingItemRow({
    required this.label,
    required this.value,
    required this.actionLabel,
    required this.onTap,
  });

  final String label;
  final String value;
  final String actionLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        TextButton(onPressed: onTap, child: Text(actionLabel)),
      ],
    );
  }
}

class _NoticesScreen extends StatelessWidget {
  const _NoticesScreen({
    required this.notices,
    required this.loading,
    required this.onRefresh,
    required this.onCreate,
    required this.onEdit,
    required this.onDelete,
  });

  final List<Map<String, dynamic>> notices;
  final bool loading;
  final Future<void> Function() onRefresh;
  final VoidCallback onCreate;
  final Future<void> Function([Map<String, dynamic>? existing]) onEdit;
  final Future<void> Function(Map<String, dynamic> item) onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 104),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ScreenHeading(
                  title: 'Church notices',
                  subtitle: notices.isEmpty
                      ? 'Publish updates for the congregation'
                      : '${notices.length} ${notices.length == 1 ? 'notice' : 'notices'} in the church feed',
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.tonalIcon(
                onPressed: onCreate,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (loading)
            const Padding(
              padding: EdgeInsets.all(44),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (notices.isEmpty)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.campaign_outlined,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No notices published',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Create the first notice to share announcements, events and service updates.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: onCreate,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Create notice'),
                    ),
                  ],
                ),
              ),
            )
          else
            for (final item in notices)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _NoticeCard(
                  item: item,
                  onEdit: () => onEdit(item),
                  onDelete: () => onDelete(item),
                ),
              ),
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.item,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, dynamic> item;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final title = item['title']?.toString() ?? '';
    final body = item['body']?.toString().trim() ?? '';
    final category = item['category']?.toString() ?? 'Announcement';
    final published = item['is_published'] == true;
    final eventDate = item['event_date']?.toString().split('T').first;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 13, 6, 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.campaign_rounded,
                  size: 20,
                  color: colors.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800, height: 1.25),
                    ),
                    if (body.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _StatusChip(
                          label: published ? 'Published' : 'Draft',
                          color: published ? colors.secondary : colors.tertiary,
                        ),
                        Text(
                          category,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (eventDate != null && eventDate.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.event_outlined,
                                size: 12,
                                color: colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                eventDate,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Notice actions',
                onSelected: (value) {
                  if (value == 'edit') onEdit();
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.edit_outlined, size: 19),
                      title: Text('Edit notice'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.delete_outline_rounded, size: 19),
                      title: Text('Delete notice'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecoveriesScreen extends StatelessWidget {
  const _RecoveriesScreen({
    required this.requests,
    required this.loading,
    required this.reviewingRequestId,
    required this.candidatesFor,
    required this.reasonLabel,
    required this.onRefresh,
    required this.onReview,
  });

  final List<Map<String, dynamic>> requests;
  final bool loading;
  final String? reviewingRequestId;
  final List<Map<String, dynamic>> Function(Map<String, dynamic> request)
  candidatesFor;
  final String Function(String reason) reasonLabel;
  final Future<void> Function() onRefresh;
  final Future<void> Function(Map<String, dynamic> request, String action)
  onReview;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          _ScreenHeading(
            title: 'Account recoveries',
            subtitle: requests.isEmpty
                ? 'Requests for Secretariat review appear here'
                : '${requests.length} pending ${requests.length == 1 ? 'request' : 'requests'} awaiting decision',
          ),
          const SizedBox(height: 14),
          if (loading)
            const Padding(
              padding: EdgeInsets.all(44),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (requests.isEmpty)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.fact_check_outlined,
                        color: colors.onSecondaryContainer,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No pending recovery requests',
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'When a member asks to reconnect an existing record, the request appears here for review.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            for (final request in requests)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _RecoveryRequestCard(
                  request: request,
                  candidates: candidatesFor(request),
                  reasonLabel: reasonLabel,
                  reviewing:
                      reviewingRequestId != null &&
                      reviewingRequestId == request['request_id']?.toString(),
                  anyReviewing: reviewingRequestId != null,
                  onReview: (action) => onReview(request, action),
                ),
              ),
        ],
      ),
    );
  }
}

class _RecoveryRequestCard extends StatelessWidget {
  const _RecoveryRequestCard({
    required this.request,
    required this.candidates,
    required this.reasonLabel,
    required this.reviewing,
    required this.anyReviewing,
    required this.onReview,
  });

  final Map<String, dynamic> request;
  final List<Map<String, dynamic>> candidates;
  final String Function(String reason) reasonLabel;
  final bool reviewing;
  final bool anyReviewing;
  final ValueChanged<String> onReview;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final name = request['submitted_name']?.toString() ?? 'Unknown name';
    final phone = request['submitted_phone']?.toString() ?? 'Unknown phone';
    final section = request['submitted_section']?.toString() ?? 'Unknown';
    final reason = reasonLabel(request['reason']?.toString() ?? '');
    final submitted = request['created_at']?.toString().split('T').first;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 21,
                  backgroundColor: colors.secondaryContainer,
                  child: Text(
                    secretariatMemberInitials(name),
                    style: TextStyle(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Section $section  •  $phone',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _StatusChip(label: 'PENDING', color: colors.tertiary),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 17,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          reason,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(height: 1.35),
                        ),
                        if (submitted != null && submitted.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Submitted $submitted',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.people_alt_outlined,
                  size: 17,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    candidates.isEmpty
                        ? 'No matching existing record found'
                        : '${candidates.length} possible existing ${candidates.length == 1 ? 'record' : 'records'}',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            if (candidates.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final candidate in candidates)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                candidate['name']?.toString() ?? 'Unknown name',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${candidate['section'] ?? 'No section'}  •  '
                                '${candidate['phone'] ?? 'No phone'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                              if (recoveryCandidateLinkedToAnotherAccount(
                                candidate,
                              ))
                                Text(
                                  'Currently linked to another app account',
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: colors.error,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 6),
            if (reviewing)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: LinearProgressIndicator(minHeight: 3),
              ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (candidates.isNotEmpty)
                  FilledButton.tonal(
                    onPressed: anyReviewing
                        ? null
                        : () => onReview('reconnect'),
                    child: const Text('Reconnect existing'),
                  ),
                OutlinedButton(
                  onPressed: anyReviewing
                      ? null
                      : () => onReview('register_new'),
                  child: const Text('Register as new'),
                ),
                TextButton(
                  onPressed: anyReviewing ? null : () => onReview('reject'),
                  style: TextButton.styleFrom(foregroundColor: colors.error),
                  child: const Text('Reject'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MembersScreen extends StatelessWidget {
  const _MembersScreen({
    required this.members,
    required this.totalMembers,
    required this.loading,
    required this.searchController,
    required this.selectedSection,
    required this.query,
    required this.onQueryChanged,
    required this.onSectionChanged,
    required this.onRefresh,
    required this.onExport,
  });

  final List<Map<String, dynamic>> members;
  final int totalMembers;
  final bool loading;
  final TextEditingController searchController;
  final String selectedSection;
  final String query;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onSectionChanged;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onExport;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final filtering =
        selectedSection != secretariatAllSections || query.trim().isNotEmpty;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ScreenHeading(
                  title: 'Members',
                  subtitle: totalMembers == 0
                      ? 'No registered members yet'
                      : filtering
                      ? '${members.length} of $totalMembers members shown'
                      : '$totalMembers registered ${totalMembers == 1 ? 'member' : 'members'}',
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.tonalIcon(
                onPressed: totalMembers == 0 || loading ? null : onExport,
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: const Text('Excel'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: searchController,
            textInputAction: TextInputAction.search,
            onChanged: onQueryChanged,
            decoration: InputDecoration(
              hintText: 'Search by name, phone or section',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        searchController.clear();
                        onQueryChanged('');
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: selectedSection,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Filter by section',
              prefixIcon: Icon(Icons.groups_outlined),
            ),
            items: [secretariatAllSections, ...memberSections]
                .map(
                  (section) =>
                      DropdownMenuItem(value: section, child: Text(section)),
                )
                .toList(),
            onChanged: (value) {
              if (value != null) onSectionChanged(value);
            },
          ),
          const SizedBox(height: 14),
          if (loading && members.isEmpty)
            const Padding(
              padding: EdgeInsets.all(44),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (totalMembers == 0)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.group_add_outlined,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No registered members yet',
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Members who complete registration appear here.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          else if (members.isEmpty)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  children: [
                    Icon(
                      Icons.search_off_rounded,
                      size: 34,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'No members match this view',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Try a different name, phone number or section.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          else
            for (final member in members)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _MemberCard(member: member),
              ),
        ],
      ),
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.member});

  final Map<String, dynamic> member;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final name = member['name']?.toString() ?? '';
    final phone = member['phone']?.toString() ?? '';
    final section = member['section']?.toString() ?? '';
    final registeredRaw = member['registered_at']?.toString();
    final registered = registeredRaw?.split('T').first;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        child: Row(
          children: [
            CircleAvatar(
              radius: 21,
              backgroundColor: colors.primaryContainer,
              child: Text(
                secretariatMemberInitials(name),
                style: TextStyle(
                  color: colors.onPrimaryContainer,
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    phone,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                  if (registered != null && registered.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Registered $registered',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                section,
                style: TextStyle(
                  color: colors.onSecondaryContainer,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 8.5,
          fontWeight: FontWeight.w900,
          letterSpacing: .7,
        ),
      ),
    );
  }
}
