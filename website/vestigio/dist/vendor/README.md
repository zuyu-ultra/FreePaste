# Self-hosted UI dependencies

This folder contains the production browser bundle. It makes no CDN imports and requires no React or runtime package installer. `ui.js` exports `animate`, `hover`, `press`, `inView`, `createIcons`, and the selected `icons` object.

Versions are pinned in the site package.json/package-lock.json. After `npm ci --ignore-scripts`, run `npm run build:vendor` from the site directory. The build verifies there are no external runtime imports or React modules and exactly ten Lucide icons; `manifest.json` records versions, compressed size, and checksum. Keep the `licenses/` directory and `ui.js.LEGAL.txt` with the bundle.

```js
import { animate, hover, press, inView, createIcons, icons } from "./vendor/ui.js";

createIcons({ icons, attrs: { "stroke-width": 1.6, "aria-hidden": "true" } });
// Markup: <i data-lucide="arrow-up-right" aria-hidden="true"></i>
```

Load the consuming application script with `type="module"`. `animate` comes from `motion/mini` (native Web Animations API). Animate raw CSS `transform` and `opacity` properties; do not use independent transform aliases such as `x`, `y`, or `scale`. Gesture helpers come from `motion`. Functions keep their original documented signatures. The application owns reduced-motion preferences, keyboard behavior, and accessible names for interactive controls.

Official sources:
- https://www.npmjs.com/package/lucide — https://lucide.dev/guide/lucide/getting-started
- https://www.npmjs.com/package/motion — https://motion.dev/docs/quick-start
- https://www.npmjs.com/package/esbuild — build tool only, not included in the browser runtime
