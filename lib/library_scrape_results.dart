import 'library_models.dart';

enum LibraryScrapeStage {
  detail('Setter page'),
  download('Offline download');

  const LibraryScrapeStage(this.label);
  final String label;
}

enum LibraryScrapeReason {
  parsed('Setter page checked'),
  native('Native puzzle saved'),
  worksheet('Image-only source'),
  recovered('Recovered locally'),
  withdrawn('Withdrawn'),
  layout('Setter page could not be read', issue: true),
  missingPage('Setter page not found', issue: true),
  brokenShare('Player link failed', issue: true),
  ambiguous('Puzzle edition could not be verified', issue: true),
  editionChoice('Multiple verified editions · Choose an edition', issue: true),
  unsupported('Puzzle format or rule is unsupported', issue: true),
  missingPackage(
    'No playable package or usable diagram was published',
    issue: true,
  ),
  artwork('Required puzzle artwork was unavailable', issue: true),
  rateLimit('Source asked to wait', issue: true),
  connection('Waiting for a source connection', issue: true),
  storage('Waiting for device storage', issue: true);

  const LibraryScrapeReason(this.label, {this.issue = false});
  final String label;
  final bool issue;
}

class LibraryScrapeResult {
  const LibraryScrapeResult({
    required this.attempt,
    required this.stage,
    required this.reason,
    required this.checkedAt,
    required this.locale,
    required this.revision,
    required this.discoveryVersion,
    required this.importerVersion,
    this.lastSuccess,
    this.route,
    this.httpStatus,
    this.retryAt,
    this.recoveredAt,
  });

  final int attempt;
  final LibraryScrapeStage stage;
  final LibraryScrapeReason reason;
  final DateTime checkedAt;
  final String locale;
  final String revision;
  final int discoveryVersion;
  final int importerVersion;
  final DateTime? lastSuccess;
  final String? route;
  final int? httpStatus;
  final DateTime? retryAt;
  final DateTime? recoveredAt;

  String get label => [
    reason.label,
    if (reason.issue && httpStatus != null) 'HTTP $httpStatus',
  ].join(' · ');

  Map<String, Object?> toJson() => {
    'attempt': attempt,
    'stage': stage.name,
    'reason': reason.name,
    'checkedAt': checkedAt.toIso8601String(),
    'locale': locale,
    'revision': revision,
    'discoveryVersion': discoveryVersion,
    'importerVersion': importerVersion,
    if (lastSuccess != null) 'lastSuccess': lastSuccess!.toIso8601String(),
    if (route != null) 'route': route,
    if (httpStatus != null) 'httpStatus': httpStatus,
    if (retryAt != null) 'retryAt': retryAt!.toIso8601String(),
    if (recoveredAt != null) 'recoveredAt': recoveredAt!.toIso8601String(),
  };

  static LibraryScrapeResult fromJson(Map<String, dynamic> json) {
    DateTime? date(String key) => DateTime.tryParse(json[key] as String? ?? '');
    return LibraryScrapeResult(
      attempt: json['attempt'] as int,
      stage: LibraryScrapeStage.values.byName(json['stage'] as String),
      reason: LibraryScrapeReason.values.byName(json['reason'] as String),
      checkedAt: date('checkedAt')!,
      locale: json['locale'] as String,
      revision: json['revision'] as String,
      discoveryVersion: json['discoveryVersion'] as int,
      importerVersion: json['importerVersion'] as int,
      lastSuccess: date('lastSuccess'),
      route: json['route'] as String?,
      httpStatus: json['httpStatus'] as int?,
      retryAt: date('retryAt'),
      recoveredAt: date('recoveredAt'),
    );
  }
}

enum LibraryOfflineStatus {
  native('Saved game playable'),
  worksheet('Worksheet available'),
  editions('Choose a saved edition'),
  reference('Saved source reference'),
  none('No offline puzzle saved');

  const LibraryOfflineStatus(this.label);
  final String label;
}

class LibraryScrapeRow {
  const LibraryScrapeRow(
    this.entry,
    this.offline,
    this.detail,
    this.download,
    this.job,
  );

  final LibraryEntry entry;
  final LibraryOfflineStatus offline;
  final LibraryScrapeResult? detail;
  final LibraryScrapeResult? download;
  final LibraryJob? job;

  LibraryScrapeResult? result(LibraryScrapeStage stage) =>
      stage == LibraryScrapeStage.detail ? detail : download;

  Iterable<LibraryScrapeResult> get results => [detail, download].nonNulls;

  List<LibraryScrapeResult> get issues => entry.withdrawn
      ? []
      : (results.where((result) => result.reason.issue).toList()
          ..sort((a, b) => b.checkedAt.compareTo(a.checkedAt)));

  String get report => [
    '${entry.id} · ${entry.title} · ${entry.author}',
    'Available offline · ${offline.label}',
    for (final stage in LibraryScrapeStage.values)
      if (result(stage) case final item?)
        [
          stage.label,
          item.label,
          item.checkedAt.toIso8601String(),
          if (item.revision.isNotEmpty) 'Edition ${item.revision}',
          item.locale,
          'Discovery ${item.discoveryVersion}, importer ${item.importerVersion}',
          if (item.lastSuccess case final time?)
            'Last success ${time.toIso8601String()}',
          if (item.recoveredAt case final time?)
            'Recovered ${time.toIso8601String()}',
          if (item.retryAt case final time?)
            'Retry after ${time.toIso8601String()}',
          ?item.route,
        ].join(' · ')
      else
        '${stage.label} · No recorded result',
  ].join('\n');
}
