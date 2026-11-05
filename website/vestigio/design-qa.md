# FreePaste rename — 2026-10-30

Current scope: rename the native product and website to FreePaste; keep the approved paw, typography, bilingual behavior, audience, and existing deployment URL. Website header retains the visible FreePaste wordmark. The Mac status item stays paw-only.

- Updated titles, descriptions, ARIA/alt, visible copy, download names and checksum. New 1.3.0 native screenshot uses only an isolated demo library; no production history is in the image.
- Desktop 1440px Chinese/English and mobile 320px English checked. No page overflow, wordmark/action overlap or visible Vestigio text. Screenshot loads at 2240×1520. Dialog opens the new image; Escape closes it and returns focus.
- New screenshot 297,953 bytes (<350kB). app.js gzip 3,109→3,112 bytes; no new dependencies, remote fonts or background tasks. Image differs by +17,580 bytes from the old screenshot.
- New FreePaste 1.3.0 and old Vestigio 1.2.9 download URLs both served the exact expected local bytes. New SHA-256: `c88ba48007938f2f324613b351325eee4f8a4caddd7b8a29605fd385d75aa0d8`.
- Evidence: `qa/freepaste/desktop-zh.png`, `desktop-en.png`, `mobile-en.png`. Prior QA below is historical.

---

# Menu-bar scope correction (2026-10-23)

The user's clarification applies icon-only branding to the native Mac status item, not the website. Website header restores the paw plus the visible Vestigio wordmark. Typography and native screenshot refinement remain intact. Download updated to 1.2.9 / build 13; native build/signature/installation and DMG verification recorded in the parent project docs/TESTING.md. Prior "website only" and icon-only website-header notes below are historical.

Verified at 1440px Chinese and 320px English: visible wordmark, no page overflow, no overlap with language/download controls. Both download links target 1.2.9; actual local HTTP bytes match SHA-256 `4f5e8c169bc06f290ecab104dd8f7c3a9ed35c5b086a2472da6cab2e9e769a3e`. Evidence: `qa/type-screenshot/restored-wordmark-desktop.png` and `restored-wordmark-mobile.png`.

# Typography and native screenshot refinement

2026-10-23. Scope: website only. Current result: passed for the checks below. The native application and 1.2.8 DMG are unchanged.

## Changes

- Self-hosted Geist Sans replaces Manrope for headings/body; Chinese uses the system Chinese family. Headlines use medium weight, with separate Chinese/English sizes, line heights, spacing and paragraph widths. Monospace is reserved for shortcuts/checksums.
- Website header shows the paw only, with a localized accessible home label. Footer retains the product wordmark.
- The HTML clipboard demonstration is replaced by the real 1.2.8 library screenshot from the independent sample library. Main presentation crops only the system title strip in CSS; the dialog displays the unmodified source. The screenshot does not expose the user's clipboard history.
- Mobile keeps the entire screenshot composition. Clicking the screenshot or the caption button opens a native dialog, whose image can scroll on small screens. Escape, close button and backdrop dismiss it; focus returns to the exact opening control. Motion animates the dialog and respects reduced motion.

## Verification

- Desktop 1440px, tablet 820px, phone 390px and narrow phone 320px: no page-wide horizontal overflow. Images load correctly.
- English/Chinese copy, alt text, accessible labels and stored language verified. Header brand has no visible text. Geist loaded successfully in the browser.
- Image button and caption both open the dialog. Escape and close restore focus to their respective opener and restore page scrolling. Phone dialog horizontal scrolling verified via keyboard (scrollLeft 40).
- JavaScript syntax and git diff whitespace checks pass. Local asset paths, anchors and unique IDs checked. Current DMG served over local HTTP and matched SHA-256: `fc64c7e9621a8c33963c6eebde2b87568c9b1c2818b396b06665ca8177a9ef6a` (6,272,404 bytes).
- Screenshots in `qa/type-screenshot/`. Previous reference comparison is retained below as history; its old typography and interactive-demo statements do not describe this revision.
- OS-level reduced-motion setting and other browser engines were not separately toggled/tested this round. The English site intentionally shows the Chinese app screenshot, stated in the image alt text.

---

# Vestigio website — Kiro layout reproduction

Date: 2026-10-23. Scope: website only. Native app and DMG unchanged.

final result: passed

## Source and comparison

