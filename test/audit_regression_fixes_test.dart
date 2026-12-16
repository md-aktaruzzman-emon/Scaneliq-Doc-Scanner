import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scaneliq/core/models/document_models.dart';
import 'package:scaneliq/core/services/scan_preferences_service.dart';
import 'package:scaneliq/core/storage/app_storage_service.dart';
import 'package:scaneliq/core/theme/app_theme.dart';
import 'package:scaneliq/features/documents/data/app_database_service.dart';
import 'package:scaneliq/features/editor/presentation/edit_page_screen.dart';
import 'package:scaneliq/features/ocr/data/ocr_service.dart';
import 'package:scaneliq/features/pdf/data/pdf_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

Future<Database> _openProductionSchemaInMemoryDb() async {
  return databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: 6,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON;');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE folders (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            parent_id TEXT,
            created_at INTEGER NOT NULL,
            modified_at INTEGER NOT NULL,
            FOREIGN KEY (parent_id) REFERENCES folders (id) ON DELETE CASCADE
          )
        ''');
        await db.execute('''
          CREATE TABLE documents (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            modified_at INTEGER NOT NULL,
            page_count INTEGER NOT NULL DEFAULT 0,
            is_favorite INTEGER NOT NULL DEFAULT 0,
            is_draft INTEGER NOT NULL DEFAULT 0,
            export_path TEXT,
            folder_id TEXT,
            deleted_at INTEGER,
            FOREIGN KEY (folder_id) REFERENCES folders (id) ON DELETE SET NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE pages (
            id TEXT PRIMARY KEY,
            document_id TEXT NOT NULL,
            page_order INTEGER NOT NULL,
            original_path TEXT NOT NULL,
            processed_path TEXT,
            edit_recipe_json TEXT NOT NULL,
            width INTEGER,
            height INTEGER,
            FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE
          )
        ''');
        await db.execute('''
          CREATE TABLE document_ocr (
            document_id TEXT PRIMARY KEY,
            full_text TEXT NOT NULL,
            FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE
          )
        ''');
        await db.execute('''
          CREATE TABLE tags (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL UNIQUE,
            color INTEGER NOT NULL,
            created_at INTEGER NOT NULL,
            modified_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE document_tags (
            document_id TEXT NOT NULL,
            tag_id TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            PRIMARY KEY (document_id, tag_id),
            FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE,
            FOREIGN KEY (tag_id) REFERENCES tags (id) ON DELETE CASCADE
          )
        ''');
        await db.execute('''
          CREATE TABLE document_bookmarks (
            id TEXT PRIMARY KEY,
            document_id TEXT NOT NULL,
            page_number INTEGER NOT NULL,
            title TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE
          )
        ''');
      },
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('Audit Regression Fixes — Bug 1: SQLite ON DELETE CASCADE preservation', () {
    late Database db;
    late Directory tempDir;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('scaneliq_audit_bug1_');
      await AppStorageService.instance.init(tempDir);
      db = await _openProductionSchemaInMemoryDb();
      AppDatabaseService.instance.setDatabaseForTesting(db);
    });

    tearDown(() async {
      await db.close();
      AppDatabaseService.instance.setDatabaseForTesting(null);
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test(
      'saveDocument updates existing document without cascade-deleting pages, tags, OCR, or bookmarks',
      () async {
        final now = DateTime(2026, 12, 16);
        final doc = ScannedDocument(
          id: 'doc_cascade_guard',
          title: 'Original Contract',
          createdAt: now,
          modifiedAt: now,
          pageCount: 2,
        );
        final pages = [
          DocumentPage(
            id: 'pg_1',
            documentId: doc.id,
            pageOrder: 0,
            originalPath: '${tempDir.path}/p1.jpg',
          ),
          DocumentPage(
            id: 'pg_2',
            documentId: doc.id,
            pageOrder: 1,
            originalPath: '${tempDir.path}/p2.jpg',
          ),
        ];

        await AppDatabaseService.instance.saveDocumentWithPages(doc, pages);
        final tag = await AppDatabaseService.instance.createTag(
          'Legal',
          0xFF2563EB,
        );
        await AppDatabaseService.instance.setDocumentTags(doc.id, [tag.id]);
        await AppDatabaseService.instance.saveDocumentOcr(
          doc.id,
          'Signed agreement text for full-text search',
        );
        await AppDatabaseService.instance.addBookmark(
          documentId: doc.id,
          pageNumber: 2,
          title: 'Signature Page',
        );

        // Update metadata via saveDocument (previously triggered INSERT OR REPLACE cascade wipe)
        await AppDatabaseService.instance.saveDocument(
          doc.copyWith(
            title: 'Updated Contract',
            exportPath: '${tempDir.path}/contract.pdf',
            isFavorite: true,
          ),
        );

        final reloaded = await AppDatabaseService.instance.getDocument(doc.id);
        final ocr = await AppDatabaseService.instance.getDocumentOcr(doc.id);
        final tags = await AppDatabaseService.instance.getDocumentTags(
          doc.id,
        );
        final bookmarks = await AppDatabaseService.instance.getBookmarks(
          doc.id,
        );

        expect(reloaded, isNotNull);
        expect(reloaded!.title, equals('Updated Contract'));
        expect(reloaded.isFavorite, isTrue);
        expect(reloaded.pages.length, equals(2));
        expect(reloaded.pages.map((p) => p.id), equals(['pg_1', 'pg_2']));
        expect(ocr, contains('Signed agreement text'));
        expect(tags.map((t) => t.name), equals(['Legal']));
        expect(bookmarks.length, equals(1));
        expect(bookmarks.first.title, equals('Signature Page'));
      },
    );

    test(
      'saveDocumentWithPages updates pages without cascade-deleting tags, OCR, or bookmarks',
      () async {
        final now = DateTime(2026, 12, 16);
        final doc = ScannedDocument(
          id: 'doc_pages_guard',
          title: 'Tax Return',
          createdAt: now,
          modifiedAt: now,
          pageCount: 1,
        );
        final initialPages = [
          DocumentPage(
            id: 'tax_p1',
            documentId: doc.id,
            pageOrder: 0,
            originalPath: '${tempDir.path}/tax1.jpg',
          ),
        ];

        await AppDatabaseService.instance.saveDocumentWithPages(
          doc,
          initialPages,
        );
        final tag = await AppDatabaseService.instance.createTag(
          'Finance',
          0xFF16A34A,
        );
        await AppDatabaseService.instance.setDocumentTags(doc.id, [tag.id]);
        await AppDatabaseService.instance.saveDocumentOcr(
          doc.id,
          'Annual income statement 2026',
        );
        await AppDatabaseService.instance.addBookmark(
          documentId: doc.id,
          pageNumber: 1,
          title: 'Summary',
        );

        // Re-save with edited & appended page
        final updatedPages = [
          initialPages.first.copyWith(
            editRecipe: const EditRecipe(filter: PageFilter.blackAndWhite),
          ),
          DocumentPage(
            id: 'tax_p2',
            documentId: doc.id,
            pageOrder: 1,
            originalPath: '${tempDir.path}/tax2.jpg',
          ),
        ];
        await AppDatabaseService.instance.saveDocumentWithPages(
          doc.copyWith(pageCount: 2),
          updatedPages,
        );

        final reloaded = await AppDatabaseService.instance.getDocument(doc.id);
        final ocr = await AppDatabaseService.instance.getDocumentOcr(doc.id);
        final tags = await AppDatabaseService.instance.getDocumentTags(
          doc.id,
        );
        final bookmarks = await AppDatabaseService.instance.getBookmarks(
          doc.id,
        );

        expect(reloaded!.pages.length, equals(2));
        expect(
          reloaded.pages[0].editRecipe.filter,
          equals(PageFilter.blackAndWhite),
        );
        expect(ocr, equals('Annual income statement 2026'));
        expect(tags.map((t) => t.name), equals(['Finance']));
        expect(bookmarks.length, equals(1));
      },
    );

    test(
      'createTag with duplicate name updates in place without wiping document_tags',
      () async {
        final now = DateTime(2026, 12, 16);
        final doc = ScannedDocument(
          id: 'doc_tag_guard',
          title: 'Receipt',
          createdAt: now,
          modifiedAt: now,
          pageCount: 0,
        );
        await AppDatabaseService.instance.saveDocument(doc);
        final originalTag = await AppDatabaseService.instance.createTag(
          'Receipts',
          0xFF2563EB,
        );
        await AppDatabaseService.instance.setDocumentTags(
          doc.id,
          [originalTag.id],
        );

        final updatedTag = await AppDatabaseService.instance.createTag(
          'Receipts',
          0xFF7C3AED,
        );
        final docTags = await AppDatabaseService.instance.getDocumentTags(
          doc.id,
        );

        expect(updatedTag.id, equals(originalTag.id));
        expect(updatedTag.colorValue, equals(0xFF7C3AED));
        expect(docTags.length, equals(1));
        expect(docTags.first.id, equals(originalTag.id));
      },
    );
  });

  group('Audit Regression Fixes — Bug 2: Bangla OCR & Resized PDF Box Scaling', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('scaneliq_audit_bug2_');
      await AppStorageService.instance.init(tempDir);
    });

    tearDown(() async {
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test(
      'normalizeBanglaNumerals removes stray whitespace before punctuation without injecting literal \$1',
      () {
        final result = OcrService.normalizeBanglaNumerals(
          'Total : ৫০০ , Tax ; ৫০ ।\r\nতারিখ : ১২/০৫/২০২৬ , নোট : বাংলা',
          convertBanglaDigitsToAscii: true,
        );

        expect(result, isNot(contains(r'$1')));
        expect(result, equals('Total: 500, Tax; 50।\nতারিখ: 12/05/2026, নোট: বাংলা'));
      },
    );

    test(
      'mapOcrBoxToPdfPage scales coordinates using pre-resize source dimensions',
      () {
        // Original capture 3000x4000 downscaled to 1753x2338 inside A4 (595.28x841.89)
        const double pageW = 595.28;
        const double pageH = 841.89;
        const double imgAspect = 3000 / 4000;
        const double renderedW = pageW;
        const double renderedH = pageW / imgAspect;
        const double dx = 0.0;
        const double dy = (pageH - renderedH) / 2.0;

        // Box located at 75% across width and 80% down height in original 3000x4000 space
        const box = OcrBoundingBox(
          text: 'Bottom Right Label',
          left: 2250,
          top: 3200,
          width: 450,
          height: 120,
        );

        final mapped = PdfService.mapOcrBoxToPdfPage(
          box: box,
          sourceWidth: 3000,
          sourceHeight: 4000,
          dx: dx,
          dy: dy,
          renderedWidth: renderedW,
          renderedHeight: renderedH,
          pageWidth: pageW,
          pageHeight: pageH,
        );

        // Previously: 2250 / 1753 = 1.28 -> clamped to right edge pageW!
        // Fixed: 2250 / 3000 = 0.75 * renderedW
        expect(mapped.left, closeTo(dx + 0.75 * renderedW, 0.01));
        expect(mapped.top, closeTo(dy + 0.80 * renderedH, 0.01));
        expect(mapped.width, closeTo(0.15 * renderedW, 0.01));
        expect(mapped.height, closeTo(0.03 * renderedH, 0.01));
        expect(mapped.left, lessThan(pageW - 50));
      },
    );

    test(
      'PdfService.generatePdf preserves searchable text on high-res images exceeding maxEdgePx',
      () async {
        // 2400x3200 exceeds Compact preset maxEdgePx (1754)
        final bigImg = img.Image(width: 2400, height: 3200);
        img.fill(bigImg, color: img.ColorRgb8(255, 255, 255));
        final file = File('${tempDir.path}/highres_scan.jpg');
        await file.writeAsBytes(img.encodeJpg(bigImg, quality: 70));

        final now = DateTime(2026, 12, 16);
        final doc = ScannedDocument(
          id: 'doc_highres_ocr',
          title: 'HighRes OCR Test',
          createdAt: now,
          modifiedAt: now,
          pageCount: 1,
        );
        final page = DocumentPage(
          id: 'hr_p1',
          documentId: doc.id,
          pageOrder: 0,
          originalPath: file.path,
        );

        final pdfFile = await PdfService.generatePdf(
          document: doc,
          pages: [page],
          qualityPreset: PdfQualityPreset.compact150,
          ocrBoxesByPage: {
            0: const [
              OcrBoundingBox(
                text: 'HighResInvoice 2026',
                left: 1800,
                top: 2600,
                width: 480,
                height: 100,
              ),
            ],
          },
        );

        expect(pdfFile.existsSync(), isTrue);
        final sfDoc = sf.PdfDocument(inputBytes: await pdfFile.readAsBytes());
        try {
          final extracted = sf.PdfTextExtractor(sfDoc).extractText();
          expect(extracted, contains('HighResInvoice'));
          expect(extracted, contains('2026'));
        } finally {
          sfDoc.dispose();
        }
      },
    );
  });

  group('Audit Regression Fixes — Bug 3: Multi-Page Viewer Edit Persistence', () {
    late Directory tempDir;
    late File page1File;
    late File page2File;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('scaneliq_audit_bug3_');
      final blank = img.Image(width: 200, height: 280);
      img.fill(blank, color: img.ColorRgb8(245, 245, 245));
      final bytes = img.encodeJpg(blank, quality: 80);
      page1File = File('${tempDir.path}/p1.jpg')..writeAsBytesSync(bytes);
      page2File = File('${tempDir.path}/p2.jpg')..writeAsBytesSync(bytes);
    });

    tearDown(() {
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    testWidgets(
      'EditPageScreen awaits onApplyPages and persists edits across multiple pages outside active scanSession',
      (tester) async {
        final pages = [
          DocumentPage(
            id: 'viewer_p1',
            documentId: 'viewer_doc',
            pageOrder: 0,
            originalPath: page1File.path,
            editRecipe: const EditRecipe(filter: PageFilter.original),
          ),
          DocumentPage(
            id: 'viewer_p2',
            documentId: 'viewer_doc',
            pageOrder: 1,
            originalPath: page2File.path,
            editRecipe: const EditRecipe(filter: PageFilter.original),
          ),
        ];

        List<DocumentPage>? persistedPages;
        bool asyncCompletedBeforePop = false;

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (context) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => EditPageScreen(
                            page: pages[0],
                            pages: pages,
                            initialPageIndex: 0,
                            onApply: (_) {},
                            onApplyPages: (updated) async {
                              await Future<void>.delayed(
                                const Duration(milliseconds: 20),
                              );
                              persistedPages = updated;
                              asyncCompletedBeforePop = true;
                            },
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Editor'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Editor'));
        await tester.pumpAndSettle();

        // Apply Grayscale filter on Page 1
        final grayscaleChip = find.text('Grayscale');
        expect(grayscaleChip, findsOneWidget);
        await tester.tap(grayscaleChip);
        await tester.pump();

        // Switch to Page 2 via page switcher strip ("2") and apply Magic Color
        await tester.tap(find.text('2').last);
        await tester.pumpAndSettle();
        final magicChip = find.text('Magic Color');
        expect(magicChip, findsOneWidget);
        await tester.tap(magicChip);
        await tester.pump();

        // Tap Done and verify async onApplyPages completed with BOTH pages edited
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(asyncCompletedBeforePop, isTrue);
        expect(persistedPages, isNotNull);
        expect(persistedPages!.length, equals(2));
        expect(persistedPages![0].id, equals('viewer_p1'));
        expect(persistedPages![0].editRecipe.filter, equals(PageFilter.grayscale));
        expect(persistedPages![1].id, equals('viewer_p2'));
        expect(persistedPages![1].editRecipe.filter, equals(PageFilter.magicColor));
      },
    );
  });
}
