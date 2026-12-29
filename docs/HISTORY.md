# Capture History

Persistent history of screenshots, videos, and GIFs backed by GRDB SQLite, surfaced through a floating panel (compact carousel + expanded grid) and a restore-to-Quick-Access flow that reopens captures in Annotate or Video Editor with editable sessions. Code: `Snapzy/Features/History/` + `Snapzy/Services/History/`.

## Entry Points

- Status bar menu (Capture History).
- Deep link `snapzy://open/history` (aliases `history`, `capture-history`).
- Global shortcut `GlobalShortcutKind.history`, default ⌘⇧H (`ShortcutConfig.defaultHistory`), rebindable in Preferences → Shortcuts.

## Floating Panel

- `HistoryFloatingManager` — panel state. Modes `compact` / `expanded`; position `topCenter` / `bottomCenter` (`HistoryPanelPosition.center` exists for config import, not in UI); panel scale 0.8–1.4 (`history.floating.scale`); `maxDisplayedItems` default 10; background `HistoryBackgroundStyle` hud / solid; toggle-mode shortcut default ⌘E (`defaultToggleModeShortcut`); pin state `isPinned` (session-based, elevated window level `floating + 2`, suppresses auto-dismiss on blur).
- `HistoryFloatingPanel` keyboard: unmodified Left/Right moves the compact carousel focus one card at a time; expanded-grid arrows move within the four-column grid without wrapping. With one expanded card selected and focused, an unmodified arrow moves both selection and focus; with zero or multiple cards selected, or when a singleton selection differs from focus, it moves focus only. Shift-click and Shift+arrows share a reversible selected range, including after a singleton focus move. Enter opens the focused card even during multi-selection. ⌘C copies selected records (or the focused card when none are selected), ⌘A selects all, ⌘P toggles pin, and ⌫ deletes selected records. Search-field caret movement remains native; arrow and panel shortcuts are suppressed while text input is active.
- Compact: type filter pills + horizontal `HistoryCompactCarouselView` cards + trailing controls (Open Full History, Pin, Close).
- Expanded: type pills + search by filename or text in the screenshot (150ms debounce, `HistorySearchViewModel`, see [Text Search](#text-search)) + time filters all / 24H / 7D / 30D (`HistoryFloatingTimeFilter`) + 4-column grid + multi-select + selection bar + custom `HistoryFloatingScrollbar` + trailing controls (Collapse, Pin, Close).

## Card Actions

- Context menu (`HistoryContextMenu`): Open in Finder, Copy, Rename… (see [Rename](#rename)), Edit, Upload to Cloud (only when `CloudManager.isConfigured`; live overlay states via `HistoryCloudUploadOverlayView`), Delete — destructive last.
- Double-click opens the editor; cards expose a Restore pill.
- Compact-carousel and expanded-grid cards also support native file drag-out. Dragging a card carries its existing screenshot, video, or GIF file directly to Finder, Messages, Mail, Notes, Slack, Discord, browser file-upload controls, editors, and other compatible drop targets. Single-click selection and double-click editor opening remain unchanged. When a scrollable list receives an unambiguous primary-axis mouse drag, the list keeps scrolling; cross-axis or diagonal card movement starts the file drag.
- History drag is file-centric: apps that only accept inline pixel data may reject it, and cards whose source file is missing do not start a drag. History records and files remain in place after a successful drop.
- Cloud upload here is manual; commit `dd4ccd5` removed only the after-capture auto-upload preference option, not this surface.

## Text Search

The expanded panel's search field matches the filename or the text visible in a screenshot. Code: `Services/History/TextSearch/`.

- **Matching** (`HistoryTextQuery`): the query is split on whitespace; every word must appear in the filename or the recognized text, in any order, as a substring. Case, diacritics and character width are ignored, including stroke letters Foundation keeps apart (đ, ł, ø, ı). A card that needed its text to match shows a two-line `HistoryTextSnippet` with the matches highlighted.
- **Recognition** (`HistoryTextRecognizer`): the built-in Vision engine through its own `OCRService` instance calling `recognizeWithVision` (`recognizeLayout` for tiles, which need positions). Neither reads `ocr.selectedModel`, so a custom endpoint cannot receive these images. Vision runs at utility priority and without the fast helper. Screenshots only: no videos or GIFs. The OCR language is the app language at the time of reading; changing it does not read old captures again.
- **Large images** (`HistoryTextImage`): decoded at up to 64 MP (larger ones are scaled down to fit), then every image is read in overlapping tiles of at most 1024 px per side. `HistoryTextTileMerger` joins the lines the seams cut, using the overlap, so no half words are indexed. In larger pieces Vision loses small text; in a long scrolling capture read whole, nearly all of it.
- **Indexing** (`HistoryTextIndexer`, started by `AppCoordinator`): there is no saved queue. A pass compares History with the index and reads what is missing or outdated, newest first, one at a time. Passes start 20 s after launch and 3 s after a History change. The indexer waits while a capture, recording, scrolling capture or Capture Text runs, and while the Mac is thermally throttled. A Vision call already running is not interrupted.
- **Following the file**: entries are keyed by record id, so rename and move keep them. File size and modification date form the signature; a different one means the text is read again. When the file is missing, text read earlier stays until the record goes.
- **Failures**: a file that cannot be read is given up after three attempts, counted before decoding so a crash counts too. An unavailable Vision engine does not count; indexing tries again after 10 minutes.
- **Storage** (`HistoryTextIndexStore`): `~/Library/Application Support/Snapzy/HistoryTextIndex/index.sqlite`, separate from `snapzy.db` and without migrations. A damaged file or another schema version is deleted and rebuilt. Text is capped at 100,000 characters per screenshot. The folder is user-only (0700) and excluded from backups.
- **Deletion**: a record that leaves History by any route (delete, Clear History, retention) loses its text as soon as the store publishes the change, and `secure_delete` overwrites it on disk. An empty record list clears the index only when a direct database read confirms History is empty. Turning off `history.textSearch.enabled` (default on; `[history] text_search` in config.toml) deletes the whole folder.

## Rename

**Rename…** (History and Quick Access context menus, disabled when the file is missing) opens `CaptureFileRenamePrompt`: a modal alert with the base name preselected (the floating panels' shortcuts never see its keystrokes). The extension is fixed; a typed copy of it is dropped. A failed rename re-asks with the typed name and the reason; success shows a toast.

- Refused (toast) when the file is gone, open in Annotate / Video Editor including `.snapzy` project windows whose original is the file (`AnnotateManager.isEditingFile`, `VideoEditorManager.isEditingFile`; an open editor saves back to its original path), or while its Quick Access card is processing (GIF conversion, optimize). The Quick Access menu entry is absent while the card is busy (`canPerformCardActions`).
- A Quick Access card showing the file holds its auto-dismiss countdown while the dialog is open.
- `CaptureFileRenameService.rename` validates (empty, leading `.`, `/`, `:`, control characters, > 255 UTF-8 bytes), marks the destination for `AutomationFileOriginTracker`, renames with `renamex_np` + `RENAME_EXCL` (never overwrites; case-only renames allowed when both names resolve to the same file), then `followMove` updates History rows (`updateFilePath(from:to:)`), Annotate and Video Editor session sidecars, `CaptureOriginStore`, recording metadata (movies), the Quick Access card + pin, plain-URL Video Editor window tracking (`VideoEditorManager.sourceFileDidMove`), and the clipboard when Snapzy's last copy still references the old file (re-copied under the new name, which also keeps temp cleanup from deleting it). History thumbnails are keyed by record id and stay valid.
- The Video Editor toolbar rename (`VideoEditorState.renameFile`) and "Ask where to save" (`followMove`) go through the same service.
- Renaming in Finder still breaks these links; there is no re-link.

## Restore Flow

```mermaid
flowchart TD
    A["History item open / Edit"] --> B["HistoryWindowController.openItem(record)"]
    B --> C["QuickAccessManager.restoreHistoryItem(record)"]
    C --> D{"Quick Access card for URL exists?"}
    D -->|Yes| E["Reuse existing card"]
    D -->|No| F["Insert restored card with history thumbnail metadata"]
    E --> G{"Capture type"}
    F --> G
    G -->|Screenshot| H["AnnotateManager.openAnnotation(for:)"]
    H --> H1{"Editable session?"}
    H1 -->|QA cache| H2["In-memory AnnotationSessionData"]
    H1 -->|Sidecar| H3["AnnotationSessionStore.load (signature-validated)"]
    H1 -->|No| H4["Open flattened image"]
    G -->|Video / GIF| I["VideoEditorManager.openEditor(for:)"]
```

- Sidecar package format and signature validation: see [ANNOTATE.md](ANNOTATE.md#session-sidecars).
- Restored saves follow the same Quick Access session behavior as fresh captures; already-saved files expose Open in the save/open slot.

## Run Automation

`HistoryContextMenu` (shared by the grid, carousel and floating views) adds a **Run Automation** submenu after the cloud upload item. Lists `AutomationStore.automations(for: .history, fileKind:)`: enabled, "Show in History" on, with at least one enabled step accepting the record's kind (`captureType` → image / video / GIF). Hidden when empty; items are disabled when the file no longer exists.

- Runs `AutomationTriggerActions.runFromHistory` → `AutomationLauncher.launch(invocation: .history, input:)` with the record's file and `isAlreadyInHistory: true`: no new History row, no canvas preset, the original file is not modified.
- Rejections show a warning toast. Details: [AUTOMATIONS.md](AUTOMATIONS.md).

## Storage

- Database: GRDB SQLite at `~/Library/Application Support/Snapzy/snapzy.db` via `DatabaseManager` (`Services/Cloud/`). Migrations: `v1_createCloudUploadRecords`, `v2_createCaptureHistoryRecords`. Launch repair/reset recovery archives db files to `DatabaseRecovery-<timestamp>/`.
- `CaptureHistoryStore` — GRDB `ValueObservation` publishes records; `add` is a no-op when `history.enabled` is off; `updateFilePath` (temp→export move), `markFileChanged`, `hasRecord(forFilePath:)`, `referencesFile(atPath:)` (3-state `Bool?`), `referencedFilePaths()` (batched `Set<String>?` for fail-closed cleanup), `removeByFilePath`.
- Media files: temp captures live in Application Support temp root; saved captures in the user export folder — history only records paths.
- Thumbnails: `HistoryThumbnailGenerator` — JPEG, max dimension 208, stored in `HistoryThumbnails/`; `NSCache` memory cache 160 items / 48MB.

## Retention

- `CaptureHistoryRetentionService` — sweep at launch + every 24h timer.
- Prefs: `history.retentionDays` (default 30, 0 = forever), `history.maxCount` (default 500, 0 = unlimited).
- Sweep deletes: records older than retention, count-overflow records, unreferenced temp files, orphan thumbnails, orphan annotation sidecars (source gone / no active record / signature mismatch).
- The sweep reads records straight from the database (`CaptureHistoryStore.fetchRecords()`), not the observed `records`, which is still empty at launch until the GRDB observation publishes; if the read fails the sweep skips orphan cleanup instead of treating history as empty.
- `clearAllHistory()` deletes records + thumbnails + sidecars but keeps capture files on disk.
- `history.floating.autoClearDays` is persisted/exported but never consumed — dead setting.

## Temp File Interplay

- Launch `TempCaptureManager.cleanupOrphanedFiles` queries `CaptureHistoryStore.referencedFilePaths()` once (fail-closed: if the DB is unavailable or the read fails, cleanup logs a warning and skips deletion), skips files referenced by active history records (symlink-normalized via `standardizedFileURL.path`) or protected by `CaptureFileLifetime`, and keeps recent temp files while history is enabled (retention window); retention owns their eventual deletion (also using batched fail-closed `referencedFilePaths()`).
- Quick Access dismiss deletes the temp file only when history is off or `referencesFile(atPath:) == false` (a failed lookup while history is enabled preserves the file) and the general pasteboard no longer references it (`ClipboardHelper.isReferencedByGeneralPasteboard`, changeCount-matched); Quick Access delete removes the record first so the temp file actually goes away.

## Preferences Surface

Settings → History: enable toggle, floating panel (position, scale, max items, background, toggle-mode shortcut), display, text search toggle with indexing progress, retention days / max count, storage info. See [PREFERENCES.md](PREFERENCES.md).

## Dead / Legacy Code

Unused (kept in tree): `HistoryMainView` (except `HistoryBackdropView`, still used by the floating panel + preferences + cloud history), `HistoryItemView`, `HistoryToolbar`, `HistoryFilterBar`, `HistoryGridView`. Live card views are `HistoryCardView` / `HistoryExpandedCaptureCardView` / `HistoryCompactCarouselView`.

## Related docs

- [QUICK_ACCESS.md](QUICK_ACCESS.md) — restore target and card lifecycle
- [AUTOMATIONS.md](AUTOMATIONS.md) — Run Automation on a record
- [ANNOTATE.md](ANNOTATE.md) — editable session restore, sidecar format
- [VIDEO_EDITOR.md](VIDEO_EDITOR.md) — video/GIF restore target
- [POST_CAPTURE.md](POST_CAPTURE.md) — where history records are created
- [CLOUD.md](CLOUD.md) — upload records sharing `snapzy.db`
- [PREFERENCES.md](PREFERENCES.md) — settings keys
