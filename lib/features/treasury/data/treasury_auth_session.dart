import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../supabase_config.dart';

const _treasuryPkceStoragePrefix = 'rcz_kanyama_treasury_';

class TreasuryAuthSession with WidgetsBindingObserver {
  TreasuryAuthSession._();

  static final instance = TreasuryAuthSession._();

  static const _sessionStorageKey = 'rcz_kanyama_treasury_auth_session';

  Future<SupabaseClient>? _initializing;
  SupabaseClient? _client;
  SharedPreferencesLocalStorage? _storage;

  Future<SupabaseClient> getClient() async {
    final client = _client;
    if (client != null) return client;

    final initializing = _initializing;
    if (initializing != null) return initializing;

    final future = _createClient();
    _initializing = future;
    try {
      final created = await future;
      _client = created;
      return created;
    } finally {
      _initializing = null;
    }
  }

  Future<SupabaseClient> _createClient() async {
    final storage = SharedPreferencesLocalStorage(
      persistSessionKey: _sessionStorageKey,
    );
    await storage.initialize();

    final client = SupabaseClient(
      supabaseUrl,
      supabasePublishableKey,
      authOptions: AuthClientOptions(
        autoRefreshToken: true,
        pkceAsyncStorage: _TreasuryPkceStorage(
          SharedPreferencesGotrueAsyncStorage(),
        ),
      ),
    );
    _storage = storage;
    client.auth.onAuthStateChange.listen(
      (state) => unawaited(_persistAuthState(state.event, state.session)),
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Treasury auth state stream failed: $error');
        debugPrintStack(
          stackTrace: stackTrace,
          label: 'Treasury auth state stream failure',
        );
      },
    );

    final persistedSession = await storage.accessToken();
    if (persistedSession != null) {
      try {
        await client.auth.setInitialSession(persistedSession);
      } catch (error, stackTrace) {
        debugPrint('Stored Treasury session could not be restored: $error');
        debugPrintStack(
          stackTrace: stackTrace,
          label: 'Treasury session restoration failure',
        );
        await storage.removePersistedSession();
      }
    }

    WidgetsBinding.instance.addObserver(this);
    return client;
  }

  Future<void> _persistAuthState(
    AuthChangeEvent event,
    Session? session,
  ) async {
    final storage = _storage;
    if (storage == null) return;
    try {
      if (session != null) {
        await storage.persistSession(jsonEncode(session.toJson()));
      } else if (event == AuthChangeEvent.signedOut) {
        await storage.removePersistedSession();
      }
    } catch (error, stackTrace) {
      debugPrint('Treasury auth session could not be saved: $error');
      debugPrintStack(
        stackTrace: stackTrace,
        label: 'Treasury auth persistence failure',
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final auth = _client?.auth;
    if (state == AppLifecycleState.resumed) {
      auth?.startAutoRefresh();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      auth?.stopAutoRefresh();
    }
  }
}

class _TreasuryPkceStorage extends GotrueAsyncStorage {
  _TreasuryPkceStorage(this._storage);

  final GotrueAsyncStorage _storage;

  @override
  Future<String?> getItem({required String key}) =>
      _storage.getItem(key: '$_treasuryPkceStoragePrefix$key');

  @override
  Future<void> removeItem({required String key}) =>
      _storage.removeItem(key: '$_treasuryPkceStoragePrefix$key');

  @override
  Future<void> setItem({required String key, required String value}) =>
      _storage.setItem(key: '$_treasuryPkceStoragePrefix$key', value: value);
}
