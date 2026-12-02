import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodukromental/library.dart';
import 'package:sodukromental/library_scrape_results.dart';
import 'package:sodukromental/library_source.dart';

const _classic =
    'classic530070000600195000098000060800060003400803001700020006060000280000419005000080079';
const _entries = [
  LibraryEntry(id: '000VJJ', title: 'Native fixture', author: 'Setter A'),
  LibraryEntry(id: '00036W', title: 'Image fixture', author: 'Setter B'),
  LibraryEntry(id: '000ZZ1', title: 'Broken share', author: 'Setter C'),
  LibraryEntry(id: '000ZZ2', title: 'Malformed page', author: 'Setter D'),
  LibraryEntry(id: '000ZZ3', title: 'Waiting refresh', author: 'Setter E'),
  LibraryEntry(id: '000ZZ4', title: 'Unchecked listing', author: 'Setter F'),
];

LibraryResponse _reply(
  String text, {
  int status = 200,
  Map<String, String> headers = const {},
}) => LibraryResponse(
  status,
  Uint8List.fromList(utf8.encode(text)),
  headers: headers,
);

class _Source {
  DateTime now = DateTime.utc(2026, 12, 2);
  var rateLimit = false;
  var repaired = false;
  var failCatalog = false;
  var offline = false;
  var requests = <Uri>[];

  Future<LibraryResponse> fetch(Uri uri) async {
    if (offline) fail('Unexpected offline request');
    requests.add(uri);
    if (uri.path.endsWith('spezial.php') && failCatalog) {
      return _reply('', status: 429, headers: const {'retry-after': '120'});
    }
    if (uri.path.endsWith('zeigen.php')) {
      final id = uri.queryParameters['id'];
      if (id == '000ZZ2') return _reply('<p>Unrecognized page</p>');
      final entry = _entries.firstWhere((e) => e.id == id);
      return _reply('''
<div class="rp_titel"><h2>${entry.title}</h2></div>
<div class="rp_html"><p>Normal Sudoku rules apply.</p>
${const ['00036W', '000ZZ4'].contains(id) ? '' : '<a href="https://sudokupad.app/board-$id">Play puzzle</a>'}
${const ['00036W', '000ZZ1'].contains(id) ? '<img src="https://logic-masters.de/Dateien/fixture.png">' : ''}
</div>
''');
    }
    if (uri.path == '/api/puzzle/board-000ZZ1' && !repaired) {
      return _reply('', status: 404);
    }
    if (uri.path == '/api/puzzle/board-000ZZ3' && rateLimit) {
      return _reply('', status: 429, headers: const {'retry-after': '120'});
    }
    return _reply(uri.path.endsWith('.png') ? 'fixture image' : _classic);
  }

  Future<LibraryStore> store(QueryExecutor executor) => LibraryStore.open(
    executor: executor,
    records: _entries,
    includeAuthored: false,
    now: () => now,
    fetch: fetch,
    decodeImage: (_) async => true,
  );
}

