# Vestigio installer

`scripts/package-dmg.sh` creates a Finder disk image with a 720 × 480 pt window,
real draggable application and Applications-folder icons, and bilingual guidance.
The quartz background, ink text, fine dividing rule and orange arrow follow the
app's visual palette. `scripts/make-dmg-background.swift` renders it at 2× using
AppKit text and vector shapes; it never draws fake icons over the real targets.

Build prerequisites are the same macOS command-line tools used for the app,
including Swift, Python 3, `SetFile`, and `hdiutil`. Packaging works offline.
`scripts/dmg-layout.py` imports pinned, unmodified Python wheels in
`scripts/vendor/`; each wheel contains its upstream license:

| Package | Version | License | SHA-256 |
| --- | --- | --- | --- |
| [ds-store](https://ds-store.readthedocs.io/en/latest/) | 1.3.3 | MIT | `b92a371efbf1b4ccce2a04d1ed13fceacc4736c81ba09cf5aefb74c088160a35` |
| [mac-alias](https://mac-alias.readthedocs.io/en/latest/) | 2.2.3 | MIT | `7362b521d2132ef92f606a37abfed5fcd849ceb2f28b6f9743e014b02af92f0d` |

The Finder metadata is written inside the mounted image so the background alias
uses the volume identity retained by the compressed image. The final image is
read-only and is verified by `hdiutil verify`. A read-back check validates icon
positions before conversion. Finder's `.DS_Store` format is undocumented by
Apple, so each release should also be opened and visually checked in Finder.
The volume name includes the version to avoid reusing earlier installer layouts.
If Finder is configured to prefer tabs, macOS may open the installer in an
existing tab and retain its window chrome; the background and drag targets are
still visible. Packaging does not change the user's global Finder preferences.

For a non-release packaging check, set `MICA_DMG=/tmp/Vestigio-layout-check.dmg`.
`MICA_OUTPUT` may point to another local build directory containing `Vestigio.app`.
An explicit `MICA_DMG` produces an adjacent `.sha256` file, leaving release
checksums untouched. The default path writes the usual `SHA256SUMS.txt`.
