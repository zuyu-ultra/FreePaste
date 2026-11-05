// Framework-free, deliberately selected runtime imports. Do not import lucide's
// full `icons` object: keeping this list explicit makes tree shaking effective.
// All page effects use raw transform/opacity keyframes. The mini WAAPI engine
// avoids persistent VisualElement styles and keeps CSS in control after cleanup.
import { animate } from "motion/mini";
import { hover, press, inView } from "motion";
import {
  createIcons, ArrowDown, ArrowUpRight, Search, ClipboardPaste, LockKeyhole,
  Plus, Minus, Check, Copy, ArrowUp,
} from "lucide";

const icons = Object.freeze({
  ArrowDown, ArrowUpRight, Search, ClipboardPaste, LockKeyhole,
  Plus, Minus, Check, Copy, ArrowUp,
});

export { animate, hover, press, inView, createIcons, icons };
