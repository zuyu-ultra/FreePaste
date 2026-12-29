// Framework-free open-source UI & micro-interaction runtime bundle:
// - motion (MIT): spring physics, scroll-linked animation, stagger, gestures
// - lenis (MIT): smooth inertial scrolling
// - number-flow (MIT): rolling odometer digit transitions (<number-flow>)
// - lucide (ISC): deliberately selected icon set
import { animate, spring, stagger, scroll, hover, press, inView } from "motion";
import Lenis from "lenis";
import "number-flow";
import {
  createIcons, ArrowDown, ArrowUpRight, Search, ClipboardPaste, LockKeyhole,
  Plus, Minus, Check, Copy, ArrowUp,
} from "lucide";

const icons = Object.freeze({
  ArrowDown, ArrowUpRight, Search, ClipboardPaste, LockKeyhole,
  Plus, Minus, Check, Copy, ArrowUp,
});

export {
  animate, spring, stagger, scroll, hover, press, inView,
  Lenis,
  createIcons, icons,
};
