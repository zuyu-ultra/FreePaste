# Vestigio app icon

The approved 2026-10-22 artwork is a single geometric dog paw: three detached toe blocks and a broad clipped polygon pad, in black on a pale off-white macOS tile. It is flat and has no lettering. This replaces the folded V artwork.

- `Vestigio-Icon-Generated.png`: the exact approved built-in image_gen output, 1254 × 1254, with alpha; unchanged from the selected design.
- `Vestigio-Icon-1024.png`: production master, resampled to 1024 × 1024 while preserving alpha.
- `icon-prompt.txt`: the generation prompt for the approved asset.
- `Sources/Mica/UI/VestigioSymbol.swift`: matching vector template for the small menu-bar mark. It follows the same three-toe geometry without the app tile and adapts to light/dark menu bars.

`scripts/make-icon.swift` resamples the approved source into the master, `Resources/AppIcon.iconset`, and `Resources/Assets.xcassets/AppIcon.appiconset`. The build script runs `iconutil` to produce `Resources/AppIcon.icns`. The app UI uses the application icon, and the installer uses the same ICNS for its app and volume.

The app's warm-orange interface accent is unchanged. App and installer display names remain Vestigio. The bundle identifier, executable name, data/cache paths, and `.micabackup` extension preserve compatibility with existing installations.