void main() {
  test(
    'counts durable per-stage results, retains worksheets and scopes retry',
    () async {
      final temp = await Directory.systemTemp.createTemp('sodu-scrape');
      addTearDown(() => temp.delete(recursive: true));
      final file = File('${temp.path}/scrapes.sqlite');
      final source = _Source();
      var store = await source.store(NativeDatabase(file));
      for (final id in ['000VJJ', '00036W', '000ZZ1', '000ZZ3']) {
        await store.checkScrape(id, LibraryScrapeStage.download);
      }
      await store.checkScrape('000ZZ2', LibraryScrapeStage.detail);
      source.rateLimit = true;
      await store.checkScrape('000ZZ3', LibraryScrapeStage.download);
      final rows = store.scrapeRows.toList();
      expect(rows, hasLength(6));
      expect(rows.where((row) => row.detail != null), hasLength(5));
      expect(rows.where((row) => row.download != null), hasLength(4));
      expect(rows.where((row) => row.issues.isNotEmpty), hasLength(3));
      expect(
        store.scrapeRow('00036W')!.download!.reason,
        LibraryScrapeReason.worksheet,
      );
      expect(
        store.scrapeRow('000ZZ1')!.offline,
        LibraryOfflineStatus.worksheet,
      );
      expect(store.scrapeRow('000ZZ1')!.issues.single.httpStatus, 404);
      expect(store.scrapeRow('000ZZ3')!.offline, LibraryOfflineStatus.native);
      expect(store.scrapeRow('000ZZ3')!.issues.single.httpStatus, 429);
      expect(
        store.canCheckScrape('000ZZ3', LibraryScrapeStage.download),
        isFalse,
      );

      // Flood the bounded event log with an independent download. The
      // diagnostic cause for the malformed puzzle must survive trace eviction.
      for (var index = 0; index <= LibraryStore.eventLimit; index++) {
        await store.checkScrape('000VJJ', LibraryScrapeStage.download);
        if (store.events().length == LibraryStore.eventLimit &&
            store.events(puzzleId: '000ZZ2').isEmpty) {
          break;
        }
      }
      expect(store.events(), hasLength(LibraryStore.eventLimit));
      expect(store.events(puzzleId: '000ZZ2'), isEmpty);
      expect(
        store.scrapeRow('000ZZ2')!.issues.single.reason,
        LibraryScrapeReason.layout,
      );

      await store.close();
      source.offline = true;
      store = await source.store(NativeDatabase(file));
      expect(
        store.scrapeRows
            .where((row) => row.issues.isNotEmpty)
            .map((row) => row.report),
        unorderedEquals(
          rows.where((row) => row.issues.isNotEmpty).map((row) => row.report),
        ),
      );
      final requests = source.requests.length;
      await store.retryDownload('000ZZ3');
      expect(source.requests.length, requests);
      expect(store.automatic, isFalse);

      source.offline = false;
      source.repaired = true;
      final revision = store.download('000ZZ1')!.entry.revision;
      await store.saveDiagramSheet('000ZZ1', revision, {'sampleMark': '5'});
      await Future.wait([
        store.checkScrape('000ZZ1', LibraryScrapeStage.download),
        store.checkScrape('000ZZ1', LibraryScrapeStage.download),
      ]);
      expect(
        source.requests
            .skip(requests)
            .where((uri) => uri.path == '/api/puzzle/board-000ZZ1'),
        hasLength(1),
      );
      expect(store.scrapeRow('000ZZ1')!.offline, LibraryOfflineStatus.native);
      expect(store.scrapeRow('000ZZ1')!.issues, isEmpty);
      expect(store.getDiagramSheet('000ZZ1', revision), {'sampleMark': '5'});
      await store.checkScrape('000ZZ4', LibraryScrapeStage.detail);
      expect(store.scrapeRows.where((row) => row.detail != null), hasLength(6));
      expect(
        store.scrapeRows.where((row) => row.download != null),
        hasLength(4),
      );
      expect(
        store.scrapeRows.where((row) => row.issues.isNotEmpty),
        hasLength(2),
      );
      expect(store.automatic, isFalse);
      await store.close();
    },
  );

  test('catalog-only failure stays separate from per-puzzle counts', () async {
    final source = _Source()..failCatalog = true;
    final store = await source.store(NativeDatabase.memory());
    addTearDown(store.close);
    await store.synchronize();
    expect(store.catalogIssue, 'Source asked to wait');
    expect(store.catalogFailedAt, source.now);
    expect(store.scrapeRows.where((row) => row.issues.isNotEmpty), isEmpty);
  });

  test(
    'equally credible authored links keep two edition-specific saves',
    () async {
      const listing = LibraryEntry(
        id: '000ABC',
        title: 'Two editions',
        author: 'Test Setter',
      );
      final temp = await Directory.systemTemp.createTemp(
        'library-edition-fork',
      );
      addTearDown(() => temp.delete(recursive: true));
      final file = File('${temp.path}/store.sqlite');
      final requested = <String>[];
      Future<LibraryResponse> fetch(Uri url) async {
        requested.add(url.path);
        return switch (url.path) {
          '/Raetselportal/Raetsel/zeigen.php' => _reply('''
<div class="rp_titel"><h2>Two editions</h2><span class="rp_eingestellt">Published on 24. November 2026, 11:24 by <a>Test Setter</a></span></div>
<div class="rp_html"><p>Normal Sudoku rules apply.</p>
<a href="https://sudokupad.app/regular">Play original edition</a>
<a href="https://sudokupad.app/extra">Play extra-clue edition</a>
</div>
'''),
          '/api/puzzle/regular' => _reply(_classic),
          '/api/puzzle/extra' => _reply(
            _classic.replaceFirst('530070000', '530078000'),
          ),
          _ => fail('Unrecognized request: $url'),
        };
      }

      var store = await LibraryStore.open(
        executor: NativeDatabase(file),
        records: const [listing],
        includeAuthored: false,
        fetch: fetch,
      );
      await store.checkScrape(listing.id, LibraryScrapeStage.download);
      final options = store.editionChoices(listing.id);
      expect(options, hasLength(2));
      expect(requested.where((path) => path.startsWith('/api/')), [
        '/api/puzzle/regular',
        '/api/puzzle/extra',
      ]);
      final first = options[0];
      final second = options[1];
      expect(first.entry.revision, isNot(second.entry.revision));
      expect(
        first.provenance['sourceEditionLabel'],
        '1 · Play original edition',
      );
      expect(
        second.provenance['sourceEditionLabel'],
        '2 · Play extra-clue edition',
      );
      expect(store.saved(listing.id), isFalse);
      expect(store.browse(onlySaved: true).map((item) => item.id), [
        listing.id,
      ]);
      expect(
        store.scrapeRow(listing.id)!.issues.single.reason,
        LibraryScrapeReason.editionChoice,
      );
      await store.close();

      store = await LibraryStore.open(
        executor: NativeDatabase(file),
        records: const [listing],
        includeAuthored: false,
        fetch: (url) async =>
            fail('Unexpected request for an offline edition: $url'),
      );
      addTearDown(store.close);
      await store.selectEdition(
        listing.id,
        first.provenance['fingerprint'] as String,
      );
      await store.save(
        listing.id,
        first.entry.revision,
        LibrarySave(
          [
            LibraryPosition(first.board!.givens, {
              2: {4},
            }),
          ],
          0,
          DateTime.utc(2026, 12, 2),
          LibraryProgress.started,
        ),
      );
      await store.selectEdition(
        listing.id,
        second.provenance['fingerprint'] as String,
      );
      expect(store.download(listing.id)!.entry.revision, second.entry.revision);
      expect(store.getSave(listing.id, second.entry.revision), isNull);
      expect(store.scrapeRow(listing.id)!.issues, isEmpty);
      await store.selectEdition(
        listing.id,
        first.provenance['fingerprint'] as String,
      );
      expect(
        store.getSave(listing.id, first.entry.revision)!.progress,
        LibraryProgress.started,
      );
      expect(store.editionChoices(listing.id), hasLength(2));
    },
  );

  testWidgets(
    'overview can search and copy a reason and saved worksheet at 320 dp',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 820);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final source = _Source();
      final store = (await tester.runAsync(() async {
        final store = await source.store(NativeDatabase.memory());
        await store.checkScrape('000ZZ1', LibraryScrapeStage.download);
        return store;
      }))!;
      addTearDown(store.close);
      source.offline = true;
      final copies = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copies.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: LibraryScreen(store: store, startSync: false),
        ),
      );
      await tester.tap(find.text('Scrape results'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '000ZZ1');
      await tester.pumpAndSettle();
      tester.testTextInput.hide();
      final scroll = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Copy visible issues').hitTestable(),
        200,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy visible issues').hitTestable());
      await tester.pumpAndSettle();
      expect(copies.single, contains('000ZZ1'));
      expect(copies.single, contains('Player link failed · HTTP 404'));
      expect(copies.single, contains('Worksheet available'));
      final issue = find.text('Broken share');
      await tester.scrollUntilVisible(issue, 200, scrollable: scroll);
      await tester.tap(issue);
      await tester.pumpAndSettle();
      expect(find.text('Puzzle check details'), findsOneWidget);
      expect(
        find.text('Available offline · Worksheet available'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
