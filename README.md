<p align="center">
  <img src="assets/branding/scaneliq_logo_master.png" alt="Scaneliq Official Logo" width="120" />
</p>

<h1 align="center">Scaneliq — Offline-First Android Document Scanner &amp; PDF Studio</h1>

<p align="center">
  <a href="https://github.com/md-aktaruzzman-emon/Scaneliq-Doc-Scanner/actions/workflows/ci.yml"><img src="https://github.com/md-aktaruzzman-emon/Scaneliq-Doc-Scanner/actions/workflows/ci.yml/badge.svg" alt="Flutter CI" /></a>
  <strong>Package ID:</strong> <code>com.scaneliq.scaneliq</code> &bull;
  <strong>Version:</strong> <code>2.67.0+26700</code> &bull;
  <strong>Status:</strong> Active Development (Reliability Hardening)
</p>

---

## Overview

**Scaneliq** is an offline-first Android document scanner, bilingual OCR (**Bengali / বাংলা + English**), and local PDF utility built with Flutter/Dart, Riverpod, GoRouter, SQLite FTS5, Syncfusion PDF, PDFium (`pdfrx`), Google ML Kit, and an Android Kotlin bridge to `tesseract4android`.

- **Local-First Architecture:** Document storage, image filtering, PDF generation, SQLite FTS5 search, and encrypted archive serialization run on-device without mandatory user accounts (`allowBackup="false"`, `usesCleartextTraffic="false"`).
- **Transparent Engineering Status:** Scaneliq is an undergraduate software engineering project currently undergoing systematic stabilization based on its full 74-file static audit in [`docs/SCANELIQ_FULL_SOURCE_CODE_INVESTIGATION_REPORT.md`](docs/SCANELIQ_FULL_SOURCE_CODE_INVESTIGATION_REPORT.md). It is **not** a finished Play Store production release yet.

---

## Current Implementation Status

### Implemented & Verified by Automated Tests
- **Local Vault & Full-Text Search:** SQLite v6 schema with `PRAGMA foreign_keys = ON`, FTS5 (`unicode61`) search snippets, nested folders, tags, 30-day Trash soft-delete, and duplicate-safe document copying.
- **Non-Destructive Image Pipeline:** Immutable `originals/` preservation with JSON `EditRecipe` state, pure-Dart filters (`Auto Enhance`, `Magic Color`, `Grayscale`, `B&W` Otsu/Sauvola, `Whiteboard`, `Lighten`, `Darken`), brightness/contrast/sharpness adjustments, and Undo/Redo history.
- **PDF Generation & Tools:** Multi-page A4/Letter PDF compilation (`150 / 200 / 300 DPI`) with bundled `NotoSansBengali-Regular.ttf` UTF-8 text layer, merge, split, AES-256 encryption/unlock, watermarking, page reorganization, and metadata inspection.
- **OCR Post-Processing & Local Utilities:** Bengali/English numeral and punctuation normalization, table CSV/Markdown extraction from OCR bounding boxes, local TextRank summary/Q&A, business-card vCard export, and PBKDF2-100k AppLock PIN hashing + AES-256 encrypted `.scaneliq` ZIP archives.

### Recently Fixed Critical Regressions
The following critical issues documented in [`docs/SCANELIQ_FULL_SOURCE_CODE_INVESTIGATION_REPORT.md`](docs/SCANELIQ_FULL_SOURCE_CODE_INVESTIGATION_REPORT.md) have been resolved with dedicated regression tests in [`test/audit_regression_fixes_test.dart`](test/audit_regression_fixes_test.dart):
1. **SQLite `ON DELETE CASCADE` Data Loss (`BUG-01`):** Replaced `ConflictAlgorithm.replace` (`INSERT OR REPLACE`) with in-place upserts on `documents` (`AppDatabaseService.saveDocument`, `saveDocumentWithPages`, `CloudBackupService.restore`) and `tags` (`createTag`), preventing silent cascade deletion of `pages`, `document_tags`, `document_ocr`, and `document_bookmarks`.
2. **Bangla OCR `"$1"` Corruption & Resized Searchable PDF Scaling (`BUG-02`, `BUG-03`):** Replaced `String.replaceAll(..., r'$1')` with `replaceAllMapped` in `OcrService.normalizeBanglaNumerals`, and preserved pre-resize `sourceWidth`/`sourceHeight` in `PdfService.generatePdf` so invisible OCR text boxes stay aligned when pages exceed `maxEdgePx`.
3. **Scan → Review → Viewer Multi-Page Editing Loop (`BUG-04`, `BUG-05`, partial `BUG-12`):** Populated `finalizedDoc.pages` when transitioning from `ReviewPagesScreen` to `DocumentViewerScreen`, hydrated empty page lists on viewer load, added async `EditPageScreen.onApplyPages` persistence across all edited pages before PDF regeneration, and added a revision `ValueKey` on `PdfViewer.file`.
4. **Date-Sensitive Quota Reset Bug:** Forwarded injected clock `now` through `SubscriptionService.init(now: now)` inside `checkQuota` so daily quota tests and clock-controlled evaluations are deterministic across dates.

