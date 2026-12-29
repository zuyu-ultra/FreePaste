# FreePaste Implicit Invariants, Formal Proofs & Counterexamples

This document catalogs every implicit safety, consistency, geometric, and behavioral invariant discovered across `MicaCore` and `Mica`, together with its formal proof (or proof sketch) and every concrete counterexample found in the original codebase and fixed during the redesign.

---

## 1. Summary of Concrete Counterexamples Found & Fixed

| ID | Component | Implicit Invariant Violated | Counterexample in Original Code | Fix & Property Test |
|---|---|---|---|---|
| **CE#1** | `PasteQueue.begin(_:)` | Queue items are unique (`|Set(items)| == |items|`) | Passing `[a, a]` caused `remove(a)` to drop only the first copy while `AppModel.queueItems.removeAll` removed all, desynchronizing UI vs queue. | Order-preserving deduplication in `PasteQueue.begin(_:)`. Verified in `PropertyTests.testProperty_PasteQueueStateMachineInvariants`. |
| **CE#2** | `MicaRepository.mergeDuplicate` | A keeper's custom title is never overwritten by an auto-generated duplicate title | `hasCustomTitle` checked `prefix(80)` without trimming while `ClipboardMonitor` generated trimmed `prefix(100)` titles, misclassifying 81–100 char auto-titles as custom; and `||` let an unedited pinned duplicate overwrite a keeper's custom title. | Check trimmed `prefix(80)` / `prefix(100)` / full text / multi-file names, and guard with `!hasCustomTitle(keeper)`. Verified in `PropertyTests.testProperty_MergeDuplicatePreservesCustomTitleAndRejectsUnsafeFileNames`. |
| **CE#3** | `ClipboardText.plainHTML` | Single-pass HTML entity decoding (no double-unescaping) | Replacing `&amp;` → `&` *before* decoding `&#...;` turned `&amp;#65;` into `A` instead of `&#65;`, and `&amp;lt;` into `<`. | Single-pass regex entity replacement (`entityRE`). Verified in `SystemPropertyTests.testProperty_PlainHTMLNoDoubleUnescapingAndScriptStripping`. |
| **CE#4** | `ClipboardText.decodeUTF16` | BOM-less UTF-16LE clipboard text decodes faithfully | `ClipboardSnapshot` and `PasteService` decoded UTF-16 with `.utf16` (assumes big-endian without BOM), garbling Qt/WeChat BOM-less UTF-16LE strings. | Explicit BOM check (`FF FE`/`FE FF`) falling back to `.utf16LittleEndian`. Verified in `SystemPropertyTests.testProperty_DecodeUTF16RoundTrip`. |
| **CE#5** | `AppModel.moveSelection(_:)` | Shift-range selection anchors at the currently focused item | Keyboard navigation updated `selectedIDs` without updating `selectionAnchor`, so subsequent Shift-click selected from the stale mouse-click anchor. | Update `rt.selectionAnchor = target` inside `moveSelection`. Verified in `SystemPropertyTests.testProperty_AppModelSelectionAnchorUniqueURLAndMinuteMaintenance`. |
| **CE#6** | `DrawerLayout.frame(on:height:)` | Output frame always has finite coordinates and bounded height | `height = .nan` or `.infinity` propagated through `min`/`max` into `NSWindow.setFrame`. | Guard `height.isFinite ? height : 320`. Verified in `SystemPropertyTests.testProperty_DrawerLayoutGeometricBoundsAndNonFiniteSafety`. |
| **CE#7** | `HotkeyEventPolicy.discard(through:)` | `acceptsEventsAfter` remains finite and monotonic | Calling `discard(through: .infinity)` set `acceptsEventsAfter = .infinity`, permanently disabling all hotkeys (`t > .infinity` is always `false`). | Guard `guard time.isFinite else { return }`. Verified in `SystemPropertyTests.testProperty_HotkeyEventPolicyMonotonicityAndNonFiniteImmunity`. |
| **CE#8** | `MicaRepository.archiveFiles` / `mergeDuplicate` | Unsafe filenames fail with `RepositoryError.unsafePath` before I/O | Filenames containing `\` (legal on APFS) bypassed validation and mapped via `resourceURL` to `.invalid-resource` instead of throwing `.unsafePath`. | Explicit `guard Self.isSafePath(rel) else { throw RepositoryError.unsafePath }` before filesystem writes. Verified in `PropertyTests.testProperty_MergeDuplicatePreservesCustomTitleAndRejectsUnsafeFileNames`. |
| **CE#9** | `AppModel.uniqueURL(in:name:)` | Collision suffix preserves extension without creating trailing dots | Calling `.appendingPathExtension("")` on an extensionless file like `README` produced `README 2.`. | Conditional `ext.isEmpty ? c : c.appendingPathExtension(ext)`. Verified in `SystemPropertyTests.testProperty_AppModelSelectionAnchorUniqueURLAndMinuteMaintenance`. |
| **CE#10** | `MicaRepository.storageUsage` | Single-pass filesystem accounting without double traversal | Original code walked `assets/` once for total bytes and again per unpinned clip directory (`O(N)` redundant walks). | Single-pass bucketed enumeration `directoryBytes(..., bucketed: true)` mapping top-level clip UUID directories in one pass. |
| **CE#11** | `ClipboardImage` probing | Minimal image decoding per captured pasteboard item | Original code recreated `CGImageSource` 5–7 times across `typeIdentifier`, `canDecodeImage`, `orientation`, and `thumbnail`. | Unified single-pass `ClipboardImage.probe(_:verify:)`. |
| **CE#12** | `HotIndex` vs external SQLite writes | In-memory index is observationally equivalent to SQLite state | Any external SQLite connection writing directly to `mica.sqlite` could desynchronize an in-memory cache. | Every `search` and `item(id:)` checks SQLite's `PRAGMA data_version`; any mismatch atomically rebuilds `HotIndex`. Verified in `PropertyTests.testProperty_DifferentialSearchHotIndexMatchesOracle`. |

