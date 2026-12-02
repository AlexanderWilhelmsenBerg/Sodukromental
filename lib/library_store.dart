import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;

import 'package:drift/drift.dart' hide Column;
import 'package:drift/native.dart' show SqliteException;
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/painting.dart' show decodeImageFromList;
import 'package:html/parser.dart' as html;

import 'boards.dart';
import 'library_events.dart';
import 'library_import.dart';
import 'library_models.dart';
import 'library_scrape_results.dart';
import 'library_source.dart';

class _LibraryDatabase extends GeneratedDatabase {
  _LibraryDatabase(QueryExecutor executor) : super(executor);

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  int get schemaVersion => 3;

  Future<void> createEventLog() => customStatement(
    'CREATE TABLE library_events (sequence INTEGER PRIMARY KEY, time TEXT NOT NULL, '
    'puzzle TEXT NOT NULL, stage TEXT NOT NULL, message TEXT NOT NULL, location TEXT)',
  );

  static const tables = [
    'catalog',
    'downloads',
    'progress',
    'jobs',
    'preferences',
    'scrape_results',
  ];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final table in tables) {
        await customStatement(
          'CREATE TABLE $table (id TEXT PRIMARY KEY, body TEXT NOT NULL)',
        );
      }
      await createEventLog();
    },
    onUpgrade: (_, from, to) async {
      if (from < 2) await createEventLog();
      if (from < 3) {
        await customStatement(
          'CREATE TABLE scrape_results (id TEXT PRIMARY KEY, body TEXT NOT NULL)',
        );
      }
    },
  );

  Future<Map<String, Map<String, dynamic>>> read(String table) async => {
    for (final row in await customSelect('SELECT id, body FROM $table').get())
      row.read<String>('id'): (jsonDecode(row.read<String>('body')) as Map)
          .cast<String, dynamic>(),
  };

  Future<void> write(
    String table,
    String key,
    Map<String, dynamic> value,
  ) => customStatement(
    'INSERT INTO $table (id, body) VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET body=excluded.body',
    [key, jsonEncode(value)],
  );

  Future<void> erase(String table, String key) =>
      customStatement('DELETE FROM $table WHERE id = ?', [key]);
}

class LibraryStore extends ChangeNotifier {
  LibraryStore._(
    this._db,
    this._readSource,
    this._transport,
    this._now,
    this._decodeImage,
    this._includeAuthored,
  );

  final _LibraryDatabase _db;
  final LibraryFetch _readSource;
  final _activeRequests = <Completer<LibraryResponse>>{};
  static const _closedFailure = LibraryRequestFailure(
    'The Library connection closed.',
    retry: false,
  );
  final LibraryTransport? _transport;
  final DateTime Function() _now;
  final Future<bool> Function(Uint8List) _decodeImage;
  final bool _includeAuthored;
  final _entries = <String, LibraryEntry>{};
  final _downloads = <String, LibraryDownload>{};
  final _archives = <String, LibraryDownload>{};
  final _saves = <String, LibrarySave>{};
  final _diagramSheets = <String, Map<String, dynamic>>{};
  final _latest = <String, LibrarySave>{};
  final _jobs = <String, LibraryJob>{};
  static const eventLimit = 400;
  final _events = <LibraryEvent>[];
  Future<void>? _eventWrites;
  bool _eventNotificationPending = false;
  final _dismissed = <String>{};
  final _inFlightDetails = <String, Future<LibraryEntry>>{};
  final _blockedDetails = <String>{};
  final _scrapeResults = <String, LibraryScrapeResult>{};
  final _detailGenerations = <String, int>{};
  final _downloadAttempts = <String, _ScrapeAttempt>{};
  final _manualScrapeChecks = <String, Future<void>>{};
  final _enqueueing = <String>{};
  final _explicitRetries = <String>{};
  int _scrapeSequence = 0;
  final _settled = <String, String>{};
  final _prefs = <String, dynamic>{};
  Timer? _syncRetry;
  Timer? _jobRetry;
  Future<void>? _downloadWork;
  Future<void>? _closing;
  bool _disposed = false;
  bool syncing = false;
  bool get opensSavedShelf => _prefs['savedShelf'] == true;

  Future<void> rememberShelf(bool saved) async {
    if (opensSavedShelf == saved) return;
    _prefs['savedShelf'] = saved;
    await _persistPreferences();
  }

  bool get automatic => _prefs['automatic'] as bool? ?? false;
  bool get complete => _prefs['listed'] == true;
  int get pages => _prefs['pages'] as int? ?? 0;
  int get indexed => _entries.values.where((entry) => !entry.authored).length;
  int get detailed => _entries.values
      .where((entry) => !entry.authored && entry.detailRead != null)
      .length;
  String? syncMessage;
  String? _queuedLanguage;
  Future<void>? _synchronizing;

  static Future<LibraryStore> open({
    QueryExecutor? executor,
    LibraryFetch? fetch,
    DateTime Function()? now,
    Future<bool> Function(Uint8List)? decodeImage,
    Iterable<LibraryEntry>? records,
    bool includeAuthored = true,
  }) async {
    final transport = fetch == null ? LibraryTransport() : null;
    final store = LibraryStore._(
      _LibraryDatabase(
        executor ?? driftDatabase(name: 'sodukromental_library'),
      ),
      fetch ?? transport!.get,
      transport,
      now ?? DateTime.now,
      decodeImage ?? _imageValid,
      includeAuthored,
    );
    await store._load(records);
    return store;
  }

  static Future<bool> _imageValid(Uint8List bytes) async {
    try {
      final image = await decodeImageFromList(bytes);
      final valid = image.width >= 50 && image.height >= 50;
      image.dispose();
      return valid;
    } on Exception {
      return false;
    }
  }

  Future<void> _load(Iterable<LibraryEntry>? records) async {
    final results = await Future.wait(_LibraryDatabase.tables.map(_db.read));
    final eventRows = await _db
        .customSelect(
          'SELECT time, puzzle, stage, message, location FROM library_events '
          'ORDER BY sequence DESC LIMIT $eventLimit',
        )
        .get();
    for (final row in eventRows.reversed) {
      _events.add(
        LibraryEvent(
          time: DateTime.parse(row.read<String>('time')),
          puzzleId: row.read<String>('puzzle'),
          stage: row.read<String>('stage'),
          message: row.read<String>('message'),
          location: row.readNullable<String>('location'),
        ),
      );
    }
    _entries.addAll(
      results[0].map(
        (key, value) => MapEntry(key, LibraryEntry.fromJson(value)),
      ),
    );
    for (final item in results[1].entries) {
      final download = LibraryDownload.fromJson(item.value);
      if (item.key.contains('|archive|')) {
        _archives[item.key] = download;
      } else {
        _downloads[item.key] = download;
      }
    }
    _saves.addAll(
      results[2].map(
        (key, value) => MapEntry(key, LibrarySave.fromJson(value)),
      ),
    );
    for (final item in _saves.entries) {
      _rememberSave(item.key.split('|').first, item.value);
    }
    for (final entry in results[3].entries) {
      final old = LibraryJob.fromJson(entry.value);
      final job = old.state == LibraryJobState.downloading
          ? LibraryJob(old.id, old.revision, old.manual, LibraryJobState.queued)
          : old;
      _jobs[entry.key] = job;
    }
    _prefs.addAll(results[4]['source'] ?? {});
    for (final item in results[5].entries) {
      final result = LibraryScrapeResult.fromJson(item.value);
      _scrapeResults[item.key] = result;
      if (result.attempt > _scrapeSequence) _scrapeSequence = result.attempt;
    }
    for (final row in results[4].entries.where(
      (row) => row.key.startsWith('diagram-sheet:'),
    )) {
      _diagramSheets[row.key] = row.value;
    }
    _dismissed.addAll((_prefs['dismissed'] as List? ?? []).cast<String>());
    _settled.addAll((_prefs['settled'] as Map? ?? {}).cast<String, String>());
    final seeds = records ?? await _catalogSeed();
    for (final seed in seeds) {
      final current = _entries[seed.id];
      if (current == null) {
        _entries[seed.id] = seed;
      } else if (seed.videos.isNotEmpty) {
        final videos = {
          for (final video in seed.videos) video.id: video,
          for (final video in current.videos) video.id: video,
        };
        _entries[seed.id] = current.withData({
          'videos': videos.values.map((video) => video.toJson()).toList(),
        });
      }
    }
    for (final download in _downloads.values) {
      _entries.putIfAbsent(download.entry.id, () => download.entry);
    }
    _jobs.removeWhere((id, _) => !_entries.containsKey(id));
    if (_includeAuthored) {
      for (final board in campaignBoards) {
        final rules = [
          board.description,
          for (final rule in board.rules.map((rule) => rule.kind).toSet())
            '${rule.label}. ${rule.explanation}',
          if (board.fog != FogKind.none)
            'Place correct digits in the lit area to reveal the rest of the puzzle.',
        ].where((line) => line.isNotEmpty).join('\n\n');
        _entries[board.id] = LibraryEntry(
          id: board.id,
          title: board.title,
          author: 'Sodukromental',
          size: board.size,
          rules: rules,
          authored: true,
          completeRules: true,
          revision: 'authored-1',
          ruleIds: {
            ...board.rules.map((rule) => libraryRuleFor(rule.kind)),
            if (board.fog != FogKind.none) 'fog',
            if (board.size == 5 || board.size == 7) 'jigsaw',
          },
        );
      }
    }
    await _restoreScrapeEvidence();
    await _reEvaluateRetainedPackages();
  }

