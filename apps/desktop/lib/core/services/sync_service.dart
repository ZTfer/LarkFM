import 'package:isar_community/isar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:larkfm/core/services/supabase_service.dart';
import 'package:larkfm/core/services/sync_mappers.dart';
import 'package:larkfm/core/services/sync_tombstone_store.dart';
import 'package:larkfm/core/utils/logger.dart';
import 'package:larkfm/data/database/isar_service.dart';
import 'package:larkfm/data/datasources/remote_sync_datasource.dart';
import 'package:larkfm/data/models/podcast_model.dart';
import 'package:larkfm/data/models/episode_model.dart';
import 'package:larkfm/data/models/play_history_model.dart';
import 'package:larkfm/data/models/favorite_model.dart';
import 'package:larkfm/data/models/queue_model.dart';

enum SyncStatus { idle, syncing, error }

enum SyncResultStatus { success, partial, pullFailed, skipped, failed }

/// Outcome of one sync cycle.
///
/// [success] means every pull, merge and push step completed and the sync
/// cursor advanced. [partial] and [pullFailed] mean the cursor did not
/// advance, so the next cycle retries the same window.
class SyncResult {
  final SyncResultStatus status;
  final List<String> failedSteps;
  final DateTime? completedAt;
  final Object? error;

  const SyncResult._({
    required this.status,
    this.failedSteps = const [],
    this.completedAt,
    this.error,
  });

  const SyncResult.success(DateTime completedAt)
    : this._(status: SyncResultStatus.success, completedAt: completedAt);

  const SyncResult.partial(List<String> failedSteps)
    : this._(status: SyncResultStatus.partial, failedSteps: failedSteps);

  const SyncResult.pullFailed(Object error)
    : this._(status: SyncResultStatus.pullFailed, error: error);

  const SyncResult.skipped() : this._(status: SyncResultStatus.skipped);

  const SyncResult.failed(Object error)
    : this._(status: SyncResultStatus.failed, error: error);

  bool get isSuccess => status == SyncResultStatus.success;
  bool get cursorAdvanced => status == SyncResultStatus.success;
}

class SyncProgress {
  final int totalItems;
  final int syncedItems;
  final String currentTable;

  const SyncProgress({
    this.totalItems = 0,
    this.syncedItems = 0,
    this.currentTable = '',
  });

  SyncProgress copyWith({
    int? totalItems,
    int? syncedItems,
    String? currentTable,
  }) {
    return SyncProgress(
      totalItems: totalItems ?? this.totalItems,
      syncedItems: syncedItems ?? this.syncedItems,
      currentTable: currentTable ?? this.currentTable,
    );
  }
}

typedef SyncProgressCallback = void Function(SyncProgress progress);

class SyncService {
  static const String _lastSyncTimestampKey = 'last_sync_timestamp';
  static const int _progressNotifyInterval = 5;

  /// Re-pulls a small window before the saved cursor so clock skew between
  /// devices cannot silently skip records. Re-merging rows is idempotent.
  static const Duration _cursorOverlap = Duration(minutes: 2);

  final RemoteSyncDataSource _remoteDataSource;
  final String? Function()? _userIdResolver;
  final SupabaseClient? Function()? _supabaseClientResolver;
  final Isar Function()? _isarResolver;
  final SyncTombstoneStore Function()? _tombstoneStoreResolver;
  SyncProgressCallback? onProgressChanged;
  final List<String> _failedSteps = [];

  // Pending local deletions to propagate to the cloud during push.
  Set<String> _pendingSubscriptionDeletes = {};
  Set<String> _pendingFavoriteDeletes = {};
  Set<String> _pendingQueueDeletes = {};

  // Cloud podcast ids this device has successfully pushed subscriptions for.
  Set<String> _lastPushedSubscriptionIds = {};

  /// Creates a sync service.
  ///
  /// All resolver parameters are optional injection seams for tests; each
  /// falls back to the corresponding production singleton when omitted, so
  /// default construction keeps the production behavior unchanged.
  SyncService({
    RemoteSyncDataSource? remoteDataSource,
    String? Function()? userIdResolver,
    SupabaseClient? Function()? supabaseClientResolver,
    Isar Function()? isarResolver,
    SyncTombstoneStore Function()? tombstoneStoreResolver,
  }) : _remoteDataSource = remoteDataSource ?? RemoteSyncDataSource(),
       _userIdResolver = userIdResolver,
       _supabaseClientResolver = supabaseClientResolver,
       _isarResolver = isarResolver,
       _tombstoneStoreResolver = tombstoneStoreResolver;

  /// Supabase client used for direct table access (profile bootstrap).
  ///
  /// Returns null when no client is available: either an injected resolver
  /// yields null (tests without a real Supabase session) or the global
  /// [SupabaseService] singleton has not been initialized.
  SupabaseClient? get _supabaseClient {
    final resolver = _supabaseClientResolver;
    if (resolver != null) return resolver();
    if (!SupabaseService().isInitialized) return null;
    return SupabaseService().client;
  }

  String? get _userId {
    final override = _userIdResolver?.call();
    if (override != null) return override;
    return _supabaseClient?.auth.currentUser?.id;
  }

  /// Whether a sync cycle is allowed to start.
  ///
  /// When [SyncService._supabaseClientResolver] is injected, readiness is
  /// determined solely by the resolved user id, decoupling tests from the
  /// global [SupabaseService] singleton.
  bool get canSync {
    if (_supabaseClientResolver != null) return _userId != null;
    return SupabaseService().isInitialized && _userId != null;
  }

  Isar get _isar => _isarResolver?.call() ?? IsarService.instance.isar;

  SyncTombstoneStore get _tombstoneStore =>
      _tombstoneStoreResolver?.call() ?? SyncTombstoneStore.instance;

  String? get _scopedLastSyncKey {
    final userId = _userId;
    if (userId == null || userId.isEmpty) return null;
    return '${_lastSyncTimestampKey}_$userId';
  }

  Future<DateTime?> getLastSyncTime() async {
    final key = _scopedLastSyncKey;
    if (key == null) return null;
    final prefs = await SharedPreferences.getInstance();
    final timestamp = prefs.getString(key);
    if (timestamp == null) return null;
    return DateTime.tryParse(timestamp)?.toUtc();
  }

  Future<void> _saveLastSyncTime(DateTime time) async {
    final key = _scopedLastSyncKey;
    if (key == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, time.toUtc().toIso8601String());
  }