---

## 2. Formal Invariant Proofs

### I1. Canonical Fingerprint Equivalence & Collision Isolation (`MicaRepository.fingerprint`)
- **Statement**: Let `D₁, D₂` be `ClipDraft` values.
  1. If `D₁` and `D₂` have identical `kind` and identical record counts, and for every record `i`, the sets of canonicalized non-bookkeeping representations are equal, then `fingerprint(D₁) == fingerprint(D₂)`.
  2. Every field and representation is length-prefixed (`UInt64.bigEndian`) before feeding SHA-256, preventing concatenation ambiguity (`"ab" || "c"` vs `"a" || "bc"`).
- **Proof**: Within each record, bookkeeping types are stripped whenever content types exist, plain aliases and UTF-16 encodings matching UTF-8 are projected to `"public.utf8-plain-text"`, and the resulting `Set<ClipboardRepresentation>` is sorted deterministically by `(type, lexicographic data)` before length-prefixed SHA-256 hashing. Because set construction is invariant under permutation and duplication, and length-prefix encoding is injective over `(String, Data)*`, equivalence holds unconditionally and distinct canonical sequences hash distinct preimages up to SHA-256 collision resistance. ∎

### I2. Exact Minute-Precision Retention & Pin Immunity (`prune`, `countUnpinned`, `cleanupHistory`)
- **Statement**: For any library state `L`, cutoff `C = now - interval` with `interval > 0`, and clip `x ∈ L`, let `act(x) = max(x.copiedAt, x.lastUsedAt ?? x.copiedAt)`. Then:
  1. `x` is removed by `prune(retentionInterval: interval, now: now)` **iff** `x.boardIDs == ∅ ∧ act(x) < C`.
  2. If `interval <= 0`, zero clips are removed.
  3. Exact boundary clips (`act(x) == C`) survive (strict `<`).
  4. `prune` is idempotent at fixed `(interval, now)`.
- **Proof**: SQLite executes `SELECT id FROM clips WHERE MAX(copied, COALESCE(last_used, copied)) < ? AND NOT EXISTS(SELECT 1 FROM memberships WHERE clip = clips.id)`. Foreign-key `ON DELETE CASCADE` applies only to deleted clips (which have empty membership sets by predicate). Hence pinned clips (`boardIDs ≠ ∅`) and clips with `act(x) >= C` are untouched. After deletion, the remaining set `L' = {x ∈ L | x.boardIDs ≠ ∅ ∨ act(x) ≥ C}` contains no elements satisfying `x.boardIDs == ∅ ∧ act(x) < C`, proving idempotence. ∎

