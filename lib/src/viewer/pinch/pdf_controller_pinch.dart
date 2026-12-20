part of 'pdf_view_pinch.dart';

/// Pages control
class PdfControllerPinch extends TransformationController
    with BasePdfController {
  PdfControllerPinch({
    required this.document,
    this.initialPage = 1,
    this.viewportFraction = 1.0,
  }) : assert(viewportFraction > 0.0);

  @override
  final ValueNotifier<PdfLoadingState> loadingState =
      ValueNotifier(PdfLoadingState.loading);

  /// Document future for showing in [PdfViewPinch]
  Future<PdfDocument> document;

  /// The page to show when first creating the [PdfViewPinch].
  late int initialPage;

  /// The fraction of the viewport that each page should occupy.
  ///
  /// Defaults to 1.0, which means each page fills the viewport in the scrolling
  /// direction.
  final double viewportFraction;

  _PdfViewPinchState? _state;
  PdfDocument? _document;
  bool _isDisposed = false;
  int _loadGeneration = 0;

  /// Actual page number wrapped with ValueNotifier
  @override
  late final ValueNotifier<int> pageListenable = ValueNotifier(initialPage);

  /// Get the current page number by obtaining
  /// the page that has the largest area from [visiblePages].
  @override
  int get page {
    MapEntry<int, double>? max;
    for (final v in visiblePages.entries) {
      if (max == null || max.value < v.value) {
        max = v;
      }
    }
    return max?.key ?? initialPage;
  }

  late int _prevPage = initialPage;

  @override
  int? get pagesCount => _document?.pagesCount;

  /// Get page location. If the page is out of view,
  Rect? getPageRect(int pageNumber) {
    final state = _state;
    if (state == null || pageNumber < 1 || pageNumber > state._pages.length) {
      return null;
    }
    return state._pages[pageNumber - 1].rect;
  }

  /// Load document
  Future<void> loadDocument(
    Future<PdfDocument> documentFuture, {
    int initialPage = 1,
  }) {
    if (_isDisposed) {
      return Future.value();
    }
    loadingState.value = PdfLoadingState.loading;
    return _loadDocument(documentFuture, initialPage: initialPage);
  }

  Future<void> _loadDocument(
    Future<PdfDocument> documentFuture, {
    int initialPage = 1,
  }) async {
    assert(_state != null);
    final loadGen = ++_loadGeneration;

    try {
      _state?._releasePages();

      if (page != initialPage) {
        _state?.widget.onPageChanged?.call(initialPage);
        if (!_isDisposed) {
          pageListenable.value = initialPage;
        }
      }

      final doc = await documentFuture;
      if (_isDisposed || _state == null || loadGen != _loadGeneration) {
        if (!doc.isClosed) {
          unawaited(doc.close());
        }
        return;
      }

      final previousDoc = _document;
      if (previousDoc != null && previousDoc != doc && !previousDoc.isClosed) {
        unawaited(previousDoc.close());
      }
      _document = doc;

      final firstPage = await doc.getPage(1, autoCloseAndroid: true);
      final state = _state;
      if (_isDisposed || state == null || !state.mounted || loadGen != _loadGeneration) {
        return;
      }

      state._releasePages();
      final List<_PdfPageState> pages = [];
      final firstPageSize = Size(
        firstPage.width,
        firstPage.height,
      );
      for (int i = 0; i < doc.pagesCount; i++) {
        pages.add(_PdfPageState._(
          pageNumber: i + 1,
          pageSize: firstPageSize,
        ));
      }
      state._firstControllerAttach = true;
      state._pages.addAll(pages);

      loadingState.value = PdfLoadingState.success;
    } catch (error) {
      final state = _state;
      if (!_isDisposed && state != null && state.mounted && loadGen == _loadGeneration) {
        state._loadingError =
            error is Exception ? error : Exception('Unknown error');
        loadingState.value = PdfLoadingState.error;
      }
    }
  }

  /// Associate a [_PdfViewPinchState] to the controller.
  void _setViewerState(_PdfViewPinchState? state) {
    _state = state;
    if (_state != null && !_isDisposed) {
      notifyListeners();
    }
  }

  void _onMatrixChanged() {
    final state = _state;
    if (state == null || !state.mounted || _isDisposed) {
      return;
    }
    if (page != _prevPage) {
      state.widget.onPageChanged?.call(page);
      pageListenable.value = page;
      _prevPage = page;
    }
  }

  void _attach(_PdfViewPinchState pdfViewState) {
    if (_state != null || _isDisposed) {
      return;
    }

    _state = pdfViewState;

    addListener(_onMatrixChanged);

    if (_document == null) {
      _loadDocument(document, initialPage: initialPage);
    }
  }

  /// Changes which page is displayed in the controlled [PdfView].
  ///
  /// Jumps the page position from its current value to the given value,
  /// without animation, and without checking if the new value is in range.
  void jumpToPage(int page) => animateToPage(
        pageNumber: page + 1,
        duration: Duration.zero,
        curve: Curves.linear,
      );

  /// Go to the destination specified by the matrix.
  /// To go to a specific page, use [animateToPage] method or use
  ///  [calculatePageFitMatrix] method to calculate the page location matrix.
  /// If [destination] is null, the method does nothing.
  Future<void> goTo({
    Matrix4? destination,
    Duration duration = const Duration(milliseconds: 200),
    Curve curve = Curves.easeInOut,
  }) {
    final state = _state;
    if (state == null || _isDisposed) {
      return Future.value();
    }
    return state._goTo(
      destination: destination,
      duration: duration,
      curve: curve,
    );
  }

  /// Go to the specified page.
  Future<void> animateToPage({
    required int pageNumber,
    double? padding,
    Duration duration = const Duration(milliseconds: 500),
    Curve curve = Curves.easeInOut,
  }) {
    final document = _document;
    if (_isDisposed ||
        document == null ||
        pageNumber < 1 ||
        pageNumber > document.pagesCount) {
      return Future.value();
    }

    return goTo(
      destination: calculatePageFitMatrix(
        pageNumber: pageNumber,
        padding: padding,
      ),
      duration: duration,
    );
  }

  /// Animates the controlled [PdfViewPinch] to the next page.
  ///
  /// The animation lasts for the given duration and follows the given curve.
  /// The returned [Future] resolves when the animation completes.
  ///
  /// The `duration` and `curve` arguments must not be null.
  Future<void> nextPage({
    required Duration duration,
    required Curve curve,
  }) =>
      animateToPage(pageNumber: page + 1, duration: duration, curve: curve);

  /// Animates the controlled [PdfViewPinch] to the previous page.
  ///
  /// The animation lasts for the given duration and follows the given curve.
  /// The returned [Future] resolves when the animation completes.
  ///
  /// The `duration` and `curve` arguments must not be null.
  Future<void> previousPage({
    required Duration duration,
    required Curve curve,
  }) =>
      animateToPage(pageNumber: page - 1, duration: duration, curve: curve);

  /// Current view rectangle.
  /// If the controller is not ready([PdfViewPinch]), the property
  ///  throws an exception.
  Rect get viewRect => Rect.fromLTWH(
        -value.row0[3],
        -value.row1[3],
        _state!._lastViewSize!.width,
        _state!._lastViewSize!.height,
      );

  /// Current view zoom ratio.
  double get zoomRatio => value.row0[0];

  /// Get list of the page numbers of the pages visible inside the viewport.
  /// The map keys are the page numbers.
  /// And each page number is associated to the page area (width x height)
  ///  exposed to the viewport;
  Map<int, double> get visiblePages => _state?._visiblePages ?? const {};

  /// Calculate the matrix that corresponding to the page position.
  Matrix4? calculatePageFitMatrix({required int pageNumber, double? padding}) {
    final state = _state;
    if (state == null || state._lastViewSize == null || state._docSize == null) {
      return null;
    }
    final rect = getPageRect(pageNumber)?.inflate(padding ?? state._padding);
    if (rect == null) {
      return null;
    }
    final scale = state._lastViewSize!.width / rect.width;
    final left = max(
        0.0,
        min(
          rect.left,
          state._docSize!.width - state._lastViewSize!.width,
        ));
    final top = max(
        0.0,
        min(
          rect.top,
          state._docSize!.height - state._lastViewSize!.height,
        ));
    return Matrix4.compose(
      math64.Vector3(-left, -top, 0),
      math64.Quaternion.identity(),
      math64.Vector3(scale, scale, 1),
    );
  }

  void _detach() {
    if (!_isDisposed) {
      removeListener(_onMatrixChanged);
    }
    _state = null;
  }

  @override
  void dispose() {
    if (_isDisposed) {
      return;
    }
    // Detach any still-mounted view state before disposing our notifiers,
    // because Flutter calls parent State.dispose() before child State.dispose().
    _state?._detachFromController();
    _isDisposed = true;
    _loadGeneration++;
    final doc = _document;
    _document = null;
    if (doc != null && !doc.isClosed) {
      unawaited(doc.close());
    }
    loadingState.dispose();
    pageListenable.dispose();
    super.dispose();
  }
}

