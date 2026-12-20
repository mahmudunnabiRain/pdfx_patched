# Local copy of pdfx (Pathok patch)

Copied from https://github.com/ScerIO/packages.flutter at commit
`4be9de9ffed5398fd7d5f44bbb07dcd3d3f1711b` (`packages/pdfx`, version 2.5.0, MIT, see `LICENSE`), without
the `example/` app. Pathok's `pubspec.yaml` points here instead of the git dependency.

## Changes

- `lib/src/viewer/pinch/pdf_view_pinch.dart`, `_updatePageState`: when a page's real size differs from the
  placeholder (page 1's size), upstream re-laid out and returned without rendering, and nothing restarted
  rendering until another page scrolled into view. The open page stayed blank (half of our PDFs: the cover
  is a slightly different size). The patch rebuilds and runs the preview pass again.

- `android/src/main/kotlin/io/scer/pdfx/Messages.kt` (render thread, 20 Nov 2026): upstream ran every
  `PdfRenderer` call (open, page size, `updateTexture` draws, close) on Android's main thread, which also delivers
  touches. Measured on the বোর্ড বই Class 6 Maths book: 20 flicks made 133 page draws, all on the main thread,
  9.6 s of drawing in a 19 s session (71 ms on average, 194 ms at worst, 104 of them longer than a frame), so swipes and
  pinches queued behind page draws. All `PdfRenderer` work now runs in order on one background thread
  (`pdfx-render`; `PdfRenderer` allows one open page at a time, so it stays serial). Replies are posted back to the
  main thread. `closeDocument` / `closePage` queue behind pending draws. `unregisterTexture` drops the texture at once
  and releases it on the main thread after queued draws, and a draw into a texture already unregistered is skipped.
  `PdfxPlugin` shuts the thread down on detach. After the change the same 20 flicks reached page 104 instead of page 45.
  Applies to Pathok too (same package).

- `lib/src/viewer/pinch/pdf_view_pinch.dart`, `pdf_controller_pinch.dart`, and `Messages.kt` (async lifecycle
  safety, 20 Dec 2026): upstream iterated `_pages` directly across `await`s in `_updatePageState` and
  `_updateRealSizeOverlay`, so leaving the reader mid-draw (which became easy once draws moved onto
  `pdfx-render`) ran `dispose()` -> `_pages.clear()` and crashed with `ConcurrentModificationError`. Both loops
  now iterate a snapshot guarded by a `_pagesGeneration` counter and `mounted` checks before and after every
  `await`, dispose textures created after unmount, skip zero-sized overlay draws, guard post-frame timers and
  `Future.delayed` callbacks, detach listeners cleanly regardless of parent/child dispose order, close the
  `PdfDocument` on `PdfControllerPinch.dispose()`, and handle closed documents cleanly in `updateTextureNow`.

To move to a newer upstream pdfx, re-copy the package and re-apply the changes above (search for
"Pathok patch").