### I3. HotIndex Observational Equivalence to SQLite (`HotIndex` ↔ `clips` / `memberships`)
- **Statement**: For every `SearchQuery q`, `MicaRepository.search(q)` returns the exact same ordered `[ClipItem]` as evaluating the SQL predicate + ordering `ORDER BY MAX(copied, COALESCE(last_used, copied)) DESC, id ASC` (or board membership order when `q.boardID != nil`) directly on SQLite.
- **Proof**:
  - *Base case*: On first search or whenever `PRAGMA data_version` changes (catching external connections), `ensureIndex()` loads all rows and board memberships from SQLite and sorts slots in exact `(activityEpoch DESC, idString ASC)` order.
  - *Inductive step*: Every mutating actor method either updates `HotIndex` synchronously with the committed SQLite transaction (`upsert`, `mutateItem`, `recordUse`, `delete`) and records the new `PRAGMA data_version`, or invalidates `index = nil` (`consolidateDuplicates`, `mergeDuplicate`, board/membership edits, `cleanupHistory`, `restoreBackup`).
  - *Query soundness & completeness*: For any needle `N` with Unicode scalars `s₀...s_{k-1}`:
    - If `k ≥ 2`, every matching document MUST contain every bigram `(s_i, s_{i+1})`, so intersecting or scanning the shortest bigram posting list is a **superset** of all matches (zero false negatives).
    - If `k == 1` and `s₀ ≥ 128` (CJK/non-ASCII), `unigrams[s₀]` contains every slot having `s₀` (zero false negatives).
    - Every candidate is verified against all predicates (`kind`, `sourceBundleID`, `fromDate`, `toDate`, `boardID`, `favoritesOnly`) AND exact byte substring match via `Darwin.memmem` on UTF-8 case-folded bytes (zero false positives).
    - When `slotsInRecencyOrder == true`, posting lists are appended in exact recency order; otherwise candidate hits are sorted by `precedes` before `offset`/`limit` slicing. ∎

### I4. `PasteQueue` State Machine Bounds & Prefix Stability
- **Statement**: Across any finite sequence of `{begin, advance, previous, reverseRemaining, remove, move, end}`:
  1. `0 ≤ position ≤ items.count`
  2. `items` contains no duplicate UUIDs
  3. `remaining == items.count - position`
  4. `current == (position < items.count ? items[position] : nil)`
  5. `reverseRemaining()` and `move(from:to:)` never modify `items[0..<position]`.
- **Proof (Structural Induction)**:
  - *Init*: `items = [], position = 0` satisfies (1)–(4).
  - `begin(ids)`: deduplicates via `Set` preserving order, sets `position = 0` → satisfies (1)–(2).
  - `advance()` / `previous()`: clamped via `min(items.count, position + 1)` and `max(0, position - 1)` → preserves (1).
  - `remove(id)`: removes at `i`, decrements `position` iff `i < position`. If `i < position`, `position' = position - 1 ≥ 0` and `position' ≤ items.count - 1 = items'.count`. If `i ≥ position`, `position ≤ i ≤ items.count - 1 = items'.count`. Uniqueness preserved.
  - `move(from:to:)`: guards `from ≥ position ∧ to ≥ position` and indices in bounds → permutation of `items[position...]`, leaving `items[0..<position]` invariant.
  - `reverseRemaining()`: reverses `items[position...]` when `position < items.count` → preserves uniqueness and `items[0..<position]`. ∎