enum _PdfPageLoadingStatus {
  notInitialized,
  initializing,
  initialized,
  pageLoading,
  pageLoaded,
  disposed
}

/// Internal page control structure.
class _PdfPageState {
  _PdfPageState._({
    required this.pageNumber,
    required this.pageSize,
  });

  /// Page number (started at 1).
  final int pageNumber;

  /// [PdfPage] corresponding to the page if available.
  late final PdfPage pdfPage;

  /// Where the page is layed out if available. It can be null to not show
  /// in the view.
  Rect? rect;

  /// Size at 72-dpi. During the initialization, the size may be just a
  ///  copy of the size of the first page.
  Size pageSize;

  /// Preview image of the page rendered at low resolution.
  PdfPageTexture? preview;

  /// Relative position of the realSize overlay. null to not show
  /// realSize overlay.
  Rect? realSizeOverlayRect;

  /// realSize overlay.
  PdfPageTexture? realSize;

  /// Whether the page is visible within the view or not.
  bool isVisibleInsideView = false;

  _PdfPageLoadingStatus status = _PdfPageLoadingStatus.notInitialized;

  final _previewNotifier = ValueNotifier<int>(0);
  final _realSizeNotifier = ValueNotifier<int>(0);

  void updatePreview() {
    if (status != _PdfPageLoadingStatus.disposed) {
      _previewNotifier.value++;
    }
  }

  void _updateRealSizeOverlay() {
    if (status != _PdfPageLoadingStatus.disposed) {
      _realSizeNotifier.value++;
    }
  }

  bool releaseRealSize() {
    realSize?.dispose();
    realSize = null;
    return true;
  }

  /// Release allocated textures.
  /// It's always safe to call the method. If all the textures were already
  ///  released, the method does nothing.
  /// Returns true if textures are really released; otherwise if the method
  /// does nothing and returns false.
  bool releaseTextures() => _releaseTextures(_PdfPageLoadingStatus.initialized);

  bool _releaseTextures(_PdfPageLoadingStatus newStatus) {
    preview?.dispose();
    preview = null;
    releaseRealSize();
    status = newStatus;
    return true;
  }

  void dispose() {
    _releaseTextures(_PdfPageLoadingStatus.disposed);
    _previewNotifier.dispose();
    _realSizeNotifier.dispose();
  }
}