  /// Clears the last-sync timestamp for [userId] (used on sign-out).
  static Future<void> clearLastSyncTimeForUser(String userId) async {
    if (userId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('${_lastSyncTimestampKey}_$userId');
  }

  /// Clears the pre-scoping global last-sync key.
  static Future<void> clearLegacyLastSyncTime() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_lastSyncTimestampKey);
  }

  Future<SyncResult> sync() async {
    if (!canSync) {
      Logger.warning('Sync skipped: user not authenticated');
      return const SyncResult.skipped();
    }

    final cycleStartedAt = DateTime.now().toUtc();
    try {
      Logger.info('🔄 [SYNC] Starting sync...');
      _notifyProgress(const SyncProgress(currentTable: 'preparing'));
      _failedSteps.clear();

      await _ensureUserProfile();

      // Legacy one-shot flag: keep marking done without mutating subscription state.
      await _markSubscriptionRepairDone();

      final lastSyncTime = await getLastSyncTime();
      final isFirstSync = lastSyncTime == null;

      Logger.info(
        '🔄 [SYNC] First sync: $isFirstSync, last sync: $lastSyncTime',
      );

      // Pull first so the push phase operates on the merged local state.
      // This prevents this device from deleting cloud records that other
      // devices uploaded but this device has not pulled yet.
      final pullSince = lastSyncTime?.subtract(_cursorOverlap);
      final pullsSucceeded = await _pullAndMergeCloudChanges(pullSince);

      if (!pullsSucceeded) {
        Logger.warning(
          '⚠️ [SYNC] Pull failed; skipping push to avoid overwriting cloud data',
        );
        _notifyProgress(const SyncProgress(currentTable: 'pull_failed'));
        return SyncResult.pullFailed(
          StateError('One or more pull steps failed'),
        );
      }

      await _pushLocalChanges(lastSyncTime);

      final now = DateTime.now();
      if (_failedSteps.isEmpty) {
        // Local writes can arrive after this cycle has read a table for push.
        await _saveLastSyncTime(cycleStartedAt);
        Logger.info('✅ [SYNC] Sync completed at $now');
      } else {
        Logger.warning(
          '⚠️ [SYNC] Sync finished with step failures (${_failedSteps.join(', ')}); '
          'lastSyncTime not advanced',
        );
      }

      _notifyProgress(
        SyncProgress(totalItems: 0, syncedItems: 0, currentTable: 'completed'),
      );

      return _failedSteps.isEmpty
          ? SyncResult.success(now)
          : SyncResult.partial(List.unmodifiable(_failedSteps));
    } catch (e, stackTrace) {
      Logger.error('❌ [SYNC] Sync failed', error: e, stackTrace: stackTrace);
      _notifyProgress(const SyncProgress(currentTable: 'failed'));
      return SyncResult.failed(e);
    }
  }

  Future<void> _markSubscriptionRepairDone() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('sync_subscription_repair_done') ?? false) return;
    await prefs.setBool('sync_subscription_repair_done', true);
  }

  Future<void> _ensureUserProfile() async {
    final userId = _userId;
    if (userId == null) return;

    final client = _supabaseClient;
    if (client == null) return;

    try {
      final existing = await client
          .from('profiles')
          .select('id')
          .eq('id', userId)
          .maybeSingle();

      if (existing == null) {
        final user = client.auth.currentUser;
        await client.from('profiles').insert({
          'id': userId,
          'email': user?.email,
          'full_name': user?.userMetadata?['name'],
          'is_premium': false,
        });
        Logger.info('Created user profile for sync');
      }
    } catch (e, stackTrace) {
      Logger.error(
        '[SYNC] Failed to ensure user profile',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  // ========== Pull cloud changes ==========

  /// Pulls cloud changes into local storage.
  ///
  /// Returns false when any fetch failed, in which case the caller must not
  /// push: local state is stale and pushing could overwrite newer cloud data.
  /// Per-record merge failures are counted separately: they block cursor
  /// advancement (via [_allStepsSucceeded]) but do not block the push phase.
  Future<bool> _pullAndMergeCloudChanges(DateTime? since) async {
    // Load pending local deletions so the merge phase does not re-add
    // records the user has deleted locally but not yet pushed.
    final tombstones = _tombstoneStore;
    _pendingSubscriptionDeletes = await tombstones.pendingSubscriptionDeletes();
    _pendingFavoriteDeletes = await tombstones.pendingFavoriteDeletes();
    _pendingQueueDeletes = await tombstones.pendingQueueDeletes();
    _lastPushedSubscriptionIds = await tombstones.lastPushedSubscriptionIds();

    Future<bool> pullStep(
      String stepName,
      Future<List<Map<String, dynamic>>> Function() fetch,
      Future<void> Function(List<Map<String, dynamic>>) merge,
    ) async {
      final List<Map<String, dynamic>> cloudRows;
      try {
        cloudRows = await fetch();
      } catch (e, stackTrace) {
        _recordStepFailure(stepName);
        Logger.error(
          '[SYNC] Pull step "$stepName" failed; aborting pull and push',
          error: e,
          stackTrace: stackTrace,
        );
        return false;
      }

      try {
        await merge(cloudRows);
      } catch (e, stackTrace) {
        _recordStepFailure(stepName);
        Logger.error(
          '[SYNC] Merge step "$stepName" left records unmerged; '
          'sync cursor will not advance',
          error: e,
          stackTrace: stackTrace,
        );
      }
      return true;
    }

    _notifyProgress(const SyncProgress(currentTable: 'podcasts'));
    if (!await pullStep(
      'pull_podcasts',
      () => _remoteDataSource.fetchPodcastsUpdatedAfter(since),
      _mergePodcastsFromCloud,
    )) {
      return false;
    }

    _notifyProgress(const SyncProgress(currentTable: 'episodes'));
    if (!await pullStep(
      'pull_episodes',
      () => _remoteDataSource.fetchEpisodesUpdatedAfter(since),
      _mergeEpisodesFromCloud,
    )) {
      return false;
    }

    _notifyProgress(const SyncProgress(currentTable: 'subscriptions'));
    if (!await pullStep(
      'pull_subscriptions',
      _remoteDataSource.fetchUserPodcastSubscriptions,
      _mergeSubscriptionsFromCloud,
    )) {
      return false;
    }

    _notifyProgress(const SyncProgress(currentTable: 'playback_history'));
    if (!await pullStep(
      'pull_playback_history',
      () => _remoteDataSource.fetchPlaybackHistoryUpdatedAfter(since),
      _mergePlaybackHistoryFromCloud,
    )) {
      return false;
    }

    _notifyProgress(const SyncProgress(currentTable: 'favorites'));
    if (!await pullStep(
      'pull_favorites',
      _remoteDataSource.fetchFavorites,
      _mergeFavoritesFromCloud,
    )) {
      return false;
    }

    _notifyProgress(const SyncProgress(currentTable: 'queue_items'));
    if (!await pullStep(
      'pull_queue_items',
      _remoteDataSource.fetchQueueItems,
      _mergeQueueItemsFromCloud,
    )) {
      return false;
    }

    return true;
  }

  // ========== Push local changes ==========

  Future<void> _pushLocalChanges(DateTime? since) async {
    final isar = _isar;

    _notifyProgress(const SyncProgress(currentTable: 'push_podcasts'));
    await _safeStep('push_podcasts', () async {
      final localPodcasts = await isar.podcasts.where().findAll();
      final changedPodcasts = localPodcasts
          .where((p) => _changedSince(p.supabaseId, p.lastUpdated, since))
          .toList();
      if (changedPodcasts.isNotEmpty) {
        final podcastMaps = changedPodcasts
            .where((p) => p.itunesId != null && p.itunesId!.isNotEmpty)
            .map(_podcastToCloudMap)
            .where((m) => m['id'] != null || m['itunes_id'] != null)
            .map((m) {
              m.remove('id');
              return m;
            })
            .toList();
        if (podcastMaps.isNotEmpty) {
          final results = await _remoteDataSource.upsertPodcasts(podcastMaps);
          await _updatePodcastSupabaseIds(changedPodcasts, results);
        }
      }
    });

    _notifyProgress(const SyncProgress(currentTable: 'push_episodes'));
    await _safeStep('push_episodes', () async {
      final localEpisodes = await isar.episodes.where().findAll();

      await _backfillEpisodePodcastITunesId(isar, localEpisodes);

      final changedEpisodes = localEpisodes
          .where((e) => _changedSince(e.supabaseId, e.updatedAt, since))
          .toList();
      if (changedEpisodes.isNotEmpty) {
        final episodeMaps = changedEpisodes
            .map(_episodeToCloudMap)
            .where((m) => m.containsKey('podcast_id') && m.containsKey('guid'))
            .map((m) {
              m.remove('id');
              return m;
            })
            .toList();
        if (episodeMaps.isNotEmpty) {
          final results = await _remoteDataSource.upsertEpisodes(episodeMaps);
          await _updateEpisodeSupabaseIds(changedEpisodes, results);
        }
      }
    });

    _notifyProgress(const SyncProgress(currentTable: 'push_subscriptions'));
    await _safeStep('push_subscriptions', () async {
      final tombstones = _tombstoneStore;
      final localPodcasts = await isar.podcasts.where().findAll();
      final subscribedPodcasts = localPodcasts
          .where((p) => p.isSubscribed)
          .toList();
      final localSubscribedCloudIds = <String>{};

      if (subscribedPodcasts.isNotEmpty) {
        final subscriptionMaps = <Map<String, dynamic>>[];
        for (final podcast in subscribedPodcasts) {
          if (podcast.supabaseId != null) {
            localSubscribedCloudIds.add(podcast.supabaseId!);
            subscriptionMaps.add({
              'podcast_id': podcast.supabaseId,
              'subscribed_at': podcast.subscribedAt?.toIso8601String(),
            });
          }
        }
        if (subscriptionMaps.isNotEmpty) {
          await _remoteDataSource.upsertUserPodcastSubscriptions(
            subscriptionMaps,
          );
        }
      }

      // Subscriptions present locally again win over pending deletes.
      await tombstones.resolveSubscriptionDeletes(localSubscribedCloudIds);
      _pendingSubscriptionDeletes.removeAll(localSubscribedCloudIds);

      // Propagate local unsubscribes via explicit tombstones instead of
      // mirror-deleting every cloud record missing locally, which would
      // delete data other devices just uploaded.
      await _propagateTombstoneDeletes(
        pending: _pendingSubscriptionDeletes,
        deleteRemote: _remoteDataSource.deleteUserPodcastSubscription,
        entityLabel: 'subscription',
        resolve: tombstones.resolveSubscriptionDeletes,
      );

      // Snapshot the subscriptions just pushed, so pull-side unsubscribes
      // never wipe subscriptions that were never pushed successfully.
      await tombstones.saveLastPushedSubscriptionIds(localSubscribedCloudIds);
    });

    _notifyProgress(const SyncProgress(currentTable: 'push_playback_history'));
    await _safeStep('push_playback_history', () async {
      final localHistory = await isar.playHistorys.where().findAll();
      final changedHistory = localHistory
          .where((h) => _changedSince(h.supabaseId, h.lastUpdateTime, since))
          .toList();
      if (changedHistory.isNotEmpty) {
        final historyMaps = <Map<String, dynamic>>[];
        for (final history in changedHistory) {
          if (history.supabaseId != null || history.episodeId > 0) {
            historyMaps.add(_playHistoryToCloudMap(history));
          }
        }
        if (historyMaps.isNotEmpty) {
          final results = await _remoteDataSource.upsertPlaybackHistory(
            historyMaps,
          );
          await _updatePlayHistorySupabaseIds(changedHistory, results);
        }
      }
    });

    _notifyProgress(const SyncProgress(currentTable: 'push_favorites'));
    await _safeStep('push_favorites', () async {
      final tombstones = _tombstoneStore;
      final localFavorites = await isar.favorites.where().findAll();
      final changedFavorites = localFavorites
          .where((f) => _changedSince(f.supabaseId, f.createdAt, since))
          .toList();
      final localFavoriteEpisodeCloudIds = <String>{};

      if (changedFavorites.isNotEmpty) {
        final favoriteMaps = <Map<String, dynamic>>[];
        for (final fav in changedFavorites) {
          final map = _favoriteToCloudMap(fav);
          favoriteMaps.add(map);
          final episodeCloudId = map['episode_id']?.toString();
          if (episodeCloudId != null) {
            localFavoriteEpisodeCloudIds.add(episodeCloudId);
          }
        }
        if (favoriteMaps.isNotEmpty) {
          final results = await _remoteDataSource.upsertFavorites(favoriteMaps);
          await _updateFavoriteSupabaseIds(changedFavorites, results);
        }
      }

      // Favorites present locally again win over pending deletes.
      await tombstones.resolveFavoriteDeletes(localFavoriteEpisodeCloudIds);
      _pendingFavoriteDeletes.removeAll(localFavoriteEpisodeCloudIds);

      // Propagate local unfavorites via explicit tombstones instead of
      // mirror-deleting every cloud record missing locally.
      await _propagateTombstoneDeletes(
        pending: _pendingFavoriteDeletes,
        deleteRemote: _remoteDataSource.deleteFavorite,
        entityLabel: 'favorite',
        resolve: tombstones.resolveFavoriteDeletes,
      );
    });

    _notifyProgress(const SyncProgress(currentTable: 'push_queue_items'));
    await _safeStep('push_queue_items', () async {
      final tombstones = _tombstoneStore;
      final localQueue = await isar.queues.where().findAll();
      final localQueueEpisodeCloudIds = <String>{};

      if (localQueue.isNotEmpty) {
        final queueMaps = <Map<String, dynamic>>[];
        for (final item in localQueue) {
          final map = _queueItemToCloudMap(item);
          queueMaps.add(map);
          final episodeCloudId = map['episode_id']?.toString();
          if (episodeCloudId != null) {
            localQueueEpisodeCloudIds.add(episodeCloudId);
          }
        }
        if (queueMaps.isNotEmpty) {
          final results = await _remoteDataSource.upsertQueueItems(queueMaps);
          await _updateQueueSupabaseIds(localQueue, results);
        }
      }

      // Queue items present locally again win over pending deletes.
      await tombstones.resolveQueueDeletes(localQueueEpisodeCloudIds);
      _pendingQueueDeletes.removeAll(localQueueEpisodeCloudIds);

      // Differential delete: only remove items the user explicitly removed
      // locally, avoiding the non-atomic "delete all then re-insert".
      await _propagateTombstoneDeletes(
        pending: _pendingQueueDeletes,
        deleteRemote: _remoteDataSource.deleteQueueItem,
        entityLabel: 'queue item',
        resolve: tombstones.resolveQueueDeletes,
      );
    });
  }

  /// Deletes each pending cloud row and resolves the tombstones that were
  /// deleted successfully. A failed delete stays pending for the next sync.
  Future<void> _propagateTombstoneDeletes({
    required Set<String> pending,
    required Future<void> Function(String cloudId) deleteRemote,
    required String entityLabel,
    required Future<void> Function(Set<String> confirmed) resolve,
  }) async {
    final confirmed = <String>{};
    var failures = 0;
    for (final pendingId in pending) {
      final cloudId = pendingId.trim();
      if (cloudId.isEmpty) continue;
      try {
        await deleteRemote(cloudId);
        confirmed.add(pendingId);
        Logger.info('[SYNC] Deleted cloud $entityLabel $cloudId');
      } catch (e) {
        failures++;
        Logger.error(
          '[SYNC] Failed to delete cloud $entityLabel $cloudId',
          error: e,
        );
      }
    }
    await resolve(confirmed);
    pending.removeAll(confirmed);
    if (failures > 0) {
      throw StateError(
        '$failures $entityLabel cloud delete(s) failed; will retry',
      );
    }
  }

  // ========== Merge cloud data into local Isar ==========

  Future<void> _mergePodcastsFromCloud(
    List<Map<String, dynamic>> cloudPodcasts,
  ) async {
    if (cloudPodcasts.isEmpty) return;
    final isar = _isar;
    int count = 0;
    var failures = 0;
    await isar.writeTxn(() async {
      final existingPodcasts = await isar.podcasts.where().findAll();
      final podcastsByItunes = <String, Podcast>{};
      final podcastsByCloud = <String, Podcast>{};
      for (final podcast in existingPodcasts) {
        final itunesId = podcast.itunesId;
        if (itunesId != null && itunesId.isNotEmpty) {
          podcastsByItunes.putIfAbsent(itunesId, () => podcast);
        }
        final cloudId = podcast.supabaseId;
        if (cloudId != null && cloudId.isNotEmpty) {
          podcastsByCloud.putIfAbsent(cloudId, () => podcast);
        }
      }

      for (final cloudPodcast in cloudPodcasts) {
        try {
          final cloudId = cloudPodcast['id']?.toString();
          final itunesId = cloudPodcast['itunes_id'] as String?;

          Podcast? local;
          if (itunesId != null && itunesId.isNotEmpty) {
            local = podcastsByItunes[itunesId];
          }
          if (local == null && cloudId != null) {
            local = podcastsByCloud[cloudId];
          }

          if (local != null) {
            // Compare content timestamps, not the row's write time: every
            // push restamps `updated_at`, which must not masquerade as a
            // content change or clobber the local "last updated" display.
            final cloudContentUpdatedAt =
                _parseDateTime(cloudPodcast['last_updated']) ??
                _parseDateTime(cloudPodcast['updated_at']);
            final acceptContent =
                cloudContentUpdatedAt != null &&
                cloudContentUpdatedAt.isAfter(local.lastUpdated);
            if (acceptContent ||
                (local.supabaseId == null && cloudId != null)) {
              if (acceptContent) _updatePodcastFromCloud(local, cloudPodcast);
              local.supabaseId ??= cloudId;
              await isar.podcasts.put(local);
              if (cloudId != null) podcastsByCloud[cloudId] = local;
              if (itunesId != null) podcastsByItunes[itunesId] = local;
            }
          } else {
            final newPodcast = _podcastFromCloud(cloudPodcast);
            await isar.podcasts.put(newPodcast);
            if (itunesId != null && itunesId.isNotEmpty) {
              podcastsByItunes.putIfAbsent(itunesId, () => newPodcast);
            }
            if (cloudId != null && cloudId.isNotEmpty) {
              podcastsByCloud.putIfAbsent(cloudId, () => newPodcast);
            }
          }
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to merge podcast record: ${cloudPodcast['id']}',
            error: e,
          );
        }

        count++;
        if (count % _progressNotifyInterval == 0) {
          _notifyProgress(
            SyncProgress(
              totalItems: cloudPodcasts.length,
              syncedItems: count,
              currentTable: 'podcasts',
            ),
          );
        }
      }
    });

    if (failures > 0) {
      throw StateError('$failures podcast record(s) failed to merge');
    }
  }

  Future<void> _mergeEpisodesFromCloud(
    List<Map<String, dynamic>> cloudEpisodes,
  ) async {
    if (cloudEpisodes.isEmpty) return;
    final isar = _isar;
    int count = 0;
    var failures = 0;
    await isar.writeTxn(() async {
      final storedEpisodes = await isar.episodes.where().findAll();
      final episodesByPodcastAndGuid = <(int, String), Episode>{};
      final episodesByCloud = <String, Episode>{};
      for (final episode in storedEpisodes) {
        final guid = episodeCloudGuid(episode);
        if (guid != null) {
          episodesByPodcastAndGuid.putIfAbsent((
            episode.podcastId,
            guid,
          ), () => episode);
        }
        final cloudId = episode.supabaseId;
        if (cloudId != null && cloudId.isNotEmpty) {
          episodesByCloud.putIfAbsent(cloudId, () => episode);
        }
      }
      final podcastsByCloud = await _podcastsByCloudID(isar);

      for (final cloudEpisode in cloudEpisodes) {
        try {
          final cloudId = cloudEpisode['id']?.toString();
          final guid = cloudEpisode['guid'] as String?;

          final podcastCloudId = cloudEpisode['podcast_id']?.toString();
          final podcast = podcastsByCloud[podcastCloudId];
          if (podcast == null) continue;

          final key = guid == null || guid.isEmpty ? null : (podcast.id, guid);
          var local = episodesByPodcastAndGuid[key];
          if (local == null && cloudId != null) {
            final mapped = episodesByCloud[cloudId];
            if (mapped?.podcastId == podcast.id) local = mapped;
          }

          if (local != null) {
            final cloudUpdatedAt = _parseDateTime(cloudEpisode['updated_at']);
            final acceptContent =
                cloudUpdatedAt != null &&
                cloudUpdatedAt.isAfter(local.updatedAt);
            if (acceptContent ||
                (cloudId != null && local.supabaseId != cloudId)) {
              if (acceptContent) _updateEpisodeFromCloud(local, cloudEpisode);
              local.supabaseId = cloudId ?? local.supabaseId;
              await isar.episodes.put(local);
            }
          } else {
            local = _episodeFromCloud(cloudEpisode, podcast);
            await isar.episodes.put(local);
          }
          if (key != null) episodesByPodcastAndGuid[key] = local;
          if (cloudId != null) episodesByCloud[cloudId] = local;
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to merge episode record: ${cloudEpisode['id']}',
            error: e,
          );
        }

        count++;
        if (count % _progressNotifyInterval == 0) {
          _notifyProgress(
            SyncProgress(
              totalItems: cloudEpisodes.length,
              syncedItems: count,
              currentTable: 'episodes',
            ),
          );
        }
      }
    });

    if (failures > 0) {
      throw StateError('$failures episode record(s) failed to merge');
    }
  }

  Future<void> _mergeSubscriptionsFromCloud(
    List<Map<String, dynamic>> cloudSubscriptions,
  ) async {
    final isar = _isar;
    var failures = 0;

    final subscribedPodcastCloudIds = <String>{};
    for (final sub in cloudSubscriptions) {
      final podcastCloudId = sub['podcast_id']?.toString();
      if (podcastCloudId != null) {
        subscribedPodcastCloudIds.add(podcastCloudId);
      }
    }
    await isar.writeTxn(() async {
      final allPodcasts = await isar.podcasts.where().findAll();
      final podcastsByCloud = <String, List<Podcast>>{};
      for (final podcast in allPodcasts) {
        final cloudId = podcast.supabaseId;
        if (cloudId != null && cloudId.isNotEmpty) {
          podcastsByCloud.putIfAbsent(cloudId, () => []).add(podcast);
        }
      }

      for (final sub in cloudSubscriptions) {
        try {
          final podcastCloudId = sub['podcast_id']?.toString();
          if (podcastCloudId == null) continue;
          // Do not re-subscribe podcasts the user deleted locally and whose
          // deletion has not been pushed to the cloud yet.
          if (_pendingSubscriptionDeletes.contains(podcastCloudId)) continue;

          final podcasts = podcastsByCloud[podcastCloudId] ?? const [];
          for (final podcast in podcasts) {
            if (!podcast.isSubscribed) {
              podcast.isSubscribed = true;
              podcast.subscribedAt = _parseDateTime(sub['subscribed_at']);
              await isar.podcasts.put(podcast);
            }
          }
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to merge subscription record: ${sub['podcast_id']}',
            error: e,
          );
        }
      }

      // Propagate unsubscribes made on other devices: local subscriptions
      // known to the cloud but absent from the cloud list were deleted
      // elsewhere. Restricted to podcasts this device successfully pushed
      // before, so a subscription whose push failed is never wiped by a
      // stale cloud view.
      for (final podcast in allPodcasts) {
        if (!podcast.isSubscribed) continue;
        try {
          if (podcast.supabaseId != null &&
              _lastPushedSubscriptionIds.contains(podcast.supabaseId) &&
              !subscribedPodcastCloudIds.contains(podcast.supabaseId)) {
            Logger.info(
              '[SYNC] Unsubscribing local podcast (not in cloud): ${podcast.title}',
            );
            podcast.isSubscribed = false;
            podcast.subscribedAt = null;
            await isar.podcasts.put(podcast);
          }
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to unsubscribe podcast: ${podcast.title}',
            error: e,
          );
        }
      }
    });

    if (failures > 0) {
      throw StateError('$failures subscription record(s) failed to merge');
    }
  }

  Future<void> _mergePlaybackHistoryFromCloud(
    List<Map<String, dynamic>> cloudHistory,
  ) async {
    if (cloudHistory.isEmpty) return;
    final isar = _isar;
    int count = 0;
    var failures = 0;
    await isar.writeTxn(() async {
      final historyByCloud = <String, PlayHistory>{};
      final historyByEpisode = <int, PlayHistory>{};
      for (final row in await isar.playHistorys.where().findAll()) {
        final cloudId = row.supabaseId;
        if (cloudId != null && cloudId.isNotEmpty) {
          historyByCloud.putIfAbsent(cloudId, () => row);
        }
        historyByEpisode.putIfAbsent(row.episodeId, () => row);
      }
      final episodesByCloud = await _episodesByCloudID(isar);

      for (final cloudRecord in cloudHistory) {
        try {
          final cloudId = cloudRecord['id']?.toString();
          final episodeCloudId = cloudRecord['episode_id']?.toString();

          PlayHistory? local;
          if (cloudId != null) {
            local = historyByCloud[cloudId];
          }

          final episode = episodeCloudId == null
              ? null
              : episodesByCloud[episodeCloudId];
          if (local == null && episode != null) {
            local = historyByEpisode[episode.id];
          }

          if (local != null) {
            final cloudUpdateTime = _parseDateTime(
              cloudRecord['last_update_time'],
            );
            if (cloudUpdateTime != null &&
                cloudUpdateTime.isAfter(local.lastUpdateTime)) {
              _updatePlayHistoryFromCloud(local, cloudRecord);
              await isar.playHistorys.put(local);
            }
          } else {
            final newHistory = episode == null
                ? null
                : _playHistoryFromCloud(cloudRecord, episode);
            if (newHistory != null) {
              await isar.playHistorys.put(newHistory);
              if (cloudId != null && cloudId.isNotEmpty) {
                historyByCloud.putIfAbsent(cloudId, () => newHistory);
              }
              historyByEpisode.putIfAbsent(
                newHistory.episodeId,
                () => newHistory,
              );
            }
          }
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to merge playback history record: ${cloudRecord['id']}',
            error: e,
          );
        }

        count++;
        if (count % _progressNotifyInterval == 0) {
          _notifyProgress(
            SyncProgress(
              totalItems: cloudHistory.length,
              syncedItems: count,
              currentTable: 'playback_history',
            ),
          );
        }
      }
    });

    if (failures > 0) {
      throw StateError('$failures playback history record(s) failed to merge');
    }
  }

  Future<void> _mergeFavoritesFromCloud(
    List<Map<String, dynamic>> cloudFavorites,
  ) async {
    // Do not early-return on empty cloud list: an empty list still means
    // "propagate full clear" for local favorites that already have supabaseId.
    final isar = _isar;
    var failures = 0;

    final cloudFavoriteRowIds = <String>{};
    for (final cloudFav in cloudFavorites) {
      final cloudId = cloudFav['id']?.toString();
      if (cloudId != null) {
        cloudFavoriteRowIds.add(cloudId);
      }
    }
    await isar.writeTxn(() async {
      final favoritesByCloud = <String, Favorite>{};
      final favoritesByEpisode = <int, Favorite>{};
      final localFavorites = await isar.favorites.where().findAll();
      for (final row in localFavorites) {
        final cloudId = row.supabaseId;
        if (cloudId != null && cloudId.isNotEmpty) {
          favoritesByCloud.putIfAbsent(cloudId, () => row);
        }
        favoritesByEpisode.putIfAbsent(row.episodeId, () => row);
      }
      final episodesByCloud = await _episodesByCloudID(isar);

      for (final cloudFav in cloudFavorites) {
        try {
          final cloudId = cloudFav['id']?.toString();
          final episodeCloudId = cloudFav['episode_id']?.toString();
          // Skip favorites the user removed locally and whose removal has
          // not been pushed to the cloud yet.
          if (episodeCloudId != null &&
              _pendingFavoriteDeletes.contains(episodeCloudId)) {
            continue;
          }

          Favorite? local;
          if (cloudId != null) {
            local = favoritesByCloud[cloudId];
          }
          final episode = episodeCloudId == null
              ? null
              : episodesByCloud[episodeCloudId];
          if (local == null && episode != null) {
            local = favoritesByEpisode[episode.id];
          }

          if (local == null && episode != null) {
            final newFav = _favoriteFromCloud(cloudFav, episode);
            await isar.favorites.put(newFav);
            if (cloudId != null && cloudId.isNotEmpty) {
              favoritesByCloud.putIfAbsent(cloudId, () => newFav);
            }
            favoritesByEpisode.putIfAbsent(episode.id, () => newFav);
          }
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to merge favorite record: ${cloudFav['id']}',
            error: e,
          );
        }
      }

      // Propagate unfavorites made on other devices: local favorites whose
      // cloud row is known (supabaseId assigned after a successful push) but
      // absent from the cloud list were removed elsewhere.
      for (final fav in localFavorites) {
        try {
          if (fav.supabaseId != null &&
              !cloudFavoriteRowIds.contains(fav.supabaseId)) {
            Logger.info(
              '[SYNC] Removing local favorite (not in cloud): episode_id=${fav.episodeId}',
            );
            await isar.favorites.delete(fav.id);
          }
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to remove local favorite: ${fav.id}',
            error: e,
          );
        }
      }
    });

    if (failures > 0) {
      throw StateError('$failures favorite record(s) failed to merge');
    }
  }

  Future<void> _mergeQueueItemsFromCloud(
    List<Map<String, dynamic>> cloudQueue,
  ) async {
    // Do not early-return on empty cloud list: an empty list still means
    // "propagate full clear" for local queue items that already have supabaseId.
    final isar = _isar;
    var failures = 0;

    final cloudQueueRowIds = <String>{};
    for (final cloudItem in cloudQueue) {
      final cloudId = cloudItem['id']?.toString();
      if (cloudId != null) {
        cloudQueueRowIds.add(cloudId);
      }
    }
    await isar.writeTxn(() async {
      final queueByCloud = <String, Queue>{};
      final queueByEpisode = <int, Queue>{};
      final localQueue = await isar.queues.where().findAll();
      for (final row in localQueue) {
        final cloudId = row.supabaseId;
        if (cloudId != null && cloudId.isNotEmpty) {
          queueByCloud.putIfAbsent(cloudId, () => row);
        }
        queueByEpisode.putIfAbsent(row.episodeId, () => row);
      }
      final episodesByCloud = await _episodesByCloudID(isar);

      for (final cloudItem in cloudQueue) {
        try {
          final cloudId = cloudItem['id']?.toString();
          final episodeCloudId = cloudItem['episode_id']?.toString();
          // Skip queue items the user removed locally and whose removal has
          // not been pushed to the cloud yet.
          if (episodeCloudId != null &&
              _pendingQueueDeletes.contains(episodeCloudId)) {
            continue;
          }

          Queue? local;
          if (cloudId != null) {
            local = queueByCloud[cloudId];
          }
          final episode = episodeCloudId == null
              ? null
              : episodesByCloud[episodeCloudId];
          if (local == null && episode != null) {
            local = queueByEpisode[episode.id];
          }

          if (local != null) {
            _updateQueueFromCloud(local, cloudItem);
            await isar.queues.put(local);
          } else if (episode != null) {
            final newQueue = _queueItemFromCloud(cloudItem, episode);
            await isar.queues.put(newQueue);
            if (cloudId != null && cloudId.isNotEmpty) {
              queueByCloud.putIfAbsent(cloudId, () => newQueue);
            }
            queueByEpisode.putIfAbsent(episode.id, () => newQueue);
          }
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to merge queue item record: ${cloudItem['id']}',
            error: e,
          );
        }
      }

      // Propagate queue removals made on other devices: local queue items
      // known to the cloud (they have a cloud row id) but absent from the
      // cloud list were removed elsewhere.
      for (final item in localQueue) {
        try {
          if (item.supabaseId != null &&
              !cloudQueueRowIds.contains(item.supabaseId)) {
            Logger.info(
              '[SYNC] Removing local queue item (not in cloud): episode_id=${item.episodeId}',
            );
            await isar.queues.delete(item.id);
          }
        } catch (e) {
          failures++;
          Logger.error(
            '[SYNC] Failed to remove local queue item: ${item.id}',
            error: e,
          );
        }
      }
    });

    if (failures > 0) {
      throw StateError('$failures queue record(s) failed to merge');
    }
  }

  // ========== Update supabaseId mappings after push ==========

  Future<void> _updatePodcastSupabaseIds(
    List<Podcast> locals,
    List<Map<String, dynamic>> results,
  ) async {
    if (results.isEmpty) return;
    final isar = _isar;
    final itunesIdToCloudId = <String, String>{};
    for (final r in results) {
      final itunesId = r['itunes_id'] as String?;
      final cloudId = r['id']?.toString();
      if (itunesId != null && cloudId != null) {
        itunesIdToCloudId[itunesId] = cloudId;
      }
    }

    await isar.writeTxn(() async {
      for (final snapshot in locals) {
        final local = await isar.podcasts.get(snapshot.id);
        if (local == null || local.itunesId != snapshot.itunesId) continue;
        if (local.supabaseId == null && local.itunesId != null) {
          final cloudId = itunesIdToCloudId[local.itunesId];
          if (cloudId != null) {
            local.supabaseId = cloudId;
            await isar.podcasts.put(local);
          }
        }
      }
    });
  }

  Future<void> _updateEpisodeSupabaseIds(
    List<Episode> locals,
    List<Map<String, dynamic>> results,
  ) async {
    if (results.isEmpty) return;
    final isar = _isar;
    final cloudIdByPodcastAndGuid = <(String, String), String>{};
    for (final row in results) {
      final podcastID = row['podcast_id']?.toString();
      final guid = row['guid'] as String?;
      final cloudId = row['id']?.toString();
      if (podcastID != null && guid != null && cloudId != null) {
        cloudIdByPodcastAndGuid[(podcastID, guid)] = cloudId;
      }
    }

    await isar.writeTxn(() async {
      final podcastIDs = locals.map((episode) => episode.podcastId).toSet();
      final podcasts = await isar.podcasts.getAll(podcastIDs.toList());
      final podcastCloudIDs = {
        for (final podcast in podcasts)
          if (podcast != null) podcast.id: cloudRowID(podcast.supabaseId),
      };
      for (final snapshot in locals) {
        final local = await isar.episodes.get(snapshot.id);
        if (local == null ||
            episodeCloudGuid(local) != episodeCloudGuid(snapshot) ||
            local.podcastId != snapshot.podcastId) {
          continue;
        }
        final guid = episodeCloudGuid(local);
        final podcastID = podcastCloudIDs[local.podcastId];
        if (guid == null || podcastID == null) continue;
        final cloudId = cloudIdByPodcastAndGuid[(podcastID, guid)];
        if (cloudId != null && local.supabaseId != cloudId) {
          local.supabaseId = cloudId;
          await isar.episodes.put(local);
        }
      }
    });
  }

  Future<void> _updatePlayHistorySupabaseIds(
    List<PlayHistory> locals,
    List<Map<String, dynamic>> results,
  ) async {
    if (results.isEmpty) return;
    final isar = _isar;
    final cloudIdByEpisodeId = {
      for (final r in results) r['episode_id']?.toString(): r['id']?.toString(),
    };
    await isar.writeTxn(() async {
      final episodes = await isar.episodes.getAll(
        locals.map((h) => h.episodeId).toSet().toList(),
      );
      final episodeById = <int, Episode>{};
      for (final episode in episodes) {
        if (episode != null) episodeById[episode.id] = episode;
      }

      for (final snapshot in locals) {
        final local = await isar.playHistorys.get(snapshot.id);
        if (local == null || local.episodeId != snapshot.episodeId) continue;
        if (local.supabaseId != null) continue;
        final episodeCloudId = episodeById[local.episodeId]?.supabaseId;
        final cloudId = cloudIdByEpisodeId[episodeCloudId];
        if (cloudId != null) {
          local.supabaseId = cloudId;
          await isar.playHistorys.put(local);
        }
      }
    });
  }

  Future<void> _updateFavoriteSupabaseIds(
    List<Favorite> locals,
    List<Map<String, dynamic>> results,
  ) async {
    if (results.isEmpty) return;
    final isar = _isar;
    final cloudIdByEpisodeId = {
      for (final r in results) r['episode_id']?.toString(): r['id']?.toString(),
    };
    await isar.writeTxn(() async {
      final episodes = await isar.episodes.getAll(
        locals.map((f) => f.episodeId).toSet().toList(),
      );
      final episodeById = <int, Episode>{};
      for (final episode in episodes) {
        if (episode != null) episodeById[episode.id] = episode;
      }

      for (final snapshot in locals) {
        final local = await isar.favorites.get(snapshot.id);
        if (local == null || local.episodeId != snapshot.episodeId) continue;
        if (local.supabaseId != null) continue;
        final episodeCloudId = episodeById[local.episodeId]?.supabaseId;
        final cloudId = cloudIdByEpisodeId[episodeCloudId];
        if (cloudId != null) {
          local.supabaseId = cloudId;
          await isar.favorites.put(local);
        }
      }
    });
  }

  Future<void> _updateQueueSupabaseIds(
    List<Queue> locals,
    List<Map<String, dynamic>> results,
  ) async {
    if (results.isEmpty) return;
    final isar = _isar;
    final cloudIdByEpisodeId = {
      for (final r in results) r['episode_id']?.toString(): r['id']?.toString(),
    };
    await isar.writeTxn(() async {
      final episodes = await isar.episodes.getAll(
        locals.map((q) => q.episodeId).toSet().toList(),
      );
      final episodeById = <int, Episode>{};
      for (final episode in episodes) {
        if (episode != null) episodeById[episode.id] = episode;
      }

      for (final snapshot in locals) {
        final local = await isar.queues.get(snapshot.id);
        if (local == null || local.episodeId != snapshot.episodeId) continue;
        if (local.supabaseId != null) continue;
        final episodeCloudId = episodeById[local.episodeId]?.supabaseId;
        final cloudId = cloudIdByEpisodeId[episodeCloudId];
        if (cloudId != null) {
          local.supabaseId = cloudId;
          await isar.queues.put(local);
        }
      }
    });
  }

  // ========== Convert local models to cloud maps ==========

  Map<String, dynamic> _podcastToCloudMap(Podcast p) => podcastToCloudMap(p);

  Map<String, dynamic> _episodeToCloudMap(Episode e) {
    final map = episodeToCloudMap(e);

    if (e.podcastId > 0) {
      final isar = _isar;
      final podcast = isar.podcasts.getSync(e.podcastId);
      final podcastId = cloudRowID(podcast?.supabaseId);
      if (podcastId != null) map['podcast_id'] = podcastId;
    }

    return map;
  }

  Map<String, dynamic> _playHistoryToCloudMap(PlayHistory h) {
    final map = playHistoryToCloudMap(h);

    if (h.episodeId > 0) {
      final isar = _isar;
      final episode = isar.episodes.getSync(h.episodeId);
      final epId = cloudRowID(episode?.supabaseId);
      if (epId != null) map['episode_id'] = epId;
      if (episode != null) {
        map['episode_guid'] = episodeCloudGuid(episode);
      }
    }

    return map;
  }

  Map<String, dynamic> _favoriteToCloudMap(Favorite f) {
    final map = favoriteToCloudMap(f);

    if (f.episodeId > 0) {
      final isar = _isar;
      final episode = isar.episodes.getSync(f.episodeId);
      final epId = cloudRowID(episode?.supabaseId);
      if (epId != null) map['episode_id'] = epId;
      if (episode != null) {
        map['episode_guid'] = episodeCloudGuid(episode);
      }
    }

    return map;
  }

  Map<String, dynamic> _queueItemToCloudMap(Queue q) {
    final map = queueItemToCloudMap(q);

    if (q.episodeId > 0) {
      final isar = _isar;
      final episode = isar.episodes.getSync(q.episodeId);
      final epId = cloudRowID(episode?.supabaseId);
      if (epId != null) map['episode_id'] = epId;
      if (episode != null) {
        map['episode_guid'] = episodeCloudGuid(episode);
      }
    }

    return map;
  }

  // ========== Convert cloud maps to local models ==========

  Podcast _podcastFromCloud(Map<String, dynamic> cloud) {
    return Podcast()
      ..supabaseId = cloud['id']?.toString()
      ..title = cloud['title'] as String? ?? ''
      ..author = cloud['author'] as String? ?? ''
      ..description = cloud['description'] as String? ?? ''
      ..isExplicit = cloud['is_explicit'] as bool? ?? false
      ..rssUrl = (cloud['rss_urls'] as List?)?.cast<String>().firstOrNull ?? ''
      ..lastUpdated = _parseDateTime(cloud['last_updated']) ?? DateTime.now()
      ..episodeCount = 0
      ..isSubscribed = false
      ..subtitle = cloud['subtitle'] as String?
      ..websiteUrl = cloud['website_url'] as String?
      ..language = cloud['language'] as String?
      ..categories = (cloud['categories'] as List?)?.cast<String>().toList()
      ..keywords = (cloud['keywords'] as List?)?.cast<String>().toList()
      ..ownerName = cloud['owner_name'] as String?
      ..ownerEmail = cloud['owner_email'] as String?
      ..itunesId = cloud['itunes_id'] as String?
      ..itunesArtworkUrl = cloud['itunes_artwork_url'] as String?
      ..itunesPrimaryGenreName = cloud['itunes_primary_genre_name'] as String?
      ..itunesGenres = (cloud['itunes_genres'] as List?)
          ?.cast<String>()
          .toList()
      ..itunesGenreIds = (cloud['itunes_genre_ids'] as List?)
          ?.cast<String>()
          .toList()
      ..itunesCollectionViewUrl = cloud['itunes_collection_view_url'] as String?
      ..itunesCountry = cloud['itunes_country'] as String?
      ..itunesReleaseDate = _parseDateTime(cloud['itunes_release_date'])
      ..itunesCollectionExplicitness =
          cloud['itunes_collection_explicitness'] as String?
      ..itunesContentAdvisoryRating =
          cloud['itunes_content_advisory_rating'] as String?;
  }

  void _updatePodcastFromCloud(Podcast local, Map<String, dynamic> cloud) {
    local.supabaseId = cloud['id']?.toString() ?? local.supabaseId;
    local.title = cloud['title'] as String? ?? local.title;
    local.author = cloud['author'] as String? ?? local.author;
    local.description = cloud['description'] as String? ?? local.description;
    local.isExplicit = cloud['is_explicit'] as bool? ?? local.isExplicit;
    local.subtitle = cloud['subtitle'] as String? ?? local.subtitle;
    local.websiteUrl = cloud['website_url'] as String? ?? local.websiteUrl;
    local.language = cloud['language'] as String? ?? local.language;
    local.keywords =
        (cloud['keywords'] as List?)?.cast<String>().toList() ?? local.keywords;
    local.ownerName = cloud['owner_name'] as String? ?? local.ownerName;
    local.ownerEmail = cloud['owner_email'] as String? ?? local.ownerEmail;
    local.itunesId = cloud['itunes_id'] as String? ?? local.itunesId;
    local.itunesArtworkUrl =
        cloud['itunes_artwork_url'] as String? ?? local.itunesArtworkUrl;
    local.itunesPrimaryGenreName =
        cloud['itunes_primary_genre_name'] as String? ??
        local.itunesPrimaryGenreName;
    local.itunesGenres =
        (cloud['itunes_genres'] as List?)?.cast<String>().toList() ??
        local.itunesGenres;
    local.itunesGenreIds =
        (cloud['itunes_genre_ids'] as List?)?.cast<String>().toList() ??
        local.itunesGenreIds;
    local.itunesCollectionViewUrl =
        cloud['itunes_collection_view_url'] as String? ??
        local.itunesCollectionViewUrl;
    local.itunesCountry =
        cloud['itunes_country'] as String? ?? local.itunesCountry;
    local.itunesReleaseDate =
        _parseDateTime(cloud['itunes_release_date']) ?? local.itunesReleaseDate;
    local.itunesCollectionExplicitness =
        cloud['itunes_collection_explicitness'] as String? ??
        local.itunesCollectionExplicitness;
    local.itunesContentAdvisoryRating =
        cloud['itunes_content_advisory_rating'] as String? ??
        local.itunesContentAdvisoryRating;
    if (cloud['rss_urls'] != null) {
      final rssUrls = (cloud['rss_urls'] as List).cast<String>();
      if (rssUrls.isNotEmpty) local.rssUrl = rssUrls.first;
    }
    final cloudContentUpdatedAt = _parseDateTime(cloud['last_updated']);
    if (cloudContentUpdatedAt != null) {
      local.lastUpdated = cloudContentUpdatedAt;
    }
  }

  Future<Map<String, Podcast>> _podcastsByCloudID(Isar isar) async {
    final map = <String, Podcast>{};
    for (final podcast in await isar.podcasts.where().findAll()) {
      final cloudId = podcast.supabaseId;
      if (cloudId != null && cloudId.isNotEmpty) {
        map.putIfAbsent(cloudId, () => podcast);
      }
    }
    return map;
  }

  Future<Map<String, Episode>> _episodesByCloudID(Isar isar) async {
    final map = <String, Episode>{};
    for (final episode in await isar.episodes.where().findAll()) {
      final cloudId = episode.supabaseId;
      if (cloudId != null && cloudId.isNotEmpty) {
        map.putIfAbsent(cloudId, () => episode);
      }
    }
    return map;
  }

  String? _publisherGuid(Map<String, dynamic> cloud) {
    final guid = cloud['guid'] as String?;
    if (guid == cloud['link'] || guid == cloud['audio_url']) return null;
    return guid;
  }

  Episode _episodeFromCloud(Map<String, dynamic> cloud, Podcast podcast) {
    return Episode()
      ..supabaseId = cloud['id']?.toString()
      ..podcastId = podcast.id
      ..title = cloud['title'] as String? ?? ''
      ..description = cloud['description'] as String? ?? ''
      ..audioUrl = cloud['audio_url'] as String? ?? ''
      ..audioType = 'audio/mpeg'
      ..isExplicit = cloud['is_explicit'] as bool? ?? false
      ..isPlayed = false
      ..isDownloaded = false
      ..downloadProgress = 0.0
      ..playProgress = 0.0
      ..pubDate = _parseDateTime(cloud['pub_date']) ?? DateTime.now()
      ..updatedAt = _parseDateTime(cloud['updated_at']) ?? DateTime.now()
      ..guid = _publisherGuid(cloud)
      ..link = cloud['link'] as String?
      ..duration = cloud['duration'] as int?
      ..artworkUrl = cloud['artwork_url'] as String?
      ..itunesId = cloud['itunes_id'] as String?
      ..podcastITunesId = cloud['podcast_itunes_id'] as String?
      ..itunesArtworkUrl = cloud['itunes_artwork_url'] as String?
      ..itunesReleaseDate = _parseDateTime(cloud['itunes_release_date'])
      ..itunesExplicitness = cloud['itunes_explicitness'] as String?
      ..itunesContentAdvisoryRating =
          cloud['itunes_content_advisory_rating'] as String?;
  }

  void _updateEpisodeFromCloud(Episode local, Map<String, dynamic> cloud) {
    local.supabaseId = cloud['id']?.toString() ?? local.supabaseId;
    local.title = cloud['title'] as String? ?? local.title;
    local.description = cloud['description'] as String? ?? local.description;
    local.audioUrl = cloud['audio_url'] as String? ?? local.audioUrl;
    local.isExplicit = cloud['is_explicit'] as bool? ?? local.isExplicit;
    local.guid = _publisherGuid(cloud) ?? local.guid;
    local.link = cloud['link'] as String? ?? local.link;
    local.duration = cloud['duration'] as int? ?? local.duration;
    if (cloud['artwork_url'] != null) {
      local.artworkUrl = cloud['artwork_url'] as String?;
    }
    local.itunesId = cloud['itunes_id'] as String? ?? local.itunesId;
    local.podcastITunesId =
        cloud['podcast_itunes_id'] as String? ?? local.podcastITunesId;
    local.itunesArtworkUrl =
        cloud['itunes_artwork_url'] as String? ?? local.itunesArtworkUrl;
    local.itunesReleaseDate =
        _parseDateTime(cloud['itunes_release_date']) ?? local.itunesReleaseDate;
    local.itunesExplicitness =
        cloud['itunes_explicitness'] as String? ?? local.itunesExplicitness;
    local.itunesContentAdvisoryRating =
        cloud['itunes_content_advisory_rating'] as String? ??
        local.itunesContentAdvisoryRating;
    local.pubDate = _parseDateTime(cloud['pub_date']) ?? local.pubDate;
    local.updatedAt = _parseDateTime(cloud['updated_at']) ?? local.updatedAt;
  }

  PlayHistory _playHistoryFromCloud(
    Map<String, dynamic> cloud,
    Episode episode,
  ) {
    return PlayHistory()
      ..supabaseId = cloud['id']?.toString()
      ..episodeId = episode.id
      ..episodeGuid = cloud['episode_guid'] as String? ?? episode.guid
      ..episodeITunesId =
          cloud['episode_itunes_id'] as String? ?? episode.itunesId
      ..podcastId = episode.podcastId
      ..podcastGuid = null
      ..podcastITunesId =
          cloud['podcast_itunes_id'] as String? ?? episode.podcastITunesId
      ..title = cloud['title'] as String? ?? episode.title
      ..description = cloud['description'] as String? ?? episode.description
      ..artworkUrl = cloud['artwork_url'] as String? ?? episode.artworkUrl
      ..lastPlayedPositionMs = cloud['last_played_position_ms'] as int? ?? 0
      ..playProgress = (cloud['play_progress'] as num?)?.toDouble() ?? 0.0
      ..isPlayed = cloud['is_played'] as bool? ?? false
      ..playedDuration = cloud['played_duration'] as int? ?? 0
      ..status =
          _parsePlayHistoryStatus(cloud['status'] as String?) ??
          PlayHistoryStatus.playing
      ..lastUpdateTime =
          _parseDateTime(cloud['last_update_time']) ?? DateTime.now()
      ..isDeleted = cloud['is_deleted'] as bool? ?? false;
  }

  void _updatePlayHistoryFromCloud(
    PlayHistory local,
    Map<String, dynamic> cloud,
  ) {
    local.supabaseId = cloud['id']?.toString() ?? local.supabaseId;
    local.artworkUrl = cloud['artwork_url'] as String? ?? local.artworkUrl;
    local.description = cloud['description'] as String? ?? local.description;
    local.episodeGuid = cloud['episode_guid'] as String? ?? local.episodeGuid;
    local.episodeITunesId =
        cloud['episode_itunes_id'] as String? ?? local.episodeITunesId;
    local.isDeleted = cloud['is_deleted'] as bool? ?? local.isDeleted;
    local.isPlayed = cloud['is_played'] as bool? ?? local.isPlayed;
    local.lastPlayedPositionMs =
        cloud['last_played_position_ms'] as int? ?? local.lastPlayedPositionMs;
    local.playProgress =
        (cloud['play_progress'] as num?)?.toDouble() ?? local.playProgress;
    local.lastUpdateTime =
        _parseDateTime(cloud['last_update_time']) ?? local.lastUpdateTime;
    local.playedDuration =
        cloud['played_duration'] as int? ?? local.playedDuration;
    local.podcastGuid = cloud['podcast_guid'] as String? ?? local.podcastGuid;
    local.podcastITunesId =
        cloud['podcast_itunes_id'] as String? ?? local.podcastITunesId;
    local.status =
        _parsePlayHistoryStatus(cloud['status'] as String?) ?? local.status;
    local.title = cloud['title'] as String? ?? local.title;
  }

  Favorite _favoriteFromCloud(Map<String, dynamic> cloud, Episode episode) {
    return Favorite()
      ..supabaseId = cloud['id']?.toString()
      ..episodeId = episode.id
      ..episodeGuid = cloud['episode_guid'] as String? ?? episode.guid
      ..episodeITunesId =
          cloud['episode_itunes_id'] as String? ?? episode.itunesId;
  }

  Queue _queueItemFromCloud(Map<String, dynamic> cloud, Episode episode) {
    return Queue()
      ..supabaseId = cloud['id']?.toString()
      ..episodeId = episode.id
      ..episodeGuid = cloud['episode_guid'] as String? ?? episode.guid
      ..episodeITunesId =
          cloud['episode_itunes_id'] as String? ?? episode.itunesId
      ..podcastId = episode.podcastId
      ..podcastGuid = cloud['podcast_guid'] as String?
      ..podcastITunesId =
          cloud['podcast_itunes_id'] as String? ?? episode.podcastITunesId
      ..position = cloud['position'] as int? ?? 0;
  }

  void _updateQueueFromCloud(Queue local, Map<String, dynamic> cloud) {
    local.supabaseId = cloud['id']?.toString() ?? local.supabaseId;
    local.episodeGuid = cloud['episode_guid'] as String? ?? local.episodeGuid;
    local.episodeITunesId =
        cloud['episode_itunes_id'] as String? ?? local.episodeITunesId;
    local.podcastGuid = cloud['podcast_guid'] as String? ?? local.podcastGuid;
    local.podcastITunesId =
        cloud['podcast_itunes_id'] as String? ?? local.podcastITunesId;
    // Position is local-wins. Pulls run before pushes and the cloud row has
    // no content timestamp, so copying the stale cloud position here would
    // discard a local reorder on every cycle. New cloud-only items are
    // created through [_queueItemFromCloud] and keep their cloud order.
  }

  // ========== Utility methods ==========

  Future<void> _backfillEpisodePodcastITunesId(
    Isar isar,
    List<Episode> episodes,
  ) async {
    final episodesToUpdate = <Episode>[];

    for (final episode in episodes) {
      if ((episode.podcastITunesId == null ||
              episode.podcastITunesId!.isEmpty) &&
          episode.podcastId > 0) {
        final podcast = isar.podcasts.getSync(episode.podcastId);
        if (podcast != null &&
            podcast.itunesId != null &&
            podcast.itunesId!.isNotEmpty) {
          episode.podcastITunesId = podcast.itunesId;
          episodesToUpdate.add(episode);
        }
      }
    }

    if (episodesToUpdate.isNotEmpty) {
      Logger.info(
        '[SYNC] Backfilling podcastITunesId for ${episodesToUpdate.length} episodes',
      );
      await isar.writeTxn(() async {
        await isar.episodes.putAll(episodesToUpdate);
      });
    }
  }

  DateTime? _parseDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  /// A record is pushed when it has never reached the cloud or when its
  /// content timestamp moved past the last successful sync cursor.
  bool _changedSince(String? supabaseId, DateTime? updatedAt, DateTime? since) {
    if (supabaseId == null || supabaseId.isEmpty) return true;
    if (since == null) return true;
    if (updatedAt == null) return true;
    return updatedAt.toUtc().isAfter(since.toUtc());
  }

  PlayHistoryStatus? _parsePlayHistoryStatus(String? value) {
    if (value == null) return null;
    switch (value) {
      case 'playing':
        return PlayHistoryStatus.playing;
      case 'completed':
        return PlayHistoryStatus.completed;
      case 'skipped':
        return PlayHistoryStatus.skipped;
      default:
        return null;
    }
  }

  void _notifyProgress(SyncProgress progress) {
    onProgressChanged?.call(progress);
  }

  Future<void> _safeStep(
    String stepName,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (e, stackTrace) {
      _recordStepFailure(stepName);
      Logger.error(
        '[SYNC] Step "$stepName" failed, continuing with remaining steps',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  void _recordStepFailure(String stepName) {
    if (!_failedSteps.contains(stepName)) {
      _failedSteps.add(stepName);
    }
  }
}