  Future<void> _reEvaluateRetainedPackages() async {
    for (final item in _downloads.entries.toList()) {
      final old = item.value;
      final provenance = old.provenance;
      final payload = provenance['sourcePayload'] as String?;
      final version = provenance['resolverVersion'] as int? ?? 0;
      if (payload == null || version >= LibraryImport.resolverVersion) continue;
      // Working installations can contain rewritten, device-local image
      // references. Keep them intact when a new import format is added.
      if (old.availability == LibraryAvailability.play &&
          old.definition != null)
        continue;
      final decoded = LibraryImport.decode(old.entry, payload);
      if (decoded == null || decoded.availability != LibraryAvailability.play)
        continue;
      // Newly supported artwork may need an online fetch before it can play.
      // Existing offline copies keep their current status until then.
      if (decoded.refs.any(
        (layer) => RegExp(
          r'https?://',
          caseSensitive: false,
        ).hasMatch(jsonEncode(layer)),
      ))
        continue;
      final refreshed = LibraryDownload(
        decoded.entry,
        board: decoded.board,
        refs: decoded.refs,
        diagram: old.diagram,
        manual: decoded.manual,
        finalCheck: decoded.finalCheck,
        definition: decoded.definition,
        supportReasons: decoded.supportReasons,
        assetManifest: old.assetManifest,
        provenance: {
          ...provenance,
          'resolverVersion': LibraryImport.resolverVersion,
          'reEvaluatedOffline': true,
        },
      );
      final previousCheck = scrapeResult(item.key, LibraryScrapeStage.download);
      final attempt = _ScrapeAttempt(
        ++_scrapeSequence,
        refreshed.entry,
        LibraryScrapeStage.download,
      )..route = Uri.tryParse(provenance['resolvedUrl'] as String? ?? '');
      final recovery = _makeScrapeResult(
        attempt,
        LibraryScrapeReason.recovered,
        checkedAt: previousCheck?.checkedAt,
        recoveredAt: _now().toUtc(),
      );
      await _db.transaction(() async {
        await _db.write('downloads', item.key, refreshed.toJson());
        await _writeScrape(item.key, recovery);
      });
      _downloads[item.key] = refreshed;
      _rememberScrape(item.key, recovery);
      _record(
        old.entry.id,
        'Saved',
        'Upgraded the saved source package to native play offline.',
      );
    }
  }

  Future<List<LibraryEntry>> _catalogSeed() async {
    final index = {for (final entry in librarySeedEntries()) entry.id: entry};
    try {
      final data = await rootBundle.loadString('assets/library/catalog.json');
      for (final entry in await compute(_parseLibrarySeed, data)) {
        index.putIfAbsent(entry.id, () => entry);
      }
    } on FlutterError {
      // Authored puzzles and curated sources remain available without the snapshot.
    }
    try {
      final data = await rootBundle.loadString('assets/library/features.json');
      for (final entry in (jsonDecode(data) as Map<String, dynamic>).entries) {
        final source = index[entry.key];
        if (source == null) continue;
        final known = {
          for (final video in source.videos) video.id: video.toJson(),
        };
        for (final video
            in (entry.value as List).cast<Map<String, dynamic>>()) {
          final id = video['id'] as String;
          known[id] = {...video, ...?known[id]};
        }
        index[entry.key] = source.withData({'videos': known.values.toList()});
      }
    } on FlutterError {
      // A catalog snapshot can be shipped without a feature index.
    }
    return index.values.toList();
  }

  DateTime? get catalogCheckedAt => DateTime.tryParse(
    _prefs['catalogCheckedAt'] as String? ??
        _prefs['headCheckedAt'] as String? ??
        '',
  );
  DateTime? get catalogFailedAt =>
      DateTime.tryParse(_prefs['catalogFailedAt'] as String? ?? '');
  String? get catalogIssue => _prefs['catalogIssue'] as String?;

  LibraryScrapeResult? scrapeResult(String id, LibraryScrapeStage stage) =>
      _scrapeResults['$id|${stage.name}'];

  LibraryScrapeRow? scrapeRow(String id) {
    final entry = _entries[id];
    if (entry == null || entry.authored) return null;
    final offline = switch (availability(id)) {
      LibraryAvailability.play => LibraryOfflineStatus.native,
      LibraryAvailability.view => LibraryOfflineStatus.worksheet,
      LibraryAvailability.original when saved(id) =>
        LibraryOfflineStatus.reference,
      LibraryAvailability.original when editionChoices(id).isNotEmpty =>
        LibraryOfflineStatus.editions,
      LibraryAvailability.original => LibraryOfflineStatus.none,
    };
    return LibraryScrapeRow(
      entry,
      offline,
      scrapeResult(id, LibraryScrapeStage.detail),
      scrapeResult(id, LibraryScrapeStage.download),
      _jobs[id],
    );
  }

  Iterable<LibraryScrapeRow> get scrapeRows =>
      _entries.keys.map(scrapeRow).nonNulls;

  bool staleScrape(String id, LibraryScrapeResult result) {
    final current = _entries[id]?.revision;
    return (current != null &&
            current.isNotEmpty &&
            current != result.revision) ||
        result.discoveryVersion != libraryDiscoveryVersion ||
        (result.stage == LibraryScrapeStage.download &&
            result.importerVersion != LibraryImport.resolverVersion);
  }

  bool canCheckScrape(String id, LibraryScrapeStage stage) {
    final entry = _entries[id];
    if (_disposed || entry == null || entry.authored || entry.withdrawn)
      return false;
    final retry = scrapeResult(id, stage)?.retryAt;
    return retry == null || !_now().isBefore(retry);
  }

  Future<void> checkScrape(
    String id,
    LibraryScrapeStage stage, {
    String language = 'en',
  }) {
    if (!canCheckScrape(id, stage)) return Future.value();
    final key = '$id|${stage.name}';
    return _manualScrapeChecks.putIfAbsent(key, () async {
      try {
        if (stage == LibraryScrapeStage.detail) {
          await details(id, refresh: true, language: language);
        } else {
          await requestDownload(id, replace: true);
          if (_jobs[id]?.state == LibraryJobState.queued ||
              _jobs[id]?.state == LibraryJobState.downloading) {
            final result = Completer<void>();
            void checkSettled() {
              final state = _jobs[id]?.state;
              if (!result.isCompleted &&
                  (_disposed ||
                      (state != LibraryJobState.queued &&
                          state != LibraryJobState.downloading))) {
                result.complete();
              }
            }

            addListener(checkSettled);
            try {
              checkSettled();
              await result.future;
            } finally {
              removeListener(checkSettled);
            }
          }
        }
      } on FormatException {
        // The structured outcome remains visible in Scrape results.
      } on LibraryRequestFailure {
        // The structured outcome remains visible in Scrape results.
      } finally {
        _manualScrapeChecks.remove(key);
      }
    });
  }

