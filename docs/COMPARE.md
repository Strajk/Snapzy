# Compare Two Screenshots

A window that shows two screenshots as before and after, to check a UI change. Code: `Snapzy/Features/Compare/`.

## Entry points

- Expanded History with exactly two captures selected: selection bar or card context menu ([HISTORY.md](HISTORY.md#compare)).
- Quick Access with exactly two cards Shift-selected: card context menu ([QUICK_ACCESS.md](QUICK_ACCESS.md#compare-two-captures)).

Both call `CompareManager.open(_:willOpen:)`. `CompareSelection.resolve` decides: the older capture is **Before**, the newer **After** (same instant: by file name). A selection that is not two existing screenshots shows its reason in a toast. Opening the same pair again brings its window forward. While a window is open the app is in the Dock and ⌘Tab, like the editors.

## Modes

| Mode | Shows |
| --- | --- |
| Slider | Before left of a draggable divider, After right of it. The divider travels across the visible part of the captures, so it stays reachable when zoomed in. |
| Side by Side | Both captures. One `CompareViewport` drives both panes, so zoom and pan are always linked. |
| Difference | The After capture dimmed, changes on top, with the changed percentage and a tolerance slider. |

## Input

| Input | Action |
| --- | --- |
| Pinch, ⌘+scroll | Zoom around the pointer |
| Scroll, drag, Space+drag | Pan |
| Drag the divider | Move it. When nothing overflows, a press anywhere brings it there |
| ⌘= ⌘− ⌘0 | Zoom in, out, fit |
| 1 2 3 | Slider, Side by Side, Difference |
| S | Swap Before and After |
| ← → | Slider: move the divider 1 %. Other modes: pan. ⇧ makes the step ten times larger |
| ↑ ↓ | Pan |
| [ ] | Difference: tolerance −1 / +1 |
| ⌘C ⌘S | Copy, Save As |
| Esc, ⌘W | Close |

Gestures and the pan limit match the Annotate canvas ([ANNOTATE.md](ANNOTATE.md#zoom--pan)). Two deliberate differences: zoom keeps the point under the pointer still, and 100 % is always one image pixel per *screen* pixel, on any display, because this window exists to inspect pixels. Zoom goes to 1600 %; at 1:1 and from 200 % pixels are not smoothed. A long scrolling capture opens at full width from the top instead of as a sliver; ⌘0 still fits it.

## Different sizes and scales

Captures are lined up at the top left, pixel for pixel, and never resized. A notice under the toolbar says so. The area only one capture covers counts as changed and is tinted in Difference. A corner neither covers is not part of the percentage. Files without density data (WebP) do not trigger the scale notice.

## How the difference is computed

- `CompareImageLoader` decodes both files into premultiplied 8-bit BGRA. Captures with the same RGB profile keep it, so conversion cannot invent differences. Otherwise both become Display P3, because sRGB would clip wide-gamut changes away. HDR content is compared in 8-bit standard range.
- The difference of a pixel is its largest channel difference, alpha included. Invisible color behind full transparency does not count.
- `CompareDifference` keeps that value for every pixel (one byte) and its histogram instead of a changed/unchanged mask. Changing the tolerance therefore needs no second pass: the percentage is a sum over the histogram, and the highlight is thresholded while drawing.
- Tolerance is a percentage of the full channel range, 0–50 %, default 5 %: low enough to show white turning into a slightly different gray, high enough to ignore JPEG noise in flat areas. JPEG also blurs color at sharp, saturated edges, and text antialiasing can change; both exceed 5 % and show as thin lines. Raise the tolerance to hide them.
- Zoomed out, each highlight cell shows the *largest* difference inside it, so a one-pixel change stays visible.
- "Identical" means every pixel is equal. "Only differences within tolerance" means they differ, but not beyond the tolerance. A real change is never rounded to 0 %.

Loading and comparing run off the main thread and stop when the window closes, which also frees the pixels. Swapping never recomputes.

Memory is about 5.3 bytes per pixel for each capture plus 1.3 for the difference. A file over 200 megapixels is refused from its header, before decoding. The longest scrolling capture (32 768 px) of a 6K-wide window is below that.

## Copy and Save As

Difference exports the dimmed image with its highlights. The other two modes export both captures side by side at true pixel size with Before / After labels. Light or dark follows the window.

- Rendering and encoding run off the main thread through `CompareExporter`, `AnnotateExporter.imageData` and `ClipboardHelper.copyImageOffMain`.
- Copy uses the screenshot format preference and falls back to PNG when that format cannot hold the image (WebP ends at 16 383 px). Save As offers the usual formats and reports a failure.
- An export over 300 megapixels is refused with a message.
- Exports are not added to History. Mode, zoom and tolerance are not remembered.
