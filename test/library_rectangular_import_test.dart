import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodukromental/library_import.dart';
import 'package:sodukromental/library_models.dart';
import 'package:sodukromental/library_player.dart';
import 'package:sodukromental/library_player_controller.dart';
import 'package:sodukromental/library_scrape_results.dart';
import 'package:sodukromental/library_source.dart';
import 'package:sodukromental/library_store.dart';

void main() {
  final fixtures = [
    (
      id: '000W90',
      title: 'Killiar',
      author: 'ICHTUES',
      share: 'tkgia3mykb',
      width: 12,
      height: 9,
      rule: 'LIAR CELLS',
      text: 'Value',
    ),
    (
      id: '000W8Y',
      title: 'Word Search',
      author: 'Samuel Pratt',
      share: 's2svvwej6o',
      width: 9,
      height: 12,
      rule: 'Letter Sudoku',
      text: 'ANTEATER',
    ),
    (
      id: '000W8T',
      title: 'ɹɹ∀',
      author: 'Calvinball and Oddlyeven',
      share: '7r9bvzityv',
      width: 10,
      height: 9,
      rule: 'Halvers/Negators',
      text: 'Notes',
    ),
  ];
  for (final fixture in fixtures) {
    test('${fixture.title} retains the complete authored canvas', () async {
      final bytes = File('test/fixtures/${fixture.id}.scl').readAsBytesSync();
      final requested = <Uri>[];
      final download = await LibraryImport.read(
        LibraryEntry(
          id: fixture.id,
          title: fixture.title,
          author: fixture.author,
          content: 'https://sudokupad.app/${fixture.share}',
        ),
        (uri) async {
          requested.add(uri);
          expect(uri.path, '/api/puzzle/${fixture.share}');
          return LibraryResponse(200, bytes);
        },
      );
      expect(requested, hasLength(1));
      expect(download?.availability, LibraryAvailability.play);
      expect(download?.entry.rules, contains(fixture.rule));
      expect(download?.manual, isTrue);
      expect(download?.finalCheck, isFalse);
      expect(download?.provenance['sourcePayload'], utf8.decode(bytes).trim());

      final encoded = jsonEncode(download!.toJson());
      final offline = LibraryDownload.fromJson(
        (jsonDecode(encoded) as Map).cast<String, dynamic>(),
      );
      final puzzle = offline.nativeDefinition!;
      expect((puzzle.width, puzzle.height), (fixture.width, fixture.height));
      expect(puzzle.regions.whereType<int>().toSet(), hasLength(9));
      expect(puzzle.playable, {
        for (var row = 0; row < 9; row++)
          for (var col = 0; col < 9; col++) row * puzzle.width + col,
      });
      expect(puzzle.symbols, hasLength(9));
      expect(
        puzzle.layers.any((layer) => layer['text'] == fixture.text),
        isTrue,
      );
      if (fixture.id == '000W8Y') {
        expect(puzzle.symbols, 'ACEIMNORT'.split(''));
        expect(puzzle.givens[7 * 9 + 4], 'O');
        expect(puzzle.givens[7 * 9 + 5], 'C');
        expect(puzzle.givens[8 * 9 + 4], 'N');
        expect(puzzle.givens[8 * 9 + 5], 'E');
        expect(
          puzzle.layers.any((layer) => layer['text'] == 'RACCOON'),
          isTrue,
        );
        expect(puzzle.solution, isEmpty);
      }

      final controller = LibraryPlayerController(puzzle: offline);
      addTearDown(controller.dispose);
      final outside = fixture.width > 9 ? 9 : 9 * puzzle.width;
      expect(controller.editable(outside), isFalse);
      controller.select(0);
      controller.apply(puzzle.symbols.first);
      expect(controller.displayedValue(0), puzzle.symbols.first);
      final restored = LibraryPlayerController(
        puzzle: offline,
        save: controller.snapshot(),
      );
      addTearDown(restored.dispose);
      expect(restored.displayedValue(0), puzzle.symbols.first);
      expect(restored.check().solved, isFalse);
      expect(requested, hasLength(1));
    });
  }
  testWidgets('Word Search upgrades a v2 Library and opens locally', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const entry = LibraryEntry(
      id: '000W8Y',
      title: 'Word Search',
      author: 'Samuel Pratt',
      revision: 'word-search-edition',
    );
    final payload = File('test/fixtures/000W8Y.scl').readAsStringSync().trim();
    final databaseFolder = Directory.systemTemp.createTempSync(
      'word-search-legacy',
    );
    addTearDown(() => databaseFolder.deleteSync(recursive: true));
    final database = File('${databaseFolder.path}/library.sqlite');
    final requests = <Uri>[];
    final legacy = LibraryDownload(
      entry,
      diagram: 'retained-reference-image',
      provenance: {'sourcePayload': payload, 'resolverVersion': 4},
    );
    final store = (await tester.runAsync(
      () => LibraryStore.open(
        executor: NativeDatabase(
          database,
          setup: (db) {
            for (final table in [
              'catalog',
              'downloads',
              'progress',
              'jobs',
              'preferences',
            ]) {
              db.execute(
                'CREATE TABLE $table (id TEXT PRIMARY KEY, body TEXT NOT NULL)',
              );
            }
            db.execute(
              'CREATE TABLE library_events (sequence INTEGER PRIMARY KEY, '
              'time TEXT NOT NULL, puzzle TEXT NOT NULL, stage TEXT NOT NULL, '
              'message TEXT NOT NULL, location TEXT)',
            );
            db.execute('INSERT INTO downloads VALUES (?, ?)', [
              entry.id,
              jsonEncode(legacy.toJson()),
            ]);
            db.execute('PRAGMA user_version=2');
          },
        ),
        records: const [entry],
        includeAuthored: false,
        fetch: (uri) async {
          requests.add(uri);
          throw const LibraryRequestFailure('Offline', retry: false);
        },
      ),
    ))!;
    addTearDown(store.close);
    final puzzle = store.download(entry.id)!;
    expect(puzzle.availability, LibraryAvailability.play);
    expect(puzzle.diagram, legacy.diagram);
    expect(puzzle.entry.revision, entry.revision);
    expect(
      store.scrapeResult(entry.id, LibraryScrapeStage.download)?.reason,
      LibraryScrapeReason.recovered,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: LibraryPlayer(store: store, puzzle: puzzle),
      ),
    );
    expect(find.byKey(const ValueKey('cell-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('cell-67')), findsOneWidget);
    expect(find.byKey(const ValueKey('cell-81')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('cell-0')));
    expect(find.byKey(const ValueKey('library-key-A')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('cell-0')),
        matching: find.text('A'),
      ),
      findsOneWidget,
    );
    final rules = find.widgetWithText(TextButton, 'Rules');
    await tester.ensureVisible(rules);
    await tester.tap(rules);
    await tester.pumpAndSettle();
    expect(find.textContaining('ANTEATER, CAIMAN, CAT'), findsOneWidget);
    expect(requests, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