  Future<void> _restoreScrapeEvidence() async {
    final migrated = <String, List<LibraryScrapeResult>>{};
    void add(String id, LibraryScrapeResult result) {
      migrated.putIfAbsent(id, () => []).add(result);
    }

    for (final entry in _entries.values) {
      final checkedAt = entry.detailRead;
      if (entry.authored ||
          checkedAt == null ||
          scrapeResult(entry.id, LibraryScrapeStage.detail) != null) {
        continue;
      }
      final attempt = _ScrapeAttempt(
        ++_scrapeSequence,
        entry,
        LibraryScrapeStage.detail,
      )..route = entry.portal;
      add(
        entry.id,
        _makeScrapeResult(
          attempt,
          entry.withdrawn
              ? LibraryScrapeReason.withdrawn
              : LibraryScrapeReason.parsed,
          checkedAt: checkedAt,
          discoveryVersion: entry.discoveryVersion,
          importerVersion: 0,
        ),
      );
    }

    // A current local download only proves what is installed. Require a
    // matching retained terminal trace before marking old download coverage.
    final inspected = <String>{};
    for (final event in _events.reversed) {
      if (!const {'Saved', 'Failed', 'Paused'}.contains(event.stage) ||
          !inspected.add(event.puzzleId) ||
          scrapeResult(event.puzzleId, LibraryScrapeStage.download) != null) {
        continue;
      }
      final download = _downloads[event.puzzleId];
      if (event.stage != 'Saved' || download == null) continue;
      final reason = switch (download.availability) {
        LibraryAvailability.play
            when event.message == 'Native puzzle ready to play offline.' =>
          LibraryScrapeReason.native,
        LibraryAvailability.view
            when event.message == 'Diagram saved for an offline worksheet.' &&
                download.entry.content == null &&
                download.entry.alternativeContent.isEmpty =>
          LibraryScrapeReason.worksheet,
        _ => null,
      };
      if (reason == null) continue;
      final attempt =
          _ScrapeAttempt(
              ++_scrapeSequence,
              download.entry,
              LibraryScrapeStage.download,
            )
            ..route = Uri.tryParse(
              download.provenance['resolvedUrl'] as String? ?? '',
            );
      add(
        event.puzzleId,
        _makeScrapeResult(
          attempt,
          reason,
          checkedAt: event.time,
          discoveryVersion: download.entry.discoveryVersion,
          importerVersion: download.provenance['resolverVersion'] as int? ?? 0,
        ),
      );
    }

    if (migrated.isEmpty) return;
    await _db.transaction(() async {
      for (final MapEntry(key: id, value: results) in migrated.entries) {
        for (final result in results) {
          await _writeScrape(id, result);
        }
      }
    });
    for (final MapEntry(key: id, value: results) in migrated.entries) {
      for (final result in results) {
        _rememberScrape(id, result);
      }
    }
  }

  LibraryScrapeResult _makeScrapeResult(
    _ScrapeAttempt attempt,
    LibraryScrapeReason reason, {
    DateTime? checkedAt,
    DateTime? retryAt,
    DateTime? recoveredAt,
    int? discoveryVersion,
    int? importerVersion,
  }) {
    final now = checkedAt ?? _now().toUtc();
    final old = scrapeResult(attempt.entry.id, attempt.stage);
    final success =
        reason == LibraryScrapeReason.parsed ||
        reason == LibraryScrapeReason.native ||
        reason == LibraryScrapeReason.worksheet ||
        reason == LibraryScrapeReason.recovered;
    return LibraryScrapeResult(
      attempt: attempt.id,
      stage: attempt.stage,
      reason: reason,
      checkedAt: now,
      locale: attempt.locale ?? attempt.entry.language,
      revision: attempt.entry.revision,
      discoveryVersion: discoveryVersion ?? libraryDiscoveryVersion,
      importerVersion: importerVersion ?? LibraryImport.resolverVersion,
      lastSuccess: success ? recoveredAt ?? now : old?.lastSuccess,
      route: LibraryEvent.describeUri(
        reason.issue ? attempt.issueRoute ?? attempt.route : attempt.route,
      ),
      httpStatus: reason.issue
          ? attempt.issueStatus ?? attempt.status
          : attempt.status,
      retryAt: retryAt,
      recoveredAt: recoveredAt,
    );
  }

  Future<void> _writeScrape(String id, LibraryScrapeResult result) =>
      _db.write('scrape_results', '$id|${result.stage.name}', result.toJson());

  void _rememberScrape(String id, LibraryScrapeResult result) {
    final key = '$id|${result.stage.name}';
    if ((_scrapeResults[key]?.attempt ?? 0) <= result.attempt) {
      _scrapeResults[key] = result;
    }
  }

  Iterable<LibraryEntry> get entries => _entries.values;
  List<LibraryEvent> events({String? puzzleId}) => _events.reversed
      .where((e) => puzzleId == null || e.puzzleId == puzzleId)
      .toList(growable: false);

  void _record(String id, String stage, String message, [Uri? uri]) {
    if (_disposed) return;
    final singleLine = message.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    final event = LibraryEvent(
      time: _now().toUtc(),
      puzzleId: id,
      stage: stage,
      message: singleLine.length <= 400
          ? singleLine
          : '${singleLine.substring(0, 399)}…',
      location: LibraryEvent.describeUri(uri),
    );
    _events.add(event);
    if (_events.length > eventLimit) _events.removeAt(0);
    final prior = _eventWrites;
    final write = prior == null
        ? _writeEvent(event)
        : prior.then((_) => _writeEvent(event));
    _eventWrites = write;
    unawaited(
      write.then((_) {
        if (identical(_eventWrites, write)) _eventWrites = null;
      }),
    );
    // Opening Puzzle details can start discovery inside a widget build.
    if (!_eventNotificationPending) {
      _eventNotificationPending = true;
      scheduleMicrotask(() {
        _eventNotificationPending = false;
        _changed();
      });
    }
  }

  Future<void> _writeEvent(LibraryEvent event) async {
    try {
      await _db.transaction(() async {
        await _db.customStatement(
          'INSERT INTO library_events(time, puzzle, stage, message, location) VALUES (?, ?, ?, ?, ?)',
          [
            event.time.toIso8601String(),
            event.puzzleId,
            event.stage,
            event.message,
            event.location,
          ],
        );
        await _db.customStatement(
          'DELETE FROM library_events WHERE sequence <= (SELECT MAX(sequence) FROM library_events) - ?',
          [eventLimit],
        );
      });
    } on SqliteException {
      // Keep diagnostics visible in memory if the device cannot write them.
    } on FileSystemException {
      // A log write must never abort a puzzle download.
    }
  }

  Future<LibraryResponse> _trackedFetch(String id, Uri uri) async {
    _record(id, 'Request', 'Fetching source.', uri);
    try {
      final response = await _fetch(uri);
      _record(
        id,
        'Response',
        'HTTP ${response.status} · ${response.bytes.length} bytes.',
        uri,
      );
      return response;
    } on LibraryRequestFailure catch (error) {
      _record(id, 'Request failed', error.message, uri);
      rethrow;
    }
  }

  Iterable<LibraryJob> get jobs => _jobs.values;
  Iterable<LibraryDownload> archivedDownloads(String id) => _archives.entries
      .where((item) => item.key.startsWith('$id|archive|'))
      .map((item) => item.value);

  List<LibraryDownload> editionChoices(String id) => [
    for (final edition in archivedDownloads(id))
      if (edition.provenance['sourceEditionLabel'] is String) edition,
  ];

  Future<void> selectEdition(String id, String fingerprint) async {
    if (_disposed || _downloadAttempts.containsKey(id)) return;
    final chosen = _archives['$id|archive|$fingerprint'];
    if (chosen?.provenance['sourceEditionLabel'] is! String) return;
    final edition = chosen!;
    final previous = _downloads[id];
    final previousFingerprint = previous?.provenance['fingerprint'] as String?;
    final existing = scrapeResult(id, LibraryScrapeStage.download);
    final attempt = _ScrapeAttempt(
      ++_scrapeSequence,
      _entries[id] ?? edition.entry,
      LibraryScrapeStage.download,
    )..route = Uri.tryParse(edition.provenance['resolvedUrl'] as String? ?? '');
    final selected = _makeScrapeResult(
      attempt,
      LibraryScrapeReason.native,
      checkedAt: existing?.checkedAt,
    );
    await _db.transaction(() async {
      if (previous != null &&
          previousFingerprint != null &&
          previousFingerprint != fingerprint) {
        await _db.write(
          'downloads',
          '$id|archive|$previousFingerprint',
          previous.toJson(),
        );
      }
      await _db.write('downloads', id, edition.toJson());
      await _writeScrape(id, selected);
    });
    if (_disposed) return;
    if (previous != null &&
        previousFingerprint != null &&
        previousFingerprint != fingerprint) {
      _archives['$id|archive|$previousFingerprint'] = previous;
    }
    _downloads[id] = edition;
    _rememberScrape(id, selected);
    _changed();
  }