### Hardware-Dependent / Not Yet Device-Verified
The following Android native integrations are implemented in code and covered only via mocks/stubs in host tests; they still require end-to-end verification on physical Android devices:
- CameraX live capture, flash/zoom controls, and live ML Kit boundary detection (`ContinuousCameraScreen`).
- Android JNI `tesseract4android:4.9.0` OCR execution (`TesseractOcrEngine.kt`) with bundled `ben.traineddata` and `eng.traineddata`.
- Offline ML Kit translation pack downloads, QR/Barcode live scanning (`mobile_scanner`), biometric unlock (`local_auth`), `FLAG_SECURE` screenshot blocking, and Google Play Billing SKU flows.

### Known Issues & Open Stabilization Work
Several high- and medium-severity defects from [`docs/SCANELIQ_FULL_SOURCE_CODE_INVESTIGATION_REPORT.md`](docs/SCANELIQ_FULL_SOURCE_CODE_INVESTIGATION_REPORT.md) remain open and are tracked for future milestones:
- **Camera & Overlay Geometry (`BUG-06`, `BUG-07`, `BUG-08`):** ID Card 2-in-1 stitching replaces prior session pages; live YUV frame rotation and letterboxed `BoxFit.contain` overlays (`EditorPreviewStage`, `CountCamScreen`, `RasterRedactionScreen`) need coordinate-space alignment.
- **PDF Annotation & Redaction Edge Cases (`BUG-09`, `BUG-11`):** Negative-span line/arrow hit-testing in `PdfAnnotationStudio`, signature bitmap preview rendering, and non-A4 page-size preservation in `flattenAndRedactPdf`.
- **Cloud Sync, Offline Fonts & Receipt Parsing (`BUG-13`, `DT-05`, `F-44`):** Automated scheduled WebDAV backups (`isScheduledBackupDue`) are not yet wired to a background scheduler; multi-device sync V2 omits binary files/OCR; `scaneliq_typography.dart` still uses `google_fonts` runtime loading for Latin UI fonts; integer-only receipt totals need regex handling.
- **Deferred Features:** X.509 PKI digital signatures, handwriting recognition, and document template packs are not implemented.

---

## Project Structure

```text
scaneliq/
├── .github/workflows/ci.yml          # Automated Flutter analyze & test workflow
├── assets/
│   ├── branding/                     # scaneliq_logo_master.png & adaptive foreground
│   ├── fonts/                        # NotoSansBengali-Regular.ttf (UTF-8 searchable PDF)
│   └── tessdata/                     # eng.traineddata, ben.traineddata
├── android/app/src/main/kotlin/com/scaneliq/scaneliq/
│   ├── MainActivity.kt               # FLAG_SECURE + Tesseract OCR platform channels
│   └── TesseractOcrEngine.kt         # tesseract4android 4.9.0 JNI bridge
├── docs/
│   ├── SCANELIQ_FULL_SOURCE_CODE_INVESTIGATION_REPORT.md  # Primary 74-file static audit
│   ├── Scaneliq_Master_Blueprint_Improved.md
│   └── ...                           # Historical planning, phase & remediation reports
├── lib/
│   ├── main.dart                     # Startup wiring (Storage, Preferences, AppLock, PrivacyShield)
│   ├── core/                         # Theme tokens, models, isolate image engine, storage, compliance
│   └── features/
│       ├── documents/                # Home, Library, Trash, Viewer, SQLite v6 FTS5
│       ├── scanner/                  # Camera Studio, ScanSession, Translate, CountCam, QR/Barcode
│       ├── editor/                   # EditPage, ReviewPages, EditHistory, RasterRedaction
│       ├── pdf/                      # PdfService, AdvancedPdfService, Tools, PageOrganizer, Annotations
│       ├── ocr/                      # OcrService (ML Kit + Tesseract JNI + table extractor)
│       ├── intelligence/             # TextRank AI summary, BusinessCardService, ReceiptParserService
│       ├── cloud_sync/               # Encrypted ZIP backup, WebDAV transport, DeviceSync V2
│       ├── security/                 # AppLock (PBKDF2-100k + KeyStore), PrivacyShield (FLAG_SECURE)
│       ├── subscription/             # Local quota tracking & Play Billing adapter
│       └── settings/                 # Tools Hub & Preferences
└── test/                             # 35 automated Dart/Flutter unit, DB, PDF, crypto & widget suites
```

---

## Build & Verification Commands

> **Verified Toolchain:** Flutter `3.47.7` · Dart `3.13.5` · SQLite FFI (`sqflite_common_ffi`)

```bash
# Install packages
flutter pub get

# Static analysis (verified: 0 issues)
flutter analyze --no-pub

# Run full automated test suite (verified: 212/212 passing across 35 suites)
flutter test --no-pub --reporter expanded

# Build Android debug APK (requires Android SDK)
flutter build apk --debug --no-pub
```

---

## Third-Party Licensing & Release Notes

- **Syncfusion PDF Dependency:** This repository uses `syncfusion_flutter_pdf`, which requires either a qualifying **Syncfusion Community License** or a commercial license prior to public binary distribution (`--dart-define=SYNCFUSION_LICENSE_ACK=community|commercial`; see `lib/core/config/app_compliance_config.dart`).
- **Release Signing:** No release keystore is committed. Release builds fall back to debug signing unless `android/key.properties` is configured locally from `android/key.properties.example`.
- **Repository License:** No standalone open-source `LICENSE` file is applied yet while third-party PDF licensing compliance is being finalized.
