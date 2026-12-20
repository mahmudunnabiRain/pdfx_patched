import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfx/pdfx.dart';
import 'package:pdfx/src/renderer/interfaces/page.dart';

class _FakePdfPageTexture extends PdfPageTexture {
  _FakePdfPageTexture({
    required super.id,
    required super.pageId,
    required super.pageNumber,
    this.onUpdateRect,
  });

  final Future<bool> Function(_FakePdfPageTexture texture)? onUpdateRect;

  int? _texWidth;
  int? _texHeight;
  bool _updated = false;
  bool disposed = false;

  @override
  int? get textureWidth => _texWidth;

  @override
  int? get textureHeight => _texHeight;

  @override
  bool get hasUpdatedTexture => _updated;

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  @override
  Future<bool> updateRect({
    required String documentId,
    int destinationX = 0,
    int destinationY = 0,
    int? width,
    int? height,
    int sourceX = 0,
    int sourceY = 0,
    int? textureWidth,
    int? textureHeight,
    double? fullWidth,
    double? fullHeight,
    String? backgroundColor,
    bool allowAntiAliasing = true,
  }) async {
    _texWidth = textureWidth ?? width;
    _texHeight = textureHeight ?? height;
    if (onUpdateRect != null) {
      final ok = await onUpdateRect!(this);
      _updated = ok;
      return ok;
    }
    _updated = true;
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is _FakePdfPageTexture && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class _FakePdfPage extends PdfPage {
  _FakePdfPage({
    required super.document,
    required super.pageNumber,
    required super.width,
    required super.height,
    required this.onCreateTexture,
  }) : super(id: 'page-$pageNumber', autoCloseAndroid: true);

  final Future<_FakePdfPageTexture> Function(_FakePdfPage page) onCreateTexture;

  @override
  Future<void> close() async {
    isClosed = true;
  }

  @override
  Future<PdfPageTexture> createTexture() => onCreateTexture(this);

  @override
  Future<PdfPageImage?> render({
    required double width,
    required double height,
    PdfPageImageFormat format = PdfPageImageFormat.jpeg,
    String? backgroundColor,
    Rect? cropRect,
    int quality = 100,
    bool forPrint = false,
    bool removeTempFile = true,
  }) async =>
      null;

  @override
  bool operator ==(Object other) =>
      other is _FakePdfPage &&
      other.document == document &&
      other.pageNumber == pageNumber;

  @override
  int get hashCode => Object.hash(document, pageNumber);
}

class _FakePdfDocument extends PdfDocument {
  _FakePdfDocument({
    required super.id,
    required super.pagesCount,
    this.pageWidth = 200,
    this.pageHeight = 300,
    this.onGetPage,
    this.onCreateTexture,
    this.onUpdateRect,
  }) : super(sourceName: 'fake://$id');

  final double pageWidth;
  final double pageHeight;
  final Future<void> Function(int pageNumber, int callCount)? onGetPage;
  final Future<void> Function(int pageNumber, int textureNumber)?
      onCreateTexture;
  final Future<bool> Function(_FakePdfPageTexture texture, int callCount)?
      onUpdateRect;

  final List<_FakePdfPageTexture> createdTextures = [];
  int _nextTexId = 1;
  int _getPageCalls = 0;
  int _updateRectCalls = 0;

  @override
  Future<void> close() async {
    isClosed = true;
  }

  @override
  Future<PdfPage> getPage(
    int pageNumber, {
    bool autoCloseAndroid = false,
  }) async {
    if (isClosed) {
      throw PdfDocumentAlreadyClosedException();
    }
    final callIndex = ++_getPageCalls;
    if (onGetPage != null) {
      await onGetPage!(pageNumber, callIndex);
    }
    return _FakePdfPage(
      document: this,
      pageNumber: pageNumber,
      width: pageWidth,
      height: pageHeight,
      onCreateTexture: (page) async {
        final texNum = _nextTexId++;
        if (onCreateTexture != null) {
          await onCreateTexture!(page.pageNumber, texNum);
        }
        final tex = _FakePdfPageTexture(
          id: texNum,
          pageId: page.id,
          pageNumber: page.pageNumber,
          onUpdateRect: onUpdateRect == null
              ? null
              : (t) => onUpdateRect!(t, ++_updateRectCalls),
        );
        createdTextures.add(tex);
        return tex;
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _FakePdfDocument && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Mimics Board Book's `ReaderScreen` and Pathok's `PdfxPdfScreen`, which
/// own the [PdfControllerPinch] and dispose it in parent `State.dispose()`.
class _ReaderHost extends StatefulWidget {
  const _ReaderHost({
    required this.documentFuture,
    this.onControllerCreated,
  });

  final Future<PdfDocument> documentFuture;
  final void Function(PdfControllerPinch controller)? onControllerCreated;

  @override
  State<_ReaderHost> createState() => _ReaderHostState();
}

class _ReaderHostState extends State<_ReaderHost> {
  late final PdfControllerPinch _controller;

  @override
  void initState() {
    super.initState();
    _controller = PdfControllerPinch(document: widget.documentFuture);
    widget.onControllerCreated?.call(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 800,
          child: PdfViewPinch(
            controller: _controller,
            onDocumentLoaded: (_) {
              if (mounted) setState(() {});
            },
            onPageChanged: (_) {
              if (mounted) setState(() {});
            },
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets(
      'disposing mid-_updateRealSizeOverlay updateRect does not throw ConcurrentModificationError',
      (tester) async {
    final overlayStarted = Completer<void>();
    final releaseOverlay = Completer<bool>();
    late _FakePdfDocument doc;

    // 3 pages of 200x300 in a 400x800 viewport -> preview is 200px wide,
    // zoomed width is 380px > 200px -> triggers _updateRealSizeOverlay.
    // First 3 updateRect calls are previews (pages 1..3), 4th is real-size overlay.
    doc = _FakePdfDocument(
      id: 'doc-overlay-update',
      pagesCount: 3,
      onUpdateRect: (tex, callCount) async {
        if (callCount == 4) {
          overlayStarted.complete();
          return releaseOverlay.future;
        }
        return true;
      },
    );

    await tester.pumpWidget(_ReaderHost(documentFuture: Future.value(doc)));
    // Pump layout, microtasks, and the 100ms real-size overlay debounce timer.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 150));

    expect(overlayStarted.isCompleted, isTrue);

    // Leave the reader screen while _updateRealSizeOverlay is suspended at await.
    await tester.pumpWidget(const SizedBox.shrink());

    // Complete the in-flight draw after dispose.
    releaseOverlay.complete(true);
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(doc.isClosed, isTrue);
    expect(doc.createdTextures, isNotEmpty);
    expect(doc.createdTextures.every((t) => t.disposed), isTrue);
  });

  testWidgets(
      'disposing mid-_updateRealSizeOverlay createTexture disposes late texture without error',
      (tester) async {
    final overlayTexStarted = Completer<void>();
    final releaseOverlayTex = Completer<void>();
    late _FakePdfDocument doc;

    // Textures 1..3 are previews; texture 4 is real-size overlay.
    doc = _FakePdfDocument(
      id: 'doc-overlay-create',
      pagesCount: 3,
      onCreateTexture: (pageNumber, texNum) async {
        if (texNum == 4) {
          overlayTexStarted.complete();
          await releaseOverlayTex.future;
        }
      },
    );

    await tester.pumpWidget(_ReaderHost(documentFuture: Future.value(doc)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 150));

    expect(overlayTexStarted.isCompleted, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());

    releaseOverlayTex.complete();
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(doc.isClosed, isTrue);
    expect(doc.createdTextures.every((t) => t.disposed), isTrue);
  });

  testWidgets(
      'disposing mid-_updatePageState getPage does not throw ConcurrentModificationError',
      (tester) async {
    final page2GetStarted = Completer<void>();
    final releasePage2Get = Completer<void>();
    late _FakePdfDocument doc;

    // Call 1 is _loadDocument's getPage(1); call 2 is _updatePageState's getPage(1);
    // call 3 is _updatePageState's getPage(2).
    doc = _FakePdfDocument(
      id: 'doc-pagestate-get',
      pagesCount: 3,
      onGetPage: (pageNumber, callCount) async {
        if (callCount == 3) {
          page2GetStarted.complete();
          await releasePage2Get.future;
        }
      },
    );

    await tester.pumpWidget(_ReaderHost(documentFuture: Future.value(doc)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(page2GetStarted.isCompleted, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());

    releasePage2Get.complete();
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(doc.isClosed, isTrue);
    expect(doc.createdTextures.every((t) => t.disposed), isTrue);
  });

  testWidgets(
      'disposing mid-_updatePageState createTexture disposes late texture without error',
      (tester) async {
    final previewTexStarted = Completer<void>();
    final releasePreviewTex = Completer<void>();
    late _FakePdfDocument doc;

    doc = _FakePdfDocument(
      id: 'doc-pagestate-create',
      pagesCount: 3,
      onCreateTexture: (pageNumber, texNum) async {
        if (texNum == 1) {
          previewTexStarted.complete();
          await releasePreviewTex.future;
        }
      },
    );

    await tester.pumpWidget(_ReaderHost(documentFuture: Future.value(doc)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(previewTexStarted.isCompleted, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());

    releasePreviewTex.complete();
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(doc.isClosed, isTrue);
    expect(doc.createdTextures.every((t) => t.disposed), isTrue);
  });

  testWidgets('disposing before documentFuture completes closes late document cleanly',
      (tester) async {
    final docCompleter = Completer<PdfDocument>();

    await tester.pumpWidget(_ReaderHost(documentFuture: docCompleter.future));
    await tester.pump();

    // User immediately backs out while document is still opening.
    await tester.pumpWidget(const SizedBox.shrink());

    final doc = _FakePdfDocument(id: 'doc-late', pagesCount: 2);
    docCompleter.complete(doc);
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.takeException(), isNull);
    expect(doc.isClosed, isTrue);
  });

  testWidgets('reloading a document mid-_updateRealSizeOverlay does not throw',
      (tester) async {
    final overlayStarted = Completer<void>();
    final releaseOverlay = Completer<bool>();
    late PdfControllerPinch controller;

    final doc1 = _FakePdfDocument(
      id: 'doc-1',
      pagesCount: 3,
      onUpdateRect: (tex, callCount) async {
        if (callCount == 4) {
          overlayStarted.complete();
          return releaseOverlay.future;
        }
        return true;
      },
    );
    final doc2 = _FakePdfDocument(id: 'doc-2', pagesCount: 2);

    await tester.pumpWidget(_ReaderHost(
      documentFuture: Future.value(doc1),
      onControllerCreated: (c) => controller = c,
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 150));

    expect(overlayStarted.isCompleted, isTrue);

    // Reload a new document while doc1's overlay render is still in flight.
    unawaited(controller.loadDocument(Future.value(doc2)));
    await tester.pump();
    releaseOverlay.complete(true);
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(doc1.isClosed, isTrue);
    expect(doc1.createdTextures.every((t) => t.disposed), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 150));
    expect(doc2.isClosed, isTrue);
    expect(doc2.createdTextures.every((t) => t.disposed), isTrue);
  });
}