  Future<void> _recordEditionChoices(
    String id,
    _ScrapeAttempt attempt,
    List<LibraryDownload> editions,
    LibraryDownload? previous,
  ) async {
    final prepared = <String, LibraryDownload>{};
    for (final candidate in editions) {
      final hash = candidate.provenance['fingerprint'] as String;
      final key = '$id|archive|$hash';
      // Keep an already played edition's revision, even if it predates the
      // chooser. Give every new, distinct choice an independent save identity.
      final existing =
          _archives[key] ??
          (previous?.provenance['fingerprint'] == hash ? previous : null);
      final pin =
          existing?.entry.revision ??
          '${candidate.entry.revision}~${hash.substring(0, 12)}';
      prepared[key] = LibraryDownload(
        candidate.entry.withData({'revision': pin}),
        board: candidate.board,
        refs: candidate.refs,
        diagram: existing?.diagram ?? candidate.diagram,
        manual: candidate.manual,
        finalCheck: candidate.finalCheck,
        definition: candidate.definition,
        provenance: candidate.provenance,
        supportReasons: candidate.supportReasons,
        assetManifest: candidate.assetManifest,
      );
    }
    final keepSelected =
        previous?.provenance['sourceEditionLabel'] is String &&
        prepared.values.any(
          (candidate) =>
              candidate.provenance['fingerprint'] ==
              previous?.provenance['fingerprint'],
        );
    attempt.clearIssue();
    final outcome = _makeScrapeResult(
      attempt,
      keepSelected
          ? LibraryScrapeReason.native
          : LibraryScrapeReason.editionChoice,
    );
    final committed = await _db.transaction(() async {
      if (!_jobAllowed(id, attempt)) return false;
      for (final item in prepared.entries) {
        await _db.write('downloads', item.key, item.value.toJson());
      }
      await _db.write('preferences', 'source', {
        ..._prefs,
        'dismissed': _dismissed.toList(),
        'settled': {..._settled, id: _acquisitionKey(attempt.entry)},
      });
      await _writeScrape(id, outcome);
      await _db.erase('jobs', id);
      return true;
    });
    if (!committed) return;
    _archives.addAll(prepared);
    _settled[id] = _acquisitionKey(attempt.entry);
    _rememberScrape(id, outcome);
    if (_jobAllowed(id, attempt)) _jobs.remove(id);
    _record(
      id,
      'Edition choice',
      'Verified ${prepared.length} authored editions offline.',
      attempt.route,
    );
  }

  LibraryEntry? entry(String id) => _entries[id];
  LibraryDownload? download(String id) =>
      _downloads[id] ??
      (_includeAuthored && _entries[id]?.authored == true
          ? LibraryDownload(
              _entries[id]!,
              board: campaignBoards.firstWhere((board) => board.id == id),
            )
          : null);

  List<BoardSpec> get challenges => _downloads.values
      .where(
        (download) =>
            download.board != null &&
            download.entry.completeRules &&
            !download.manual &&
            download.refs.isEmpty &&
            !download.board!.solution.contains(0),
      )
      .map((download) => download.board!)
      .toList();

  bool matchesSourceEdition(LibraryDownload download, LibraryEntry catalog) =>
      download.entry.revision == catalog.revision ||
      (download.provenance['sourceEditionLabel'] is String &&
          download.entry.revision.startsWith('${catalog.revision}~'));

  bool saved(String id) => _downloads[id] != null;
  String availabilityLabel(String id) {
    final value = availability(id);
    if (value != LibraryAvailability.original) return value.label;
    if (_downloads.containsKey(id))
      return 'Saved reference · player unavailable';
    if (_entries[id]?.editionLabels.isNotEmpty == true &&
        editionChoices(id).isNotEmpty) {
      return LibraryOfflineStatus.editions.label;
    }
    if (_settled.containsKey(id) ||
        _jobs[id]?.state == LibraryJobState.failed) {
      return 'No offline puzzle saved';
    }
    return value.label;
  }

  LibraryAvailability availability(String id) => _entries[id]?.authored == true
      ? LibraryAvailability.play
      : _downloads[id]?.availability ?? LibraryAvailability.original;

  LibrarySave? getSave(String id, [String? revision]) =>
      revision == null ? _latest[id] : _saves['$id|$revision'];

  Map<String, dynamic>? getDiagramSheet(String id, String revision) =>
      _diagramSheets['diagram-sheet:$id|$revision'];

  Future<void> saveDiagramSheet(
    String id,
    String revision,
    Map<String, dynamic> sheet,
  ) async {
    if (_disposed) return;
    final key = 'diagram-sheet:$id|$revision';
    await _db.write('preferences', key, sheet);
    if (_disposed) return;
    _diagramSheets[key] = sheet;
    _changed();
  }

  Future<void> save(String id, String revision, LibrarySave value) async {
    if (_disposed) return;
    final key = '$id|$revision';
    await _db.write('progress', key, value.toJson());
    if (_disposed) return;
    _saves[key] = value;
    _rememberSave(id, value);
    _changed();
  }

  void _rememberSave(String id, LibrarySave value) {
    final previous = _latest[id];
    if (previous == null || !previous.lastPlayed.isAfter(value.lastPlayed))
      _latest[id] = value;
  }

  List<LibraryEntry> browse({
    String search = '',
    Set<String> requireRules = const {},
    Set<String> excludeRules = const {},
    bool all = false,
    bool classic = false,
    bool onlySaved = false,
    bool featured = false,
    bool? authored,
    int? size,
    int? difficulty,
    bool unknownDifficulty = false,
    LibraryProgress? progress,
    LibrarySort sort = LibrarySort.publication,
  }) {
    final query = search.trim().toLowerCase();
    final rows = _entries.values.where((entry) {
      final active = _downloads[entry.id]?.entry ?? entry;
      final status = _latest[entry.id]?.progress ?? LibraryProgress.unplayed;
      final locallyAvailable =
          saved(entry.id) ||
          (_entries[entry.id]?.editionLabels.isNotEmpty == true &&
              editionChoices(entry.id).isNotEmpty);
      return (!entry.withdrawn || locallyAvailable) &&
          (authored == null || entry.authored == authored) &&
          (query.isEmpty ||
              '${entry.title} ${entry.author} ${entry.id}'
                  .toLowerCase()
                  .contains(query)) &&
          (!onlySaved || locallyAvailable) &&
          (!featured || entry.videos.isNotEmpty) &&
          (size == null || active.size == size) &&
          (difficulty == null || entry.difficulty == difficulty) &&
          (!unknownDifficulty || entry.difficulty == null) &&
          (progress == null || status == progress) &&
          (!classic || (active.completeRules && active.ruleIds.isEmpty)) &&
          (excludeRules.isEmpty ||
              (active.completeRules &&
                  !active.ruleIds.any(excludeRules.contains))) &&
          (requireRules.isEmpty ||
              (all
                  ? active.ruleIds.containsAll(requireRules)
                  : active.ruleIds.any(requireRules.contains)));
    }).toList();
    int byDate(DateTime? a, DateTime? b) =>
        _nullable(a, b, (a, b) => b.compareTo(a));
    int byPublication(LibraryEntry a, LibraryEntry b) {
      final result = byDate(a.published, b.published);
      return result != 0 ? result : b.id.compareTo(a.id);
    }

    rows.sort((a, b) {
      final result = switch (sort) {
        LibrarySort.publication => 0,
        LibrarySort.difficulty => _nullable(
          a.difficulty,
          b.difficulty,
          (a, b) => a.compareTo(b),
        ),
        LibrarySort.rating => _nullable(
          a.rating,
          b.rating,
          (a, b) => b.compareTo(a),
        ),
        LibrarySort.title => a.title.toLowerCase().compareTo(
          b.title.toLowerCase(),
        ),
        LibrarySort.played => byDate(
          _latest[a.id]?.lastPlayed,
          _latest[b.id]?.lastPlayed,
        ),
        LibrarySort.featured =>
          a.videos.isEmpty != b.videos.isEmpty
              ? (a.videos.isEmpty ? 1 : -1)
              : byDate(a.featuredDate, b.featuredDate),
      };
      if (result != 0) return result;
      if (sort == LibrarySort.publication &&
          !onlySaved &&
          a.authored != b.authored) {
        return a.authored ? -1 : 1;
      }
      return byPublication(a, b);
    });
    return rows;
  }

  Future<void> synchronize({bool refresh = false, String language = 'en'}) {
    if (_disposed) return Future.value();
    if (_synchronizing case final current?) return current;
    _syncRetry?.cancel();
    _queuedLanguage = language;
    final future = _sync(refresh, language).whenComplete(() {
      _synchronizing = null;
    });
    _synchronizing = future;
    return future;
  }