Reference: https://kiro.dev/ . Desktop CSS viewport 1440 × 1000; mobile 390 × 844. Captured actual source top screens through the browser. Source CSS supplied exact grid, spacing, color, radius, typography and breakpoint evidence in [source-css-evidence.md](qa/kiro-copy/source-css-evidence.md). The source page's DOM and full-page capture repeatedly timed out, so further source interaction states were not independently verified. The top-screen captures and CSS, rather than a reconstructed source mockup, are the comparison baseline.

- [Desktop comparison](qa/kiro-copy/comparison-desktop.png): source left, implementation right.
- [Mobile comparison](qa/kiro-copy/comparison-mobile.png): source left, implementation right.
- [Chinese desktop](qa/kiro-copy/implementation-desktop-zh.png), [Chinese mobile](qa/kiro-copy/implementation-mobile-zh.png).
- [Full implementation](qa/kiro-copy/implementation-desktop-full.png), [mobile page](qa/kiro-copy/implementation-mobile-full.png), [tablet page](qa/kiro-copy/implementation-tablet-full.png).
- [FAQ open](qa/kiro-copy/implementation-faq-open.png), [download/checksum](qa/kiro-copy/implementation-download.png), [demo paste](qa/kiro-copy/implementation-demo-paste.png).

The browser exported a smaller content bitmap for some implementation captures because of its scrollbar/view framing. Side-by-side images crop both source and implementation to their common top-left content bounds; neither is stretched. The CSS viewport override was the same for each pair.

## Visual assessment

| Area | Evidence and result |
| --- | --- |
| Overall structure | Black background, sticky floating header, left hero with right news rail, large lilac showcase, alternating feature rows, three columns, centered FAQ and large purple CTA follow the source structure. |
| Layout | Twelve-column hero, desktop left start at column 2, news rail at column 10 spanning 2, 24/40/48/80px responsive margins. Feature rows split 50/50. No horizontal overflow at 320, 390, 820, 1024 or 1440px. |
| Typography | 44–60px hero range, 1.1 line-height, 27–33px section headings and 19–20px hero body. Manrope replaces the unavailable proprietary rounded display font; Geist Mono is used for small labels and brand. Both are locally licensed assets. Text and language length differ intentionally. |
| Color and shape | #000, #9147ff, #c59eff, #19161d, #352f3d; 16px primary buttons, 48px desktop showcase and download fields, 32px feature panels. Purple button with white text is approximately 4.62:1. |
| Content and assets | Approved geometric paw logo, real macOS clipboard feature copy, no software screenshots. The interactive example uses four fictional clips and example.com, no private data. No Kiro image, logo, video, proprietary font, account or commercial content is redistributed. |
| Responsive behavior | Mobile buttons span the content width. The example switches to two card columns; tablet example sizing is automatic so controls are not clipped. Header has an icon-only download link at the narrowest width. |
| Accessibility | Native details/summary, keyboard focus indicators, pressed language states, localized labels, paste/copy live feedback and a skip link. Reduced-motion branches were reviewed statically; OS reduced-motion behavior was not toggled during this run. |

## Functional verification

- Chinese/English switching updates visible copy, document language/title/description, button pressed states and ARIA labels. Refresh preserves the selected language. No undefined ARIA labels after the final refresh.
- Example search by Safari yields its link. Enter pastes that link into the page-only output. Empty search disables paste; Reset restores four clips. The example never invokes the clipboard API. IME confirmation and focus restoration are covered by the demo behavior assertions.
- FAQ opens and reveals the macOS compatibility details. Version details expands; explicit checksum-copy click reports success.
- Anchor navigation works between hero, demo, features, local, FAQ, download and top. Both actual DMG download anchors point to the same existing file.
- Browser console had no application errors during the local interaction checks. JS syntax checks pass.
- All local HTML references and hash anchors resolve; IDs are unique.
- Actual local HTTP DMG bytes: 6,272,404. SHA-256: `fc64c7e9621a8c33963c6eebde2b87568c9b1c2818b396b06665ca8177a9ef6a`.

## Iteration record

The rejected orange variation had an oversized headline and the wrong button, spacing and rail proportions. It was replaced with the source's black/purple values and grid. The final pass reduced type size, narrowed the rail, aligned header margins, enlarged demo control text, fixed tablet clipping, handled Chinese IME Enter safely, restored keyboard focus, corrected English singular counts and refreshed versioned CSS/JS URLs. Pointer fill, icon and press effects use Motion; reduced motion has an immediate fill state.

There are no open P0/P1/P2 defects from this implementation pass. This is a branded layout reproduction with explicit font, product-content and interactive-example substitutions, not a claim of pixel-identical Kiro assets or complete reproduction of its unrelated product routes.