### I5. `MicaRepository.isSafePath` & `resourceURL` Confinement
- **Statement**: For every `path: String`, `resourceURL(for: path).resolvingSymlinksInPath().path` has strict prefix `root.resolvingSymlinksInPath().path + "/"`.
- **Proof**: If `isSafePath(path)` is `false` (empty, leading `/`, `\`, `\0`, or segment in `{"", ".", ".."}`), `resourceURL` returns `root/.invalid-resource`. Otherwise `c = root.appendingPathComponent(path).standardizedFileURL` is checked post-symlink-resolution against `root.resolvingSymlinksInPath().path + "/"`; any symlink escape falls back to `root/.invalid-resource`. Since `root` itself is standardized and symlink-resolved in `init`, confinement holds unconditionally. ∎

### I6. `PasteTargetPolicy` Total Function & Self-Exclusion
- **Statement**: `PasteTargetPolicy.action` is total over all 36 inputs `(pid ∈ {nil, self, other}) × (policy ∈ {regular, accessory, prohibited}) × (terminated ∈ {false, true}) × (capture ∈ {explicit, activation})` and **never** returns `.replace` when `pid == nil`, `pid == self`, or `isTerminated == true`.
- **Proof**: Direct case analysis (and exhaustive verification over all 36 states in `SystemPropertyTests.testProperty_ExhaustivePasteTargetPolicyTotalFunction`). ∎

### I7. `PasteFeedback` Truthfulness & Locale Purity
- **Statement**:
  1. `delivery.outcome == .sent ⇒ PasteFeedback.make(...) == nil` (never claims target acceptance via fallback HUD).
  2. `feedback.clipboardVersion != nil ⟺ delivery.writtenVersion != nil ∧ clipboardIsCurrent`.
  3. Whenever `!(delivery.writtenVersion != nil ∧ clipboardIsCurrent)`, `feedback.kind == .warning` and `feedback.message` never instructs the user to press `⌘V`.
  4. No bilingual `" / "` separator leaks into `title` or `message`.
- **Proof**: Exhaustive branch inspection in `PasteFeedback.make` and verified over all `4 × 14 × 2 × 2 × 2 × 2 × 2 = 1,792` combinations in `SystemPropertyTests.testProperty_PasteFeedbackTruthfulnessAndNoBilingualLeakage`. ∎

### I8. `DrawerLayout.frame` Geometric Bounds
- **Statement**: For any `screen: NSRect` with finite dimensions and any `height: CGFloat` (including `NaN`, `±∞`, negative):
  - `frame.minX == screen.minX`, `frame.minY == screen.minY`, `frame.width == screen.width`
  - `0 ≤ frame.height ≤ min(640, max(0, screen.height - 40))`, and `frame.height.isFinite`.
- **Proof**: `safe = height.isFinite ? height : 320`; `h = min(max(240, safe), min(640, max(0, screen.height - 40)))`. Since `max(0, screen.height - 40) ≥ 0`, `min(640, max(0, screen.height - 40)) ≥ 0` and finite, and `max(240, safe) ≥ 240 > 0` and finite, `min` of two non-negative finite numbers is finite and lies in `[0, min(640, max(0, screen.height - 40))]`. ∎

### I9. `HotkeyEventPolicy` Monotonicity & `ShortcutDispatchGate` Settling
- **Statement**:
  1. `HotkeyEventPolicy.acceptsEventsAfter` is finite, starts at `0`, and is monotonically non-decreasing; `accepts(t) ⟺ t.isFinite ∧ t > acceptsEventsAfter`.
  2. `ShortcutDispatchGate.allowsCommands` transitions from `false → true` only after an uninterrupted quiet interval `≥ 0.15s` with `!modifiersHeld ∧ !alertVisible`.
- **Proof**: `discard(through:)` ignores non-finite values and updates via `max(acceptsEventsAfter, time)`. In `ShortcutDispatchGate.advance`, any tick with `modifiersHeld || alertVisible` resets `quietSince = nil`; the first quiet tick sets `quietSince = now`; subsequent quiet ticks enable `allowsCommands` iff `now - quietSince ≥ 0.15`. ∎

### I10. `SearchPresentation.matchRanges` Unicode Safety & Disjointness
- **Statement**: For any `text, query: String`, every range `r_i ∈ matchRanges(in: text, query: query)` satisfies `r_i.lowerBound < r_i.upperBound`, `r_i.upperBound ≤ r_{i+1}.lowerBound`, and aligns to composed character sequence boundaries (including multi-term queries after merging overlapping spans).
- **Proof**: Each token scans left-to-right expanding via `NSString.rangeOfComposedCharacterSequences` with strict forward progress `r.upperBound > cur`; multi-term spans are sorted by `lowerBound` and coalesced whenever `r.lowerBound ≤ last.upperBound`, guaranteeing strictly disjoint ascending ranges. ∎

### I11. Multi-Term AND, Prefix Filter & Syllable-Onset Pinyin Soundness
- **Statement**:
  1. Multi-term queries satisfy commutativity (`search("A B") == search("B A")`) and intersection monotonicity (`search("A B") == search("A") ∩ search("B")`).
  2. Every indexed Pinyin full string and initials string inserts its bigrams into `HotIndex.bigrams`, so any 2+ char ASCII Pinyin query has zero false negatives against the inverted bigram candidate set.
  3. Full Pinyin matches require `starts[pos] == 1` (syllable onset), preventing mid-syllable false positives (e.g., `"aiyi"` never matches `"克莱因蓝"` / `kelaiyinlan`), while initials matching requires `len ≥ 2` ASCII letters.
- **Proof**: Verified both algebraically via bigram coverage (`∀ b ∈ bigrams(t), slot ∈ bigrams[b]`) and differentially across 120 randomized queries in `PropertyTests.testProperty_DifferentialSearchHotIndexMatchesOracle` & `testProperty_MultiTermPinyinAndQuickPrefixSearchInvariants`. ∎

### I12. Pure Local Content Transformations (`ClipTransform`)
- **Statement**:
  1. Valid JSON round-trips identically under `pretty → minify` and `minify → pretty` is idempotent (`pretty(pretty(x)) == pretty(x)`).
  2. Valid UTF-8 strings (`|base64| ≥ 8`) satisfy `decodeBase64UTF8(encodeBase64(s)) == s`.
  3. Every valid `#RGB`/`#RRGGBB`/`#RRGGBBAA` color maps to bounded RGB (`0...255`) and HSL (`H ∈ [0,359]`, `S,L ∈ [0,100]`).
- **Proof**: Verified across randomized inputs in `PropertyTests.testProperty_ClipTransformsRoundTripsAndBounds`. ∎
