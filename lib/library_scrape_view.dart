import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library_event_log_view.dart';
import 'library_models.dart';
import 'library_scrape_results.dart';
import 'library_store.dart';

enum _ResultScope {
  issues('Needs attention'),
  all('All'),
  unchecked('Unchecked');

  const _ResultScope(this.label);
  final String label;
}

typedef LibraryOpenPuzzle = void Function(BuildContext context, String id);

class LibraryScrapeView extends StatefulWidget {
  const LibraryScrapeView({
    super.key,
    required this.store,
    required this.openPuzzle,
  });

  final LibraryStore store;
  final LibraryOpenPuzzle openPuzzle;

  @override
  State<LibraryScrapeView> createState() => _LibraryScrapeViewState();
}

class _LibraryScrapeViewState extends State<LibraryScrapeView> {
  LibraryStore get store => widget.store;
  _ResultScope _scope = _ResultScope.issues;
  LibraryScrapeStage? _stage;
  LibraryScrapeStage _uncheckedStage = LibraryScrapeStage.detail;
  LibraryScrapeReason? _reason;
  LibraryOfflineStatus? _offline;
  bool _featured = false;
  String _search = '';
  List<({String id, LibraryScrapeStage stage})>? _batch;
  int _batchCursor = 0;
  bool _paused = false;
  bool _running = false;

  bool _matches(LibraryScrapeRow row) {
    final relevant = _visibleResults(row);
    if (_scope == _ResultScope.issues && relevant.isEmpty) return false;
    if (_scope == _ResultScope.unchecked &&
        row.result(_uncheckedStage) != null) {
      return false;
    }
    if (_scope == _ResultScope.all &&
        (_stage != null || _reason != null) &&
        relevant.isEmpty) {
      return false;
    }
    if (_offline != null && row.offline != _offline) return false;
    if (_featured && row.entry.videos.isEmpty) return false;
    final entry = row.entry;
    return '${entry.id} ${entry.title} ${entry.author}'.toLowerCase().contains(
      _search,
    );
  }