  Future<LibraryResponse> _fetch(Uri uri) {
    if (_disposed) return Future.error(_closedFailure);
    final result = Completer<LibraryResponse>();
    _activeRequests.add(result);
    Future<LibraryResponse>.sync(() => _readSource(uri)).then(
      (response) {
        if (!result.isCompleted) result.complete(response);
      },
      onError: (Object error, StackTrace stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    return result.future.whenComplete(() {
      _activeRequests.remove(result);
    });
  }

  Future<void> _sync(bool refresh, String language) async {
    syncing = true;
    syncMessage = null;
    _changed();
    var failed = false;
    var fetchingCatalog = false;
    try {
      if (refresh) {
        _prefs['next'] = libraryListing.toString();
        _prefs['listed'] = false;
        _prefs['pages'] = 0;
        _prefs.remove('headNext');
        _blockedDetails.clear();
        await _persistPreferences();
      }
      final lastHead = DateTime.tryParse(
        _prefs['headCheckedAt'] as String? ?? '',
      );
      final latestOnly =
          complete &&
          !refresh &&
          (_prefs['headNext'] != null ||
              lastHead == null ||
              _now().difference(lastHead) >= const Duration(hours: 12));
      var head =
          (latestOnly ? _prefs['headNext'] : _prefs['next']) as String? ??
          libraryListing.toString();
      final seen = <String>{};
      final knownIds = <String>{};
      while ((!complete || latestOnly) && !_disposed) {
        fetchingCatalog = true;
        if (!seen.add(head))
          throw const FormatException('The source repeated a catalog page.');
        final url = Uri.parse(head);
        final response = await _fetch(url);
        if (_disposed) return;
        final page = parseLibraryListing(
          requireLibraryResponse(response).text,
          url,
          _now(),
        );
        final committed = <LibraryEntry>[];
        final discovered = page.entries.any(
          (entry) => !_entries.containsKey(entry.id),
        );
        for (final listing in page.entries) {
          if (!knownIds.add(listing.id)) continue;
          final old = _entries[listing.id];
          committed.add(
            old == null
                ? listing
                : old.withData({
                    'title': old.detailRead == null ? listing.title : old.title,
                    'author': old.detailRead == null
                        ? listing.author
                        : old.author,
                    'published': (listing.published ?? old.published)
                        ?.toIso8601String(),
                    'difficulty': listing.difficulty,
                    'estimated': listing.estimated,
                    'rating': listing.rating,
                  }),
          );
        }
        final next = !latestOnly || discovered ? page.next : null;
        final cursorPrefs = latestOnly
            ? {
                'headNext': next?.toString(),
                if (next == null) 'headCheckedAt': _now().toIso8601String(),
              }
            : {
                'next': next?.toString(),
                'listed': next == null,
                'pages': pages + 1,
                if (url.queryParameters['start'] == null)
                  'headCheckedAt': _now().toIso8601String(),
              };
        final nextPrefs = {
          ...cursorPrefs,
          'catalogCheckedAt': _now().toIso8601String(),
          'catalogFailedAt': null,
          'catalogIssue': null,
        };
        await _db.transaction(() async {
          for (final entry in committed) {
            await _db.write('catalog', entry.id, entry.toJson());
          }
          await _db.write('preferences', 'source', {
            ..._prefs,
            ...nextPrefs,
            'dismissed': _dismissed.toList(),
            'settled': _settled,
          });
        });
        _prefs.addAll(nextPrefs);
        fetchingCatalog = false;
        for (final entry in committed) {
          _entries[entry.id] = entry;
        }
        _changed();
        unawaited(_drain());
        if (next == null) break;
        head = next.toString();
      }
      final seedIds = librarySeedEntries().map((entry) => entry.id).toSet();
      final detailRows =
          _entries.values
              .where(
                (entry) =>
                    !entry.authored && !_blockedDetails.contains(entry.id),
              )
              .where(
                (entry) =>
                    entry.detailRead == null ||
                    (refresh &&
                        _now().difference(entry.detailRead!) >=
                            const Duration(days: 7)),
              )
              .toList()
            ..sort((a, b) {
              if (seedIds.contains(a.id) != seedIds.contains(b.id))
                return seedIds.contains(a.id) ? -1 : 1;
              return _newest(a, b);
            });
      for (final entry in detailRows) {
        if (_disposed) break;
        try {
          await details(entry.id, language: language, logEvents: false);
        } on FormatException {
          _blockedDetails.add(entry.id);
        } on LibraryRequestFailure catch (error) {
          if (error.retry) rethrow;
          _blockedDetails.add(entry.id);
        }
      }
      if (_disposed) return;
      _prefs['resumeSeconds'] = 0;
      await _persistPreferences();
    } on LibraryRequestFailure catch (error) {
      if (_disposed) return;
      syncMessage = error.message;
      _record('', 'Catalog', error.message);
      if (fetchingCatalog)
        await _recordCatalogFailure(_requestReason(error).label);
      failed = true;
      if (error.retry) _scheduleSync(error.seconds);
    } on FormatException catch (error) {
      syncMessage = error.message;
      _record('', 'Catalog', error.message);
      if (fetchingCatalog)
        await _recordCatalogFailure('Catalog page could not be read');
      failed = true;
    } finally {
      syncing = false;
      if (!failed) syncMessage = null;
      _changed();
    }
  }

  Future<void> _recordCatalogFailure(String reason) async {
    _prefs['catalogIssue'] = reason;
    _prefs['catalogFailedAt'] = _now().toUtc().toIso8601String();
    await _persistPreferences();
  }

  void _scheduleSync(int sourceDelay) {
    if (_disposed) return;
    final oldDelay = _prefs['resumeSeconds'] as int? ?? 0;
    final delay = [
      10,
      sourceDelay,
      (oldDelay * 2).clamp(0, 600),
    ].reduce((a, b) => a > b ? a : b);
    _prefs['resumeSeconds'] = delay;
    _syncRetry = Timer(
      Duration(seconds: delay),
      () => unawaited(synchronize(language: _queuedLanguage ?? 'en')),
    );
  }

  Future<LibraryEntry> details(
    String id, {
    String language = 'en',
    bool refresh = false,
    bool logEvents = true,
  }) {
    final old = _entries[id]!;
    if (_disposed ||
        old.authored ||
        !canCheckScrape(id, LibraryScrapeStage.detail) ||
        (!refresh &&
            old.discoveryVersion == libraryDiscoveryVersion &&
            old.detailRead != null &&
            (old.language == language || old.requestedLanguage == language) &&
            _now().difference(old.detailRead!) <= const Duration(days: 7))) {
      return Future.value(old);
    }
    final key = '$id|$language';
    return _inFlightDetails.putIfAbsent(key, () {
      final attempt = _ScrapeAttempt(
        ++_scrapeSequence,
        old,
        LibraryScrapeStage.detail,
      );
      _detailGenerations[id] = attempt.id;
      return _fetchDetails(attempt, language, logEvents).whenComplete(() {
        _inFlightDetails.remove(key);
        if (_detailGenerations[id] == attempt.id) {
          _detailGenerations.remove(id);
        }
      });
    });
  }

  Future<LibraryEntry> _fetchDetails(
    _ScrapeAttempt attempt,
    String selected,
    bool logEvents,
  ) async {
    final old = attempt.entry;
    final languages = {selected, ...old.languages, 'en', 'de'};
    try {
      for (final language in languages) {
        final url = old.portal.replace(
          queryParameters: {'chlang': language, 'id': old.id},
        );
        attempt
          ..locale = language
          ..route = url
          ..status = null;
        final response = logEvents
            ? await _trackedFetch(old.id, url)
            : await _fetch(url);
        if (_disposed) return old;
        attempt.response(url, response.status);
        if (response.status == 410) {
          return _completeDetails(
            attempt,
            old.withData({
              'withdrawn': true,
              'language': language,
              'detailRead': _now().toIso8601String(),
            }),
          );
        }
        if (response.status == 404) continue;
        try {
          final detail = parseLibraryDetail(
            requireLibraryResponse(response).text,
            old,
            url,
            _now(),
            trace: logEvents
                ? (stage, message, uri) => _record(old.id, stage, message, uri)
                : null,
          );
          if (detail.entry.rules.isEmpty &&
              detail.entry.content == null &&
              detail.entry.diagram == null &&
              !detail.entry.withdrawn) {
            attempt
              ..issueReason = LibraryScrapeReason.layout
              ..issueRoute = url
              ..issueStatus = response.status;
            continue;
          }
          final videos = await _verifyVideos(detail, old.videos);
          return _completeDetails(
            attempt,
            detail.entry.withData({
              'requestedLanguage': selected,
              'videos': videos.map((video) => video.toJson()).toList(),
            }),
          );
        } on FormatException catch (error) {
          if (logEvents) _record(old.id, 'Source page', error.message, url);
          attempt
            ..issueReason = LibraryScrapeReason.layout
            ..issueRoute = url
            ..issueStatus = response.status;
          if (language == languages.last) rethrow;
        }
      }
      throw const FormatException('Source puzzle text could not be read.');
    } on LibraryRequestFailure catch (error) {
      attempt
        ..issueRoute = attempt.route
        ..issueStatus = error.status ?? attempt.status;
      await _failDetails(
        attempt,
        _requestReason(error),
        retry: error.retry
            ? Duration(seconds: error.seconds > 30 ? error.seconds : 30)
            : null,
      );
      rethrow;
    } on FormatException {
      await _failDetails(
        attempt,
        attempt.issueReason ??
            (attempt.status == 404
                ? LibraryScrapeReason.missingPage
                : LibraryScrapeReason.layout),
      );
      rethrow;
    }
  }

  Future<LibraryEntry> _completeDetails(
    _ScrapeAttempt attempt,
    LibraryEntry entry,
  ) async {
    attempt
      ..entry = entry
      ..locale = entry.language
      ..clearIssue();
    final result = _makeScrapeResult(
      attempt,
      entry.withdrawn
          ? LibraryScrapeReason.withdrawn
          : LibraryScrapeReason.parsed,
    );
    final didCommit = await _db.transaction(() async {
      if (_disposed || _detailGenerations[entry.id] != attempt.id) return false;
      await _db.write('catalog', entry.id, entry.toJson());
      await _writeScrape(entry.id, result);
      return true;
    });
    if (didCommit) {
      _rememberScrape(entry.id, result);
      if (!_disposed && _detailGenerations[entry.id] == attempt.id) {
        _entries[entry.id] = entry;
        _blockedDetails.remove(entry.id);
        _changed();
      }
    }
    return didCommit ? entry : (_entries[entry.id] ?? entry);
  }

  Future<void> _failDetails(
    _ScrapeAttempt attempt,
    LibraryScrapeReason reason, {
    Duration? retry,
  }) async {
    if (_disposed || _detailGenerations[attempt.entry.id] != attempt.id) return;
    final result = _makeScrapeResult(
      attempt,
      reason,
      retryAt: retry == null ? null : _now().toUtc().add(retry),
    );
    final didCommit = await _db.transaction(() async {
      if (_disposed || _detailGenerations[attempt.entry.id] != attempt.id) {
        return false;
      }
      await _writeScrape(attempt.entry.id, result);
      return true;
    });
    if (didCommit) {
      _rememberScrape(attempt.entry.id, result);
      _changed();
    }
  }

  LibraryScrapeReason _requestReason(LibraryRequestFailure error) {
    if (error.status == 429 || (error.retry && error.seconds > 0)) {
      return LibraryScrapeReason.rateLimit;
    }
    return error.retry
        ? LibraryScrapeReason.connection
        : LibraryScrapeReason.missingPage;
  }

  Future<List<LibraryVideo>> _verifyVideos(
    LibraryDetail detail,
    List<LibraryVideo> previous,
  ) async {
    final known = {for (final video in previous) video.id: video};
    final curated = librarySeedEntries()
        .where((entry) => entry.id == detail.entry.id)
        .firstOrNull;
    for (final video in curated?.videos ?? const <LibraryVideo>[]) {
      known.putIfAbsent(video.id, () => video);
    }
    for (final id in {...detail.videoIds, ...known.keys}) {
      if (_disposed) break;
      final watch = Uri.https('www.youtube.com', '/watch', {'v': id});
      final existing = known[id];
      try {
        final response = await _fetch(watch);
        if (response.status == 404 || response.status == 410) {
          if (existing != null)
            known[id] = LibraryVideo(
              id,
              existing.source,
              existing.reviewDate,
              date: existing.date,
              note: existing.note,
              available: false,
            );
          continue;
        }
        if (response.status != 200) continue;
        final document = html.parse(response.text);
        final urls = document
            .querySelectorAll(
              'link[itemprop="channelId"], meta[itemprop="channelId"], link[itemprop="url"]',
            )
            .map(
              (node) =>
                  node.attributes['content'] ?? node.attributes['href'] ?? '',
            );
        final official = urls.any(
          (value) =>
              value == 'UCC-UOdK8-mIjxBQm_ot1T-Q' ||
              value ==
                  'https://www.youtube.com/channel/UCC-UOdK8-mIjxBQm_ot1T-Q',
        );
        final unavailable = RegExp(
          r'"status"\s*:\s*"(?:UNPLAYABLE|ERROR)"[^}]{0,300}"reason"\s*:\s*"[^"]*(?:private|removed)',
          caseSensitive: false,
        ).hasMatch(response.text);
        if (unavailable && existing != null) {
          known[id] = LibraryVideo(
            id,
            existing.source,
            existing.reviewDate,
            date: existing.date,
            note: existing.note,
            available: false,
          );
        } else if (official &&
            (detail.videoIds.contains(id) || existing != null)) {
          final date = document
              .querySelector('meta[itemprop="datePublished"]')
              ?.attributes['content'];
          known[id] = LibraryVideo(
            id,
            'Author solve section and official Cracking the Cryptic upload',
            _now().toIso8601String(),
            date: DateTime.tryParse(date ?? '') ?? existing?.date,
            note: existing?.note,
          );
        }
      } on LibraryRequestFailure {
        // A transient failure never removes editorial credit.
      }
    }
    return known.values.toList()
      ..sort((a, b) => _nullable(a.date, b.date, (a, b) => b.compareTo(a)));
  }

  Future<void> _setEntry(LibraryEntry entry) async {
    await _db.write('catalog', entry.id, entry.toJson());
    _entries[entry.id] = entry;
    _changed();
  }

  Future<void> setAutomatic(bool enabled) async {
    if (_disposed) return;
    _prefs['automatic'] = enabled;
    await _persistPreferences();
    _changed();
    if (enabled) {
      unawaited(resumeDownloads());
    } else {
      for (final job in _jobs.values.toList()) {
        if (_disposed) return;
        if (!job.manual && job.state != LibraryJobState.failed) {
          await _putJob(
            LibraryJob(job.id, job.revision, false, LibraryJobState.paused),
          );
        }
      }
      _changed();
    }
  }

  Future<void> requestDownload(String id, {bool replace = false}) async {
    if (!canCheckScrape(id, LibraryScrapeStage.download) ||
        !canCheckScrape(id, LibraryScrapeStage.detail) ||
        !_enqueueing.add(id)) {
      return;
    }
    try {
      final entry = _entries[id]!;
      if (!replace &&
          _downloads[id]?.availability == LibraryAvailability.play) {
        return;
      }
      final existing = _jobs[id];
      if (existing?.state == LibraryJobState.downloading ||
          existing?.state == LibraryJobState.queued)
        return;
      _dismissed.remove(id);
      _settled.remove(id);
      await _persistPreferences();
      if (_disposed || _dismissed.contains(id)) return;
      await _putJob(
        LibraryJob(id, entry.revision, true, LibraryJobState.queued),
      );
      _changed();
      unawaited(_drain());
    } finally {
      _enqueueing.remove(id);
    }
  }

  Future<void> cancelDownload(String id) async {
    if (_disposed) return;
    if (_jobs.containsKey(id)) _record(id, 'Download', 'Cancelled.');
    _dismissed.add(id);
    _downloadAttempts.remove(id);
    _explicitRetries.remove(id);
    await _forgetJob(id);
    if (_disposed) return;
    await _persistPreferences();
    _changed();
  }

  Future<void> removeDownload(String id) async {
    if (_disposed || _entries[id]?.authored == true) return;
    _downloads.remove(id);
    await _db.erase('downloads', id);
    await cancelDownload(id);
  }

  Future<void> retryDownload(String id) async {
    final row = scrapeRow(id);
    final job = _jobs[id];
    if (row == null ||
        !canCheckScrape(id, LibraryScrapeStage.detail) ||
        job == null ||
        (job.state != LibraryJobState.failed &&
            job.state != LibraryJobState.paused) ||
        !_enqueueing.add(id)) {
      return;
    }
    try {
      if (!canCheckScrape(id, LibraryScrapeStage.download)) {
        // The queue's existing explicit retry handles a restored connection.
        // A source's rate limit still applies to every entry point.
        if (row.download?.reason != LibraryScrapeReason.connection) return;
        _explicitRetries.add(id);
      }
      if (job.state == LibraryJobState.failed) {
        await _setEntry(row.entry.withData({'detailRead': null}));
      }
      if (_disposed || _jobs[id] != job || _dismissed.contains(id)) {
        _explicitRetries.remove(id);
        return;
      }
      await _putJob(LibraryJob(id, job.revision, true, LibraryJobState.queued));
      _changed();
      unawaited(_drain());
    } finally {
      _enqueueing.remove(id);
    }
  }

  Future<void> resumeDownloads() async {
    for (final job in _jobs.values.toList()) {
      if (_disposed) return;
      if (job.state == LibraryJobState.paused &&
          (job.manual || automatic) &&
          canCheckScrape(job.id, LibraryScrapeStage.detail) &&
          canCheckScrape(job.id, LibraryScrapeStage.download)) {
        await _putJob(
          LibraryJob(job.id, job.revision, job.manual, LibraryJobState.queued),
        );
      }
    }
    await _drain();
    if (_disposed) return;
    final laterRetries =
        _jobs.values
            .where(
              (job) =>
                  job.state == LibraryJobState.paused &&
                  (job.manual || automatic),
            )
            .expand(
              (job) => LibraryScrapeStage.values
                  .map((stage) => scrapeResult(job.id, stage)?.retryAt)
                  .nonNulls,
            )
            .where((time) => time.isAfter(_now()))
            .toList()
          ..sort();
    if (laterRetries.isNotEmpty)
      _scheduleJobRetry(laterRetries.first.difference(_now()));
  }

  Future<void> _enqueueAutomatic() async {
    if (!automatic || _disposed) return;
    final active = _jobs.values
        .where((job) => job.state != LibraryJobState.failed)
        .length;
    if (active >= 10) return;
    final missing =
        _entries.values
            .where(
              (entry) =>
                  !entry.authored &&
                  !entry.withdrawn &&
                  (_downloads[entry.id]?.availability !=
                          LibraryAvailability.play ||
                      (entry.revision.isNotEmpty &&
                          !matchesSourceEdition(
                            _downloads[entry.id]!,
                            entry,
                          ))) &&
                  !_jobs.containsKey(entry.id) &&
                  !_dismissed.contains(entry.id) &&
                  _settled[entry.id] != _acquisitionKey(entry),
            )
            .toList()
          ..sort(_newest);
    for (final entry in missing.take(10 - active)) {
      if (!automatic || _disposed) break;
      if (_jobs.containsKey(entry.id) || _dismissed.contains(entry.id))
        continue;
      await _putJob(
        LibraryJob(entry.id, entry.revision, false, LibraryJobState.queued),
      );
    }
  }

  String _acquisitionKey(LibraryEntry entry) =>
      '$libraryDiscoveryVersion/${LibraryImport.resolverVersion}/${entry.revision}';

  Future<void> _drain() {
    if (_disposed) return Future.value();
    if (_downloadWork case final current?) return current;
    final work = _runDownloadQueue().whenComplete(() {
      _downloadWork = null;
      _changed();
    });
    _downloadWork = work;
    return work;
  }

  Future<void> _runDownloadQueue() async {
    try {
      while (!_disposed) {
        await _enqueueAutomatic();
        final candidates =
            _jobs.values
                .where(
                  (job) =>
                      (job.manual || automatic) &&
                      job.state == LibraryJobState.queued &&
                      canCheckScrape(job.id, LibraryScrapeStage.detail) &&
                      (_explicitRetries.contains(job.id) ||
                          canCheckScrape(job.id, LibraryScrapeStage.download)),
                )
                .toList()
              ..sort(
                (a, b) => a.manual == b.manual
                    ? _newest(_entries[a.id]!, _entries[b.id]!)
                    : a.manual
                    ? -1
                    : 1,
              );
        if (candidates.isEmpty) break;
        final selected = candidates.first;
        _explicitRetries.remove(selected.id);
        await _putJob(
          LibraryJob(
            selected.id,
            selected.revision,
            selected.manual,
            LibraryJobState.downloading,
          ),
        );
        _changed();
        if (!_jobAllowed(selected.id)) continue;
        final attempt = _ScrapeAttempt(
          ++_scrapeSequence,
          _entries[selected.id]!,
          LibraryScrapeStage.download,
        );
        _downloadAttempts[selected.id] = attempt;
        try {
          await _runJob(selected.id, attempt);
        } on LibraryRequestFailure catch (error) {
          if (_disposed) return;
          if (!_jobAllowed(selected.id, attempt)) continue;
          final delay = Duration(
            seconds: error.seconds > 30 ? error.seconds : 30,
          );
          if (attempt.route != null) attempt.issueRoute = attempt.route;
          attempt.issueStatus = error.status ?? attempt.status;
          await _failDownload(
            selected.id,
            attempt,
            error.retry
                ? _requestReason(error)
                : attempt.issueReason ?? LibraryScrapeReason.brokenShare,
            error.message,
            retry: error.retry ? delay : null,
          );
          if (error.retry) {
            _scheduleJobRetry(delay);
            break;
          }
        } on FileSystemException {
          await _pauseForStorage(selected.id, attempt);
          break;
        } on SqliteException catch (error) {
          if (error.resultCode != 13) rethrow; // SQLITE_FULL.
          await _pauseForStorage(selected.id, attempt);
          break;
        } on FormatException catch (error) {
          if (_disposed) return;
          await _failDownload(
            selected.id,
            attempt,
            attempt.issueReason ?? LibraryScrapeReason.missingPackage,
            error.message,
          );
        } finally {
          if (identical(_downloadAttempts[selected.id], attempt)) {
            _downloadAttempts.remove(selected.id);
          }
          _changed();
        }
      }
    } on SqliteException {
      if (!_disposed) rethrow;
    }
  }

  void _scheduleJobRetry(Duration delay) {
    _jobRetry?.cancel();
    _jobRetry = Timer(delay, () => unawaited(resumeDownloads()));
  }

  Future<void> _runJob(String id, _ScrapeAttempt attempt) async {
    final previous = _downloads[id];
    final selected = _entries[id]!;
    _record(
      id,
      'Download',
      '${_jobs[id]?.manual == true ? "Requested" : "Automatic"} download · ${selected.title}. '
          'Discovery $libraryDiscoveryVersion, resolver ${LibraryImport.resolverVersion}.',
      selected.portal,
    );
    Future<LibraryResponse> fetch(Uri uri) async {
      attempt
        ..route = uri
        ..status = null;
      final response = await _trackedFetch(id, uri);
      attempt.response(uri, response.status);
      return response;
    }

    void trace(String stage, String message, Uri? uri) {
      _record(id, stage, message, uri);
      if (stage == 'Verification' && !message.startsWith('Accepted')) {
        attempt
          ..issueRoute = uri
          ..issueStatus = attempt.route == uri ? attempt.status : null
          ..issueReason = LibraryScrapeReason.ambiguous;
      }
      if (stage == 'Decode' && !message.startsWith('Decoded')) {
        attempt
          ..issueRoute = uri
          ..issueStatus = attempt.route == uri ? attempt.status : null
          ..issueReason = LibraryScrapeReason.unsupported;
      }
      if (stage == 'Artwork') {
        attempt
          ..issueRoute = uri ?? attempt.route
          ..issueStatus = attempt.status
          ..issueReason = LibraryScrapeReason.artwork;
      }
    }

    final entry = await details(
      id,
      language: selected.requestedLanguage ?? selected.language,
      refresh: previous != null && _jobs[id]?.manual == true,
    );
    if (_disposed || !_jobAllowed(id, attempt)) return;
    attempt.entry = entry;
    if (entry.withdrawn) {
      _record(
        id,
        'Source page',
        'Puzzle withdrawn by the source.',
        entry.portal,
      );
      final result = _makeScrapeResult(attempt, LibraryScrapeReason.withdrawn);
      final committed = await _db.transaction(() async {
        if (!_jobAllowed(id, attempt)) return false;
        await _writeScrape(id, result);
        await _db.erase('jobs', id);
        return true;
      });
      if (committed) {
        _rememberScrape(id, result);
        if (_jobAllowed(id, attempt)) _jobs.remove(id);
      }
      return;
    }
    _record(
      id,
      'Source page',
      '${entry.language} · ${(entry.content == null ? 0 : 1) + entry.alternativeContent.length} player link(s). '
          '${entry.diagram == null ? "No diagram found." : "Diagram found."}',
      entry.portal,
    );
    LibraryDownload? result;
    try {
      final choices = await LibraryImport.readEditionChoices(
        entry,
        fetch,
        trace: trace,
      );
      if (!_jobAllowed(id, attempt)) return;
      if (choices.length > 1) {
        await _recordEditionChoices(id, attempt, choices, previous);
        return;
      }
      result =
          choices.singleOrNull ??
          await LibraryImport.read(entry, fetch, trace: trace);
    } on LibraryRequestFailure catch (error) {
      trace('Resolver', error.message, null);
      if (error.retry) rethrow;
    }
    if (_disposed || !_jobAllowed(id, attempt)) return;
    if (result?.availability != LibraryAvailability.play) {
      for (final language in entry.languages.where(
        (language) =>
            (language == 'en' || language == 'de') &&
            language != entry.language,
      )) {
        if (!_jobAllowed(id, attempt) || _disposed) return;
        final uri = entry.portal.replace(
          queryParameters: {'chlang': language, 'id': id},
        );
        trace(
          'Source page',
          'Checking the $language edition for another play link.',
          uri,
        );
        final page = await fetch(uri);
        if (page.status == 404 || page.status == 410) continue;
        LibraryEntry other;
        try {
          other = parseLibraryDetail(
            requireLibraryResponse(page).text,
            entry,
            uri,
            _now(),
            trace: trace,
          ).entry;
        } on FormatException catch (error) {
          // A malformed translation must not discard the primary diagram.
          trace('Source page', error.message, uri);
          continue;
        }
        if (other.withdrawn) continue;
        final seen = {entry.content, ...entry.alternativeContent};
        final links = [
          other.content,
          ...other.alternativeContent,
        ].nonNulls.where((url) => !seen.contains(url)).toList();
        if (links.isEmpty) continue;
        final translated = await LibraryImport.read(
          entry.withData({
            'content': links.first,
            'alternativeContent': links.skip(1).toList(),
          }),
          fetch,
          trace: trace,
        );
        if (translated != null &&
            (result == null ||
                translated.availability == LibraryAvailability.play)) {
          result = translated;
        }
        if (result?.availability == LibraryAvailability.play) break;
      }
    }
    if (_disposed || !_jobAllowed(id, attempt)) return;
    for (final reason in result?.supportReasons ?? const <String>[]) {
      trace('Import', reason, null);
    }
    if ((result == null ||
            result.availability == LibraryAvailability.original) &&
        entry.diagram != null) {
      final link = Uri.tryParse(entry.diagram!);
      if (link != null && isLibraryDiagramLink(link)) {
        final response = await fetch(link);
        if (response.status == 200 && await _decodeImage(response.bytes)) {
          trace(
            'Diagram',
            'Verified the setter’s image for offline use.',
            link,
          );
          result = (result ?? LibraryDownload(entry)).withDiagram(
            base64Encode(response.bytes),
          );
        } else if (response.status == 429 || response.status >= 500) {
          requireLibraryResponse(response);
        } else {
          trace('Diagram', 'No usable puzzle image in the response.', link);
        }
      }
    }
    if (_disposed || !_jobAllowed(id, attempt)) return;
    if (result?.availability == LibraryAvailability.play &&
        previous?.diagram != null &&
        previous!.entry.revision == entry.revision) {
      result = result!.withDiagram(previous.diagram!);
    }
    final active = _jobs[id]!;
    final hasShare =
        entry.content != null || entry.alternativeContent.isNotEmpty;
    final reason = switch (result?.availability) {
      LibraryAvailability.play => LibraryScrapeReason.native,
      LibraryAvailability.view when !hasShare => LibraryScrapeReason.worksheet,
      LibraryAvailability.view =>
        attempt.issueReason ?? LibraryScrapeReason.brokenShare,
      LibraryAvailability.original =>
        attempt.issueReason ?? LibraryScrapeReason.unsupported,
      null when hasShare =>
        attempt.issueReason ?? LibraryScrapeReason.brokenShare,
      null => attempt.issueReason ?? LibraryScrapeReason.missingPackage,
    };
    if (result?.availability == LibraryAvailability.play) {
      attempt.clearIssue();
      final resolved = result!.provenance['resolvedUrl'] as String?;
      if (resolved != null) attempt.route = Uri.tryParse(resolved);
    }
    if ((result == null && active.manual) ||
        (previous != null &&
            (result?.availability.index ?? -1) < previous.availability.index)) {
      await _failDownload(
        id,
        attempt,
        reason,
        previous != null
            ? 'No better offline copy was found. Your saved copy is available.'
            : 'No playable grid or downloadable puzzle diagram was found on the setter’s puzzle page.',
      );
      return;
    }
    final scrape = _makeScrapeResult(attempt, reason);
    final logged = await _db.transaction(() async {
      if (!_jobAllowed(id, attempt)) return false;
      if (result != null) {
        final previous = _downloads[id];
        final oldFingerprint = previous?.provenance['fingerprint'] as String?;
        final newFingerprint = result.provenance['fingerprint'] as String?;
        if (previous != null &&
            oldFingerprint != null &&
            newFingerprint != null &&
            oldFingerprint != newFingerprint) {
          await _db.write(
            'downloads',
            '$id|archive|$oldFingerprint',
            previous.toJson(),
          );
        }
        await _db.write('downloads', id, result.toJson());
      }
      await _db.write('preferences', 'source', {
        ..._prefs,
        'dismissed': _dismissed.toList(),
        'settled': {..._settled, id: _acquisitionKey(entry)},
      });
      await _writeScrape(id, scrape);
      await _db.erase('jobs', id);
      return true;
    });
    if (!logged) return;
    _rememberScrape(id, scrape);
    _settled[id] = _acquisitionKey(entry);
    if (result != null) {
      final previous = _downloads[id];
      final oldFingerprint = previous?.provenance['fingerprint'] as String?;
      final newFingerprint = result.provenance['fingerprint'] as String?;
      if (previous != null &&
          oldFingerprint != null &&
          newFingerprint != null &&
          oldFingerprint != newFingerprint) {
        _archives['$id|archive|$oldFingerprint'] = previous;
      }
      _downloads[id] = result;
    }
    _jobs.remove(id);
    _record(id, 'Saved', switch (result?.availability) {
      LibraryAvailability.play => 'Native puzzle ready to play offline.',
      LibraryAvailability.view => 'Diagram saved for an offline worksheet.',
      LibraryAvailability.original =>
        'Source reference saved. The native player cannot open this edition.',
      null => 'No playable package or usable diagram found.',
    });
  }

  Future<void> _failDownload(
    String id,
    _ScrapeAttempt attempt,
    LibraryScrapeReason reason,
    String message, {
    Duration? retry,
  }) async {
    if (_disposed || !_jobAllowed(id, attempt)) return;
    final existing = _jobs[id]!;
    final job = LibraryJob(
      id,
      attempt.entry.revision,
      existing.manual,
      retry != null || reason == LibraryScrapeReason.storage
          ? LibraryJobState.paused
          : LibraryJobState.failed,
      reason: message,
    );
    final result = _makeScrapeResult(
      attempt,
      reason,
      retryAt: retry == null ? null : _now().toUtc().add(retry),
    );
    try {
      final committed = await _db.transaction(() async {
        if (!_jobAllowed(id, attempt)) return false;
        await _db.write('jobs', id, job.toJson());
        await _writeScrape(id, result);
        return true;
      });
      if (!committed) return;
    } on SqliteException catch (error) {
      if (error.resultCode != 13) rethrow;
    } on FileSystemException {
      // A full disk can still show the issue until storage is available again.
    }
    if (_jobAllowed(id, attempt)) _jobs[id] = job;
    _rememberScrape(id, result);
    _record(
      id,
      job.state == LibraryJobState.failed ? 'Failed' : 'Paused',
      message,
    );
  }

  Future<void> _pauseForStorage(String id, _ScrapeAttempt attempt) =>
      _failDownload(
        id,
        attempt,
        LibraryScrapeReason.storage,
        'Waiting for room on the device.',
      );

  bool _jobAllowed(String id, [_ScrapeAttempt? attempt]) {
    final job = _jobs[id];
    return (attempt == null || identical(_downloadAttempts[id], attempt)) &&
        job != null &&
        !_dismissed.contains(id) &&
        (job.manual || automatic);
  }

  Future<void> _putJob(LibraryJob job) async {
    _jobs[job.id] = job;
    if (job.reason case final reason?) {
      _record(
        job.id,
        job.state == LibraryJobState.failed ? 'Failed' : 'Paused',
        reason,
      );
    }
    await _db.write('jobs', job.id, job.toJson());
  }

  Future<void> _forgetJob(String id) async {
    _jobs.remove(id);
    await _db.erase('jobs', id);
  }

  Future<void> _persistPreferences() => _db.write('preferences', 'source', {
    ..._prefs,
    'dismissed': _dismissed.toList(),
    'settled': _settled,
  });

  int _newest(LibraryEntry a, LibraryEntry b) {
    final date = _nullable(a.published, b.published, (a, b) => b.compareTo(a));
    return date == 0 ? b.id.compareTo(a.id) : date;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _disposed = true;
    notifyListeners();
    _syncRetry?.cancel();
    _jobRetry?.cancel();
    for (final request in _activeRequests.toList()) {
      if (!request.isCompleted) request.completeError(_closedFailure);
    }
    _transport?.close();
    final operations = <Future<dynamic>>[
      if (_synchronizing case final sync?) sync,
      if (_downloadWork case final downloads?) downloads,
      ..._inFlightDetails.values,
    ];
    try {
      await Future.wait(
        operations.map((work) async {
          try {
            await work;
          } on LibraryRequestFailure {
            // Waiting network operations may complete with the requested shutdown.
          }
        }),
      );
    } finally {
      if (_eventWrites case final writes?) await writes;
      await _db.close();
      super.dispose();
    }
  }
}

int _nullable<T>(T? a, T? b, int Function(T, T) compare) => a == null
    ? (b == null ? 0 : 1)
    : b == null
    ? -1
    : compare(a, b);

List<LibraryEntry> _parseLibrarySeed(String data) => (jsonDecode(data) as List)
    .cast<Map<String, dynamic>>()
    .map(LibraryEntry.fromJson)
    .toList();

class _ScrapeAttempt {
  _ScrapeAttempt(this.id, this.entry, this.stage);

  final int id;
  LibraryEntry entry;
  final LibraryScrapeStage stage;
  Uri? route;
  int? status;
  String? locale;
  Uri? issueRoute;
  int? issueStatus;
  LibraryScrapeReason? issueReason;

  void response(Uri uri, int code) {
    route = uri;
    status = code;
    if (code >= 400 &&
        (stage == LibraryScrapeStage.detail ||
            uri.host != entry.portal.host ||
            uri.path != entry.portal.path)) {
      issueRoute = uri;
      issueStatus = code;
    }
  }

  void clearIssue() {
    issueRoute = null;
    issueStatus = null;
    issueReason = null;
  }
}