  List<LibraryScrapeResult> _visibleResults(LibraryScrapeRow row) {
    if (_scope == _ResultScope.unchecked) return [];
    final source = _scope == _ResultScope.issues ? row.issues : row.results;
    return source
        .where(
          (result) =>
              (_stage == null || result.stage == _stage) &&
              (_reason == null || result.reason == _reason),
        )
        .toList()
      ..sort((a, b) => b.checkedAt.compareTo(a.checkedAt));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final indexed = store.scrapeRows.toList();
      final issues = indexed.where((row) => row.issues.isNotEmpty).length;
      final checkedDetail = indexed.where((row) => row.detail != null).length;
      final checkedDownload = indexed
          .where((row) => row.download != null)
          .length;
      final visible = indexed.where(_matches).toList()
        ..sort((a, b) {
          final time =
              (_visibleResults(
                    b,
                  ).firstOrNull?.checkedAt.millisecondsSinceEpoch ??
                  0) -
              (_visibleResults(
                    a,
                  ).firstOrNull?.checkedAt.millisecondsSinceEpoch ??
                  0);
          return time == 0 ? a.entry.id.compareTo(b.entry.id) : time;
        });
      return Scaffold(
        appBar: AppBar(title: const Text('Scrape results')),
        body: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Logic Masters catalog on this device',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        [
                          '${indexed.length} indexed',
                          '$checkedDetail detail checked',
                          '$checkedDownload download checked',
                          '$issues need attention',
                        ].join(' · '),
                      ),
                      Text(
                        [
                          store.complete
                              ? 'Catalog complete'
                              : 'Catalog partial',
                          if (store.catalogCheckedAt case final time?)
                            'Synced ${_date(context, time)}',
                        ].join(' · '),
                      ),
                      if (store.catalogIssue case final issue?)
                        _CatalogIssue(store: store, issue: issue),
                      const SizedBox(height: 12),
                      TextField(
                        decoration: const InputDecoration(
                          labelText: 'Search ID, title or setter',
                          prefixIcon: Icon(Icons.search),
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (value) => setState(
                          () => _search = value.trim().toLowerCase(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final value in _ResultScope.values)
                            ChoiceChip(
                              label: Text(value.label),
                              selected: value == _scope,
                              onSelected: (_) => setState(() => _scope = value),
                            ),
                          ActionChip(
                            avatar: const Icon(Icons.filter_list),
                            label: Text(
                              _scope == _ResultScope.unchecked
                                  ? 'Filters · ${_uncheckedStage.label}'
                                  : 'Result filters',
                            ),
                            onPressed: _filters,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (_scope == _ResultScope.issues)
                            OutlinedButton(
                              onPressed: visible.isEmpty
                                  ? null
                                  : () => _copy(
                                      context,
                                      [
                                        'Scrape results · ${DateTime.now().toUtc().toIso8601String()}',
                                        'Needs attention · ${_stage?.label ?? 'All stages'} · '
                                            '${_reason?.label ?? 'All reasons'} · '
                                            '${_offline?.label ?? 'All local availability'}'
                                            '${_featured ? ' · Featured on CtC' : ''}',
                                        for (final row in visible) row.report,
                                      ].join('\n\n'),
                                    ),
                              child: const Text('Copy visible issues'),
                            ),
                          OutlinedButton(
                            onPressed: _batch != null || visible.isEmpty
                                ? null
                                : () => _confirmBatch(visible, retry: false),
                            child: const Text('Check puzzles'),
                          ),
                          if (_scope == _ResultScope.issues)
                            TextButton(
                              onPressed:
                                  _batch != null ||
                                      !visible.any(
                                        (row) => _retryStage(row) != null,
                                      )
                                  ? null
                                  : () => _confirmBatch(visible, retry: true),
                              child: const Text(
                                'Retry eligible visible issues',
                              ),
                            ),
                        ],
                      ),
                      if (_batch case final batch?)
                        _progress(context, batch.length),
                      if (_scope == _ResultScope.issues)
                        Text('${visible.length} of $issues issues shown'),
                      if (visible.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            _empty(
                              indexed.length,
                              checkedDetail,
                              checkedDownload,
                              issues,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final row = visible[index];
                  final latest = _visibleResults(row).firstOrNull;
                  return ListTile(
                    key: ValueKey(row.entry.id),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    title: Text(row.entry.title),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${row.entry.author} · ${row.entry.id}'),
                        Text(switch (latest) {
                          _ when row.entry.withdrawn => 'Withdrawn',
                          final result? => [
                            result.stage.label,
                            result.label,
                            _date(context, result.checkedAt),
                            if (store.staleScrape(row.entry.id, result))
                              'Stale',
                          ].join(' · '),
                          null =>
                            _scope == _ResultScope.unchecked
                                ? '${_uncheckedStage.label} · No recorded result'
                                : 'No recorded result',
                        }),
                        Text('Available offline · ${row.offline.label}'),
                      ],
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => _ScrapeDetails(
                          store: store,
                          id: row.entry.id,
                          openPuzzle: widget.openPuzzle,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      );
    },
  );

  String _empty(int indexed, int detail, int downloads, int issues) {
    if (indexed == 0) return 'No Logic Masters entries have been indexed.';
    if (_scope == _ResultScope.issues && issues == 0) {
      return detail + downloads == 0
          ? 'This catalog has no recorded checks yet.'
          : 'No outstanding issues among recorded checks.';
    }
    return 'No puzzles match these filters.';
  }

  LibraryScrapeStage? _retryStage(LibraryScrapeRow row) => _visibleResults(row)
      .map((result) => result.stage)
      .where((stage) => store.canCheckScrape(row.entry.id, stage))
      .firstOrNull;

  Future<void> _confirmBatch(
    List<LibraryScrapeRow> rows, {
    required bool retry,
  }) async {
    final language = Localizations.localeOf(context).languageCode;
    var selected = _scope == _ResultScope.unchecked
        ? _uncheckedStage
        : _stage ?? LibraryScrapeStage.detail;
    final frozen = rows.map((row) => row.entry.id).toList(growable: false);
    final retryItems = [
      for (final row in rows)
        if (_retryStage(row) case final stage?)
          (id: row.entry.id, stage: stage),
    ];
    List<({String id, LibraryScrapeStage stage})> items() => retry
        ? retryItems
        : [
            for (final id in frozen)
              if (store.canCheckScrape(id, selected)) (id: id, stage: selected),
          ];
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final count = items().length;
          return AlertDialog(
            title: Text(retry ? 'Retry visible issues' : 'Check puzzles'),
            scrollable: true,
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$count eligible puzzle IDs.'),
                if (!retry)
                  for (final stage in LibraryScrapeStage.values)
                    ChoiceChip(
                      label: Text(
                        stage == LibraryScrapeStage.detail
                            ? 'Check setter pages'
                            : 'Test and save offline',
                      ),
                      selected: stage == selected,
                      onSelected: (_) => update(() => selected = stage),
                    ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: count == 0
                    ? null
                    : () => Navigator.pop(context, true),
                child: const Text('Start checks'),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || approved != true || _batch != null) return;
    setState(() {
      _batch = items();
      _batchCursor = 0;
      _paused = false;
    });
    unawaited(_runBatch(language));
  }

  Future<void> _runBatch(String language) async {
    final batch = _batch;
    if (batch == null || _running || _paused) return;
    setState(() => _running = true);
    try {
      while (mounted && !_paused && _batchCursor < batch.length) {
        final step = batch[_batchCursor];
        await store.checkScrape(step.id, step.stage, language: language);
        if (!mounted) return;
        setState(() => _batchCursor++);
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Widget _progress(BuildContext context, int total) {
    final finished = _batchCursor >= total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: total == 0 ? 1 : _batchCursor / total,
          semanticsLabel: 'Puzzle checks',
        ),
        Text(
          '$_batchCursor of $total checked · ${total - _batchCursor} remaining',
        ),
        Wrap(
          spacing: 8,
          children: [
            if (!finished)
              TextButton(
                onPressed: _paused && _running
                    ? null
                    : () {
                        setState(() => _paused = !_paused);
                        if (!_paused) {
                          unawaited(
                            _runBatch(
                              Localizations.localeOf(context).languageCode,
                            ),
                          );
                        }
                      },
                child: Text(
                  _paused ? 'Resume checks' : 'Pause after current check',
                ),
              ),
            if (finished || (_paused && !_running))
              TextButton(
                onPressed: () => setState(() => _batch = null),
                child: Text(finished ? 'Done' : 'Clear batch'),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _filters() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Result filters',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (_scope == _ResultScope.unchecked)
                  _Filter<LibraryScrapeStage>(
                    label: 'Unchecked stage',
                    value: _uncheckedStage,
                    values: LibraryScrapeStage.values,
                    name: (value) => value.label,
                    changed: (value) => update(
                      () => setState(() {
                        if (value != null) _uncheckedStage = value;
                      }),
                    ),
                  )
                else
                  _Filter<LibraryScrapeStage>(
                    label: 'Stage',
                    value: _stage,
                    values: LibraryScrapeStage.values,
                    name: (value) => value.label,
                    any: true,
                    changed: (value) =>
                        update(() => setState(() => _stage = value)),
                  ),
                if (_scope != _ResultScope.unchecked)
                  _Filter<LibraryScrapeReason>(
                    label: 'Reason',
                    value: _reason,
                    values: LibraryScrapeReason.values,
                    name: (value) => value.label,
                    any: true,
                    changed: (value) =>
                        update(() => setState(() => _reason = value)),
                  ),
                _Filter<LibraryOfflineStatus>(
                  label: 'Available offline',
                  value: _offline,
                  values: LibraryOfflineStatus.values,
                  name: (value) => value.label,
                  any: true,
                  changed: (value) =>
                      update(() => setState(() => _offline = value)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _featured,
                  title: const Text('Featured on CtC'),
                  onChanged: (value) =>
                      update(() => setState(() => _featured = value)),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Filter<T> extends StatelessWidget {
  const _Filter({
    required this.label,
    required this.value,
    required this.values,
    required this.name,
    required this.changed,
    this.any = false,
  });

  final String label;
  final T? value;
  final List<T> values;
  final String Function(T) name;
  final ValueChanged<T?> changed;
  final bool any;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: DropdownButtonFormField<T>(
      decoration: InputDecoration(labelText: label),
      initialValue: value,
      isExpanded: true,
      menuMaxHeight: 400,
      items: [
        if (any) const DropdownMenuItem(value: null, child: Text('Any')),
        for (final item in values)
          DropdownMenuItem(value: item, child: Text(name(item), maxLines: 2)),
      ],
      onChanged: changed,
    ),
  );
}

class _CatalogIssue extends StatelessWidget {
  const _CatalogIssue({required this.store, required this.issue});
  final LibraryStore store;
  final String issue;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Catalog sync issue · $issue'),
          if (store.catalogFailedAt case final time?)
            Text(_date(context, time)),
          TextButton(
            onPressed: store.syncing
                ? null
                : () => unawaited(
                    store.synchronize(
                      refresh: true,
                      language: Localizations.localeOf(context).languageCode,
                    ),
                  ),
            child: const Text('Retry catalog sync'),
          ),
        ],
      ),
    ),
  );
}

class _ScrapeDetails extends StatefulWidget {
  const _ScrapeDetails({
    required this.store,
    required this.id,
    required this.openPuzzle,
  });

  final LibraryStore store;
  final String id;
  final LibraryOpenPuzzle openPuzzle;

  @override
  State<_ScrapeDetails> createState() => _ScrapeDetailsState();
}

class _ScrapeDetailsState extends State<_ScrapeDetails> {
  final _checking = <LibraryScrapeStage>{};

  Future<void> _retry(LibraryScrapeStage stage) async {
    if (!_checking.add(stage)) return;
    setState(() {});
    try {
      await widget.store.checkScrape(
        widget.id,
        stage,
        language: Localizations.localeOf(context).languageCode,
      );
    } finally {
      if (mounted) setState(() => _checking.remove(stage));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final row = widget.store.scrapeRow(widget.id)!;
      return Scaffold(
        appBar: AppBar(title: const Text('Puzzle check details')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                row.entry.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              Text('${row.entry.author} · ${row.entry.id}'),
              Text('Available offline · ${row.offline.label}'),
              if (row.job?.state case LibraryJobState.downloading)
                const Text('Offline download in progress'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => _copy(context, row.report),
                    child: const Text('Copy issue'),
                  ),
                  OutlinedButton(
                    onPressed: () => LibraryEventLogView.show(
                      context,
                      widget.store,
                      puzzleId: widget.id,
                      puzzleTitle: row.entry.title,
                    ),
                    child: const Text('Puzzle event log'),
                  ),
                  if (row.offline != LibraryOfflineStatus.none)
                    TextButton(
                      onPressed: () => widget.openPuzzle(context, widget.id),
                      child: Text(switch (row.offline) {
                        LibraryOfflineStatus.native => 'Open saved puzzle',
                        LibraryOfflineStatus.editions =>
                          'Choose a saved edition',
                        LibraryOfflineStatus.worksheet =>
                          'Open saved worksheet',
                        _ => 'Open saved reference',
                      }),
                    ),
                ],
              ),
              for (final stage in LibraryScrapeStage.values)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        stage.label,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (row.result(stage) case final result?) ...[
                        Text(result.label),
                        Text(
                          'Last checked · ${_date(context, result.checkedAt)}',
                        ),
                        if (result.lastSuccess case final time?)
                          Text('Last success · ${_date(context, time)}'),
                        if (result.recoveredAt case final time?)
                          Text('Recovered locally · ${_date(context, time)}'),
                        Text(
                          [
                            result.locale,
                            if (result.revision.isNotEmpty)
                              'Edition ${result.revision}',
                            'Discovery ${result.discoveryVersion}, importer ${result.importerVersion}',
                          ].join(' · '),
                        ),
                        if (result.route case final route?)
                          SelectableText(route),
                        if (result.retryAt case final time?)
                          Text('Retry after ${_date(context, time)}'),
                        if (widget.store.staleScrape(widget.id, result))
                          const Text(
                            'Stale check for an earlier edition or parser',
                          ),
                      ] else
                        const Text('No recorded result'),
                      TextButton(
                        onPressed:
                            _checking.contains(stage) ||
                                !widget.store.canCheckScrape(widget.id, stage)
                            ? null
                            : () => unawaited(_retry(stage)),
                        child: Text(
                          _checking.contains(stage)
                              ? 'Checking…'
                              : row.result(stage) == null
                              ? 'Check this stage'
                              : 'Retry this stage',
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

String _date(BuildContext context, DateTime time) {
  final material = MaterialLocalizations.of(context);
  final local = time.toLocal();
  return '${material.formatShortDate(local)} ${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}

Future<void> _copy(BuildContext context, String text) async {
  String message;
  try {
    await Clipboard.setData(ClipboardData(text: text));
    message = 'Scrape results copied.';
  } on PlatformException {
    message = 'Could not copy scrape results.';
  }
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
