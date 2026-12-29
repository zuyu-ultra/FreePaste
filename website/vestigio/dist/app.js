import {
  animate, stagger, scroll, press, inView,
  Lenis,
  createIcons, icons
} from './vendor/ui.js';

const root = document.documentElement;
const motionPreference = matchMedia('(prefers-reduced-motion: reduce)');
const easeOut = [0.22, 1, 0.36, 1];
const crispSpring = { type: 'spring', stiffness: 420, damping: 32, mass: 0.9 };
const sheetSpring = { type: 'spring', stiffness: 390, damping: 34, mass: 0.95 };
const running = new Map();
const styled = new Set();

let language = root.dataset.language === 'en' ? 'en' : 'zh';
let inputMode = 'keyboard';
let drawerQuery = '';
let drawerIndex = 0;
let recordingEnabled = true;
let shortcutPreset = 'drawer';
let toastTimer = null;
let lenis = null;

const copy = {
  zh: {
    darkMode: '暗色模式',
    title: 'FreePaste — 复制过的，随时找回。',
    description: '给 Mac 的剪贴板，多一点记忆。文字、图片、链接保存在本机，需要时，用快捷键找回。',
    home: 'FreePaste · 首页',
    navigation: '主导航',
    language: '切换语言',
    download: '下载',
    previewMode: '预览模式',
    sidebar: '资料库侧栏',
    scopeList: '筛选范围',
    clearSearch: '清除搜索',
    viewMode: '视图切换',
    gridView: '网格视图',
    listView: '列表视图',
    typeFilter: '类型筛选',
    screenshotRegion: '放大资料库截图',
    fullScreenshot: '完整资料库截图，可滚动查看',
    library: 'FreePaste 资料库：文字、链接、图片、颜色和文件整齐保存在一起，左侧可按收藏夹整理。',
    overview: '最新动态',
    zoomControl: '缩放',
    shortcutMode: '快捷键切换',
    recordingToggle: '记录开关',
    retention: '保留时间选项',
    copy: '复制 SHA-256 校验值',
    quickDrawer: 'FreePaste 快捷抽屉',
    drawerResults: '剪贴板结果',
    copied: '校验值已复制。',
    failed: '请选中上方校验值，手动复制。',
    localLibrary: '本机资料库',
    paused: '已暂停记录',
    editor: '试写区', drawerSearch: '搜索剪贴板', clipPasted: '已粘贴到试写区',
    plainDemo: '已模拟纯文本粘贴 (⌥V)'
  },
  en: {
    darkMode: 'Dark mode',
    title: 'FreePaste — Copy it. Find it again.',
    description: 'A little more memory for your Mac. Keep text, images, and links on your Mac. Bring them back with a shortcut.',
    home: 'FreePaste · Home',
    navigation: 'Main navigation',
    language: 'Change language',
    download: 'Download',
    previewMode: 'Preview mode',
    sidebar: 'Library sidebar',
    scopeList: 'Scope filters',
    clearSearch: 'Clear search',
    viewMode: 'View mode',
    gridView: 'Grid view',
    listView: 'List view',
    typeFilter: 'Type filter',
    screenshotRegion: 'Enlarge the library screenshot',
    fullScreenshot: 'Full library screenshot, scroll to explore',
    library: 'The FreePaste library with text, links, images, colors, and files, organized into collections in the sidebar. The app is shown in Chinese with sample clips.',
    overview: 'What’s new',
    zoomControl: 'Zoom',
    shortcutMode: 'Shortcut preset',
    recordingToggle: 'Recording switch',
    retention: 'History retention options',
    copy: 'Copy SHA-256 checksum',
    quickDrawer: 'FreePaste quick drawer',
    drawerResults: 'Clipboard results',
    copied: 'Checksum copied.',
    failed: 'Select the checksum above and copy it manually.',
    localLibrary: 'Local library',
    paused: 'Recording paused',
    editor: 'Editor', drawerSearch: 'Search clipboard', clipPasted: 'Pasted into editor',
    plainDemo: 'Simulated plain-text paste (⌥V)'
  }
};

const samples = [
  {
    type: 'text',
    source: { zh: '备忘录', en: 'Notes' },
    time: { zh: '刚刚', en: 'Just now' },
    title: { zh: '把好想法留在手边', en: 'Keep good ideas close' },
    body: {
      zh: '做一个让人愿意每天打开的工具。\n细节应当安静，内容应当清晰。让复制、寻找和再次使用，自然地连接起来。',
      en: 'Build a tool worth opening every day.\nKeep the chrome quiet and the content crisp so copying and finding feel natural.'
    }
  },
  {
    type: 'link',
    source: { zh: 'Safari', en: 'Safari' },
    time: { zh: '8 分钟前', en: '8m ago' },
    title: { zh: 'Apple Human Interface Guidelines', en: 'Apple Human Interface Guidelines' },
    body: {
      zh: 'https://developer.apple.com/design/human-interface-guidelines',
      en: 'https://developer.apple.com/design/human-interface-guidelines'
    }
  },
  {
    type: 'image',
    source: { zh: 'Safari', en: 'Safari' },
    time: { zh: '12 分钟前', en: '12m ago' },
    title: { zh: 'Quiet landscapes · 视觉方向', en: 'Quiet landscapes' },
    ocr: 'MAKE SPACE FOR IDEAS',
    body: {
      zh: 'OCR：MAKE SPACE FOR IDEAS',
      en: 'OCR: MAKE SPACE FOR IDEAS'
    }
  },
  {
    type: 'color',
    source: { zh: 'Figma', en: 'Figma' },
    time: { zh: '16 分钟前', en: '16m ago' },
    title: { zh: '#1426E8', en: '#1426E8' },
    body: { zh: 'Klein Blue #1426E8', en: 'Klein Blue #1426E8' },
    copyText: { zh: '#1426E8', en: '#1426E8' }
  },
  {
    type: 'text',
    source: { zh: 'Finder', en: 'Finder' },
    time: { zh: '20 分钟前', en: '20m ago' },
    title: { zh: 'FreePaste — Brand notes.txt', en: 'FreePaste — Brand notes.txt' },
    body: { zh: 'FreePaste — Brand notes.txt', en: 'FreePaste — Brand notes.txt' },
    copyText: { zh: 'FreePaste — Brand notes.txt', en: 'FreePaste — Brand notes.txt' }
  },
  {
    type: 'text',
    source: { zh: 'Xcode', en: 'Xcode' },
    time: { zh: '24 分钟前', en: '24m ago' },
    title: { zh: 'SwiftUI · Observation', en: 'SwiftUI · Observation' },
    body: {
      zh: '@Observable\nfinal class Library {\n  var clips: [Clip] = []\n}',
      en: '@Observable\nfinal class Library {\n  var clips: [Clip] = []\n}'
    }
  }
];

const clips = [...samples];
const retentionData = {
  '7': { scale: 0.22, size: 14.2, label: '7d' },
  '30': { scale: 0.44, size: 48.6, label: '30d' },
  '90': { scale: 0.72, size: 118.4, label: '90d' },
  inf: { scale: 0.96, size: 342.0, label: '∞' }
};

createIcons({ icons, attrs: { 'stroke-width': 1.7, 'aria-hidden': 'true' } });

document.addEventListener('pointerdown', event => { if (event.pointerType) inputMode = 'pointer'; }, { passive: true, capture: true });
document.addEventListener('keydown', () => { inputMode = 'keyboard'; }, { capture: true });

/* NumberFlow odometer helper */
function setFlow(element, value, options = {}) {
  if (!element) return;
  if (typeof element.update === 'function') {
    if (options.format) element.format = options.format;
    if (options.suffix !== undefined) element.numberSuffix = options.suffix;
    if (options.respectMotionPreference === undefined) element.respectMotionPreference = true;
    element.update(value);
  } else {
    element.textContent = options.suffix ? `${value}${options.suffix}` : String(value);
  }
}

/* Smooth inertial scrolling via Lenis */
function initLenis() {
  if (motionPreference.matches || lenis) return;
  lenis = new Lenis({
    autoRaf: true,
    duration: 1.05,
    easing: t => Math.min(1, 1.001 - Math.pow(2, -10 * t)),
    smoothWheel: true,
    touchMultiplier: 1.4
  });
}

function destroyLenis() {
  if (!lenis) return;
  lenis.destroy();
  lenis = null;
}

initLenis();

/* Intercept in-page anchor links for silky Lenis scrolling */
document.querySelectorAll('a[href^="#"]').forEach(anchor => {
  anchor.addEventListener('click', event => {
    const id = anchor.getAttribute('href');
    if (!id || id === '#') return;
    if (id === '#top') {
      if (lenis && !motionPreference.matches) {
        event.preventDefault();
        lenis.scrollTo(0, { duration: 1.0 });
      }
      return;
    }
    const target = document.querySelector(id);
    if (target && lenis && !motionPreference.matches) {
      event.preventDefault();
      lenis.scrollTo(target, { offset: -76, duration: 0.95 });
    }
  });
});

function reset(element) {
  if (!element) return;
  const animation = running.get(element);
  if (animation) { animation.cancel(); running.delete(element); }
  element.style.removeProperty('transform');
  element.style.removeProperty('opacity');
  styled.delete(element);
}

function move(element, keyframes, options = {}, restore = true) {
  reset(element);
  if (motionPreference.matches || !element) return null;
  const animation = animate(element, keyframes, { duration: 0.24, ease: easeOut, ...options });
  running.set(element, animation);
  styled.add(element);
  animation.finished.then(() => {
    if (running.get(element) !== animation) return;
    running.delete(element);
    if (restore) reset(element);
  }, () => {});
  return animation;
}

function escapeHtml(text) {
  return String(text).replace(/[&<>"']/g, char => (
    { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]
  ));
}

function highlightText(text, query) {
  const needle = query.trim();
  if (!needle) return escapeHtml(text);
  const escaped = needle.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return text.split(new RegExp(`(${escaped})`, 'gi'))
    .map((part, i) => i % 2 ? `<mark class="hit">${escapeHtml(part)}</mark>` : escapeHtml(part))
    .join('');
}

async function copyToClipboard(text) {
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch {}
  try {
    const area = document.createElement('textarea');
    area.value = text;
    area.setAttribute('readonly', '');
    area.style.position = 'fixed';
    area.style.opacity = '0';
    document.body.appendChild(area);
    area.select();
    const ok = document.execCommand('copy');
    document.body.removeChild(area);
    return ok;
  } catch {
    return false;
  }
}

function showToast(message) {
  const toast = document.querySelector('[data-toast]');
  const text = document.querySelector('[data-toast-text]');
  if (!toast || !text) return;
  text.textContent = message;
  toast.hidden = false;
  clearTimeout(toastTimer);
  move(toast, { opacity: [0, 1], transform: ['translateY(14px) scale(0.92)', 'translateY(0px) scale(1)'] }, crispSpring, false);
  toastTimer = setTimeout(() => {
    if (motionPreference.matches) {
      toast.hidden = true;
      return;
    }
    const anim = move(toast, { opacity: [1, 0], transform: ['translateY(0px) scale(1)', 'translateY(8px) scale(0.95)'] }, { duration: 0.18 }, false);
    if (anim) {
      anim.finished.then(() => { toast.hidden = true; reset(toast); }, () => {});
    } else {
      toast.hidden = true;
    }
  }, 2200);
}

/* Sliding segmented thumb helper */
function positionThumb(container) {
  if (!container) return;
  const thumb = container.querySelector('.segmented-thumb');
  const active = container.querySelector('[aria-selected="true"], [aria-pressed="true"], [aria-checked="true"]');
  if (!thumb || !active) return;
  const offset = active.offsetLeft - 3;
  const width = active.offsetWidth;
  if (width === 0) return;
  thumb.style.width = `${width}px`;
  thumb.style.transform = `translateX(${offset}px)`;
}

function positionAllThumbs() {
  document.querySelectorAll('.segmented, .retention-control').forEach(positionThumb);
}

if ('ResizeObserver' in window) {
  const thumbObserver = new ResizeObserver(entries => {
    entries.forEach(entry => positionThumb(entry.target));
  });
  document.querySelectorAll('.segmented, .retention-control').forEach(el => thumbObserver.observe(el));
}

/* Sliding header nav underline */
const navContainer = document.querySelector('[data-nav]');
const navIndicator = document.querySelector('[data-nav-indicator]');
const navLinks = [...document.querySelectorAll('[data-nav-link]')];

function updateNavIndicator(activeLink) {
  if (!navIndicator || !navContainer) return;
  if (!activeLink) {
    navIndicator.style.opacity = '0';
    return;
  }
  const left = activeLink.offsetLeft + 12;
  const width = Math.max(0, activeLink.offsetWidth - 24);
  navIndicator.style.width = `${width}px`;
  navIndicator.style.transform = `translateX(${left}px)`;
  navIndicator.style.opacity = '1';
}

/* Bilingual sync */
function syncLanguage() {
  root.lang = language === 'zh' ? 'zh-CN' : 'en';
  root.dataset.language = language;
  const c = copy[language];
  document.title = c.title;
  document.querySelector('meta[property="og:title"]').content = c.title;
  document.querySelectorAll('meta[name="description"], meta[property="og:description"]').forEach(m => { m.content = c.description; });
  document.querySelectorAll('[data-aria]').forEach(el => {
    const val = c[el.dataset.aria];
    if (typeof val === 'string') el.setAttribute('aria-label', val);
  });
  document.querySelectorAll('[data-alt]').forEach(el => {
    const val = c[el.dataset.alt];
    if (typeof val === 'string') el.alt = val;
  });
  document.querySelectorAll('[data-placeholder-zh]').forEach(input => {
    input.placeholder = language === 'zh' ? input.dataset.placeholderZh : input.dataset.placeholderEn;
  });
  document.querySelectorAll('[data-set-language]').forEach(btn => {
    btn.setAttribute('aria-pressed', String(btn.dataset.setLanguage === language));
  });
  const status = document.querySelector('.copy-status');
  if (status && status.dataset.message) status.textContent = c[status.dataset.message];

  const recordingLabel = document.querySelector('[data-recording-label]');
  if (recordingLabel) {
    recordingLabel.innerHTML = `<span data-lang="zh">${recordingEnabled ? copy.zh.localLibrary : copy.zh.paused}</span><span data-lang="en" lang="en">${recordingEnabled ? copy.en.localLibrary : copy.en.paused}</span>`;
  }

  renderDrawer();
  requestAnimationFrame(() => {
    positionAllThumbs();
    updateNavIndicator(navLinks.find(l => l.classList.contains('is-current')) || null);
  });
}

document.querySelectorAll('[data-set-language]').forEach(button => {
  button.addEventListener('click', () => {
    if (button.dataset.setLanguage === language) return;
    language = button.dataset.setLanguage;
    try { localStorage.setItem('vestigio-language', language); } catch {}
    syncLanguage();
  });
});

/* Header scrolled state & scroll-spy */
const header = document.querySelector('[data-header]');
const scrollProgress = document.querySelector('[data-scroll-progress]');
const heroAmbient = document.querySelector('.hero-ambient');
const downloadGlow = document.querySelector('.download-glow');
const localCard = document.querySelector('.local-card');

function updateHeaderState() {
  const y = window.scrollY;
  header.classList.toggle('is-scrolled', y > 24);
  if (y < 140) {
    navLinks.forEach(l => l.classList.remove('is-current'));
    updateNavIndicator(null);
  }
}

window.addEventListener('scroll', updateHeaderState, { passive: true });
window.addEventListener('resize', () => {
  positionAllThumbs();
  updateNavIndicator(navLinks.find(l => l.classList.contains('is-current')) || null);
});

const sections = ['#features', '#local', '#faq']
  .map(sel => document.querySelector(sel))
  .filter(Boolean);

if ('IntersectionObserver' in window && sections.length) {
  const spy = new IntersectionObserver(entries => {
    const visible = entries.filter(e => e.isIntersecting).sort((a, b) => b.intersectionRatio - a.intersectionRatio)[0];
    if (!visible) return;
    const id = `#${visible.target.id}`;
    let current = null;
    navLinks.forEach(link => {
      const match = link.getAttribute('href') === id;
      link.classList.toggle('is-current', match);
      if (match) current = link;
    });
    updateNavIndicator(current);
  }, { rootMargin: '-28% 0px -56% 0px', threshold: [0.1, 0.4] });
  sections.forEach(s => spy.observe(s));
}

/* Scroll-linked micro-choreography via Motion scroll() */
if (!motionPreference.matches) {
  if (scrollProgress) {
    scroll(animate(scrollProgress, { scaleX: [0, 1] }, { ease: 'linear' }));
  }
  if (heroAmbient) {
    scroll(
      animate(heroAmbient, { y: [0, 110], opacity: [1, 0.3] }, { ease: 'linear' }),
      { offset: ['start start', '650px start'] }
    );
  }
  if (downloadGlow) {
    scroll(
      animate(downloadGlow, { y: [48, -22], opacity: [0.55, 1] }, { ease: 'linear' }),
      { target: document.querySelector('#download'), offset: ['start end', 'end end'] }
    );
  }
  if (localCard) {
    scroll(
      animate(localCard, { y: [18, -18] }, { ease: 'linear' }),
      { target: document.querySelector('#local'), offset: ['start end', 'end start'] }
    );
  }
}

/* Subtle pointer-tracking spotlight sheen */
document.querySelectorAll('[data-spotlight]').forEach(surface => {
  surface.addEventListener('pointermove', event => {
    if (event.pointerType === 'touch' || motionPreference.matches) return;
    const rect = surface.getBoundingClientRect();
    surface.style.setProperty('--mx', `${event.clientX - rect.left}px`);
    surface.style.setProperty('--my', `${event.clientY - rect.top}px`);
  }, { passive: true });
});

/* Subtle magnetic pull on primary CTAs & brand symbol */
function attachMagnetic(el, strength = 0.22) {
  el.addEventListener('pointermove', event => {
    if (event.pointerType === 'touch' || motionPreference.matches) return;
    const rect = el.getBoundingClientRect();
    const x = (event.clientX - (rect.left + rect.width / 2)) * strength;
    const y = (event.clientY - (rect.top + rect.height / 2)) * strength;
    animate(el, { x, y }, { duration: 0.2, ease: easeOut });
  });
  el.addEventListener('pointerleave', () => {
    if (motionPreference.matches) return;
    animate(el, { x: 0, y: 0 }, crispSpring);
  });
}

document.querySelectorAll('[data-magnetic]').forEach(el => attachMagnetic(el, 0.16));

/* First-screen clipboard demo */
const hero = document.querySelector('.hero');
const editor = document.querySelector('[data-editor]');
const drawer = document.querySelector('[data-quick-drawer]');
const drawerSearch = document.querySelector('[data-drawer-search]');
const drawerStrip = document.querySelector('[data-drawer-strip]');

function getDrawerClips() {
  const query = drawerQuery.trim().toLowerCase();
  return clips.filter(clip => [clip.title[language], clip.body[language], clip.source[language]]
    .some(value => value.toLowerCase().includes(query)));
}

// Start fading only once the whole drawer fits, including on short screens.
let heroHeight = hero.offsetHeight;
function syncDrawer() {
  const distance = scrollY - Math.max(0, heroHeight - innerHeight);
  const progress = Math.min(1, Math.max(0, (distance - 24) / (innerHeight * 0.52)));
  const fade = motionPreference.matches ? 0 : progress;
  if (Number(drawer.style.opacity || 1) === 1 - fade) return;
  drawer.style.opacity = 1 - fade;
  drawer.style.transform = 'translateY(' + (fade * 48) + 'px)';
  drawer.inert = fade === 1;
}
new ResizeObserver(() => {
  heroHeight = hero.offsetHeight;
  syncDrawer();
}).observe(hero);
window.addEventListener('resize', syncDrawer);
window.addEventListener('scroll', syncDrawer, { passive: true });
motionPreference.addEventListener('change', syncDrawer);

function selectClip(index) {
  drawerIndex = index;
  Array.from(drawerStrip.children).forEach((el, i) => {
    el.classList.toggle('is-active', i === index);
    el.setAttribute('aria-selected', String(i === index));
  });
}

function updateDrawerOverflow() {
  if (!drawerStrip) return;
  const hasMore = drawerStrip.scrollWidth - drawerStrip.clientWidth - drawerStrip.scrollLeft > 4;
  drawerStrip.classList.toggle('has-overflow-right', hasMore);
}

drawerStrip?.addEventListener('scroll', updateDrawerOverflow, { passive: true });
window.addEventListener('resize', updateDrawerOverflow);

function renderDrawer(shouldStagger = false) {
  const list = getDrawerClips();
  if (drawerIndex >= list.length) drawerIndex = Math.max(0, list.length - 1);
  drawerStrip.innerHTML = '';

  list.forEach((clip, index) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = `drawer-clip type-${clip.type}${index === drawerIndex ? ' is-active' : ''}`;
    btn.setAttribute('role', 'option');
    btn.setAttribute('aria-selected', String(index === drawerIndex));

    const preview = clip.type === 'image' ? clip.ocr : clip.body[language];
    btn.innerHTML = `
      <div>
        <div class="drawer-clip-title">${highlightText(clip.title[language], drawerQuery)}</div>
        <div class="drawer-clip-body">${highlightText(preview, drawerQuery)}</div>
      </div>
      <div class="drawer-clip-meta">
        <span>${escapeHtml(clip.source[language])}</span>
        <span>${escapeHtml(clip.time[language])}</span>
      </div>`;

    btn.addEventListener('mouseenter', () => selectClip(index));
    btn.addEventListener('focus', () => selectClip(index));
    btn.addEventListener('click', () => pasteFromDrawer(clip));
    drawerStrip.appendChild(btn);
  });

  if (shouldStagger && !motionPreference.matches && drawerStrip.children.length) {
    animate(
      drawerStrip.querySelectorAll('.drawer-clip'),
      { opacity: [0.001, 1], y: [14, 0] },
      { delay: stagger(0.03), ...crispSpring }
    );
  }

  if (!list.length) {
    drawerStrip.textContent = language === 'zh' ? '没有匹配的内容' : 'No matches';
  }
  drawerStrip.scrollLeft = 0;
  requestAnimationFrame(updateDrawerOverflow);
}

function pasteFromDrawer(clip) {
  const text = clip.ocr ?? (clip.type === 'color' ? clip.title[language] : clip.body[language]);
  editor.setRangeText(text, editor.selectionStart, editor.selectionEnd, 'end');
  editor.focus({ preventScroll: true });
  editor.dispatchEvent(new Event('input', { bubbles: true }));
  showToast(copy[language].clipPasted);
}

document.querySelector('[data-clear-editor]').addEventListener('click', () => {
  editor.value = '';
  editor.focus();
});

editor.addEventListener('copy', () => {
  const text = editor.value.slice(editor.selectionStart, editor.selectionEnd);
  if (!text.trim()) return;
  const value = { zh: text, en: text };
  clips.unshift({
    type: 'text', title: { zh: '试写区', en: 'Editor' }, body: value,
    source: { zh: '网页', en: 'Web' }, time: { zh: '刚刚', en: 'Just now' }
  });
  const historyLimit = 20;
  if (clips.length > samples.length + historyLimit) clips.splice(historyLimit, 1);
  drawerQuery = drawerSearch.value = '';
  drawerIndex = 0;
  renderDrawer(true);
});

function openDrawer() {
  const focusSearch = () => {
    syncDrawer();
    drawerSearch.focus({ preventScroll: true });
  };
  if (lenis) lenis.scrollTo(0, { onComplete: focusSearch });
  else {
    window.scrollTo({ top: 0, behavior: 'instant' });
    focusSearch();
  }
}

document.querySelectorAll('[data-open-drawer]').forEach(btn => btn.addEventListener('click', openDrawer));
drawerSearch?.addEventListener('input', () => {
  drawerQuery = drawerSearch.value;
  drawerIndex = 0;
  renderDrawer(false);
});

/* Mechanical Keycaps & Global Shortcut Listeners */
const keycapRack = document.querySelector('[data-keycap-rack]');

function pulseKeycap(btn) {
  btn.classList.remove('is-pulsing');
  void btn.offsetWidth;
  btn.classList.add('is-pulsing');
  setTimeout(() => btn.classList.remove('is-pulsing'), 460);
}

function renderKeycaps() {
  if (!keycapRack) return;
  const keys = shortcutPreset === 'drawer'
    ? [{ label: '⌘', key: 'Meta' }, { label: '⇧', key: 'Shift' }, { label: 'V', key: 'v' }]
    : [{ label: '⌥', key: 'Alt' }, { label: 'V', key: 'v' }];
  keycapRack.setAttribute('aria-label', shortcutPreset === 'drawer' ? 'Command Shift V' : 'Option V');
  keycapRack.innerHTML = keys.map(k => `<button type="button" class="keycap" data-key="${k.key}"><span>${k.label}</span></button>`).join('');

  keycapRack.querySelectorAll('.keycap').forEach(btn => {
    btn.addEventListener('click', () => {
      btn.classList.add('is-pressed');
      pulseKeycap(btn);
      setTimeout(() => btn.classList.remove('is-pressed'), 180);
      if (btn.dataset.key === 'v') {
        if (shortcutPreset === 'drawer') openDrawer();
        else showToast(copy[language].plainDemo);
      }
    });
  });

  if (!motionPreference.matches) {
    animate(
      keycapRack.querySelectorAll('.keycap'),
      { opacity: [0, 1], y: [10, 0], scale: [0.92, 1] },
      { delay: stagger(0.05), ...crispSpring }
    );
  }
}

document.querySelectorAll('[data-shortcut-preset]').forEach(btn => {
  btn.addEventListener('click', () => {
    shortcutPreset = btn.dataset.shortcutPreset;
    document.querySelectorAll('[data-shortcut-preset]').forEach(b => b.setAttribute('aria-pressed', String(b === btn)));
    positionThumb(btn.closest('.segmented'));
    renderKeycaps();
  });
});

renderKeycaps();

function matchPhysicalKey(event, keyName) {
  if (keyName === 'Meta') return event.key === 'Meta' || event.key === 'Control';
  if (keyName === 'Shift') return event.key === 'Shift';
  if (keyName === 'Alt') return event.key === 'Alt';
  return event.key.toLowerCase() === keyName;
}

document.addEventListener('keydown', event => {
  keycapRack?.querySelectorAll('.keycap').forEach(btn => {
    if (matchPhysicalKey(event, btn.dataset.key)) {
      if (!btn.classList.contains('is-pressed')) pulseKeycap(btn);
      btn.classList.add('is-pressed');
    }
  });

  if (event.isComposing || screenshotDialog.open) return;
  if (drawer.contains(event.target)) {
    const list = getDrawerClips();
    const searching = event.target === drawerSearch;
    if (event.key === 'Escape') {
      event.preventDefault();
      editor.focus();
      return;
    }
    if (searching && event.key === 'Enter' && list.length) {
      event.preventDefault();
      pasteFromDrawer(list[drawerIndex]);
      return;
    }
    const delta = { ArrowDown: 1, ArrowUp: -1, ArrowRight: 1, ArrowLeft: -1 }[event.key];
    if (delta && list.length && !(searching && drawerSearch.value && ['ArrowLeft', 'ArrowRight'].includes(event.key))) {
      event.preventDefault();
      selectClip((drawerIndex + delta + list.length) % list.length);
      const card = drawerStrip.children[drawerIndex];
      if (!searching) card.focus({ preventScroll: true });
      card.scrollIntoView({ block: 'nearest', inline: 'nearest' });
      return;
    }
  }

  if ((event.metaKey || event.ctrlKey) && event.shiftKey && event.key.toLowerCase() === 'v') {
    event.preventDefault();
    openDrawer();
  }
});

document.addEventListener('keyup', event => {
  keycapRack?.querySelectorAll('.keycap').forEach(btn => {
    if (matchPhysicalKey(event, btn.dataset.key)) btn.classList.remove('is-pressed');
  });
});

/* Local Privacy & Retention Simulator with NumberFlow rolling odometer */
const meterFill = document.querySelector('[data-meter-fill]');
const meterLabel = document.querySelector('[data-meter-label]');
const meterSize = document.querySelector('[data-meter-size]');
const recordingToggle = document.querySelector('[data-recording-toggle]');
const recordingDot = document.querySelector('[data-recording-dot]');

setFlow(meterSize, 48.6, {
  format: { minimumFractionDigits: 1, maximumFractionDigits: 1 },
  suffix: ' MB'
});

document.querySelectorAll('[data-retention]').forEach(btn => {
  btn.addEventListener('click', () => {
    const data = retentionData[btn.dataset.retention];
    if (!data) return;
    document.querySelectorAll('[data-retention]').forEach(b => b.setAttribute('aria-checked', String(b === btn)));
    positionThumb(btn.closest('.retention-control'));
    meterFill.style.transform = `scaleX(${data.scale})`;
    meterLabel.textContent = data.label;
    setFlow(meterSize, data.size, {
      format: { minimumFractionDigits: 1, maximumFractionDigits: 1 },
      suffix: ' MB'
    });
  });
});

recordingToggle?.addEventListener('click', () => {
  recordingEnabled = !recordingEnabled;
  recordingToggle.setAttribute('aria-checked', String(recordingEnabled));
  localCard?.classList.toggle('is-paused', !recordingEnabled);
  recordingDot?.classList.toggle('is-paused', !recordingEnabled);
  const lockIcon = document.querySelector('.local-lock-wrap > svg');
  if (lockIcon && !motionPreference.matches) {
    animate(lockIcon, { rotate: recordingEnabled ? [-10, 0] : [10, 0], scale: [1.18, 1] }, crispSpring);
  }
  const recordingLabel = document.querySelector('[data-recording-label]');
  if (recordingLabel) {
    recordingLabel.innerHTML = `<span data-lang="zh">${recordingEnabled ? copy.zh.localLibrary : copy.zh.paused}</span><span data-lang="en" lang="en">${recordingEnabled ? copy.en.localLibrary : copy.en.paused}</span>`;
  }
});

/* Smooth height animation for FAQ & Release Details accordions */
document.querySelectorAll('details.accordion-item').forEach(details => {
  const summary = details.querySelector('summary');
  const panel = details.querySelector('.detail-panel');
  if (!summary || !panel) return;
  let animating = null;

  summary.addEventListener('click', event => {
    if (motionPreference.matches || inputMode !== 'pointer') return;
    event.preventDefault();
    if (animating) { animating.cancel(); animating = null; }

    if (details.open) {
      const start = panel.offsetHeight;
      animating = panel.animate(
        [{ height: `${start}px`, opacity: 1 }, { height: '0px', opacity: 0 }],
        { duration: 220, easing: 'cubic-bezier(0.22, 1, 0.36, 1)' }
      );
      animating.finished.then(() => {
        details.open = false;
        animating = null;
      }, () => {});
    } else {
      details.open = true;
      const target = panel.scrollHeight;
      animating = panel.animate(
        [{ height: '0px', opacity: 0 }, { height: `${target}px`, opacity: 1 }],
        { duration: 260, easing: 'cubic-bezier(0.22, 1, 0.36, 1)' }
      );
      animating.finished.then(() => {
        animating = null;
      }, () => {});
    }
  });
});

/* Lightbox dialog with 100% / 160% zoom */
const screenshotDialog = document.querySelector('.screenshot-dialog');
const screenshotFull = document.querySelector('.screenshot-full');
const lightboxImg = document.querySelector('[data-lightbox-img]');
let screenshotOpener = null;
let priorOverflow = '';
let isZoomed = false;

function setZoom(zoomed) {
  isZoomed = zoomed;
  screenshotFull?.classList.toggle('is-zoomed', isZoomed);
  document.querySelectorAll('[data-zoom]').forEach(btn => {
    const active = (btn.dataset.zoom === 'detail') === isZoomed;
    btn.setAttribute('aria-pressed', String(active));
  });
  positionThumb(document.querySelector('.zoom-toggle'));
}

document.querySelectorAll('[data-zoom]').forEach(btn => {
  btn.addEventListener('click', () => setZoom(btn.dataset.zoom === 'detail'));
});
lightboxImg?.addEventListener('click', () => setZoom(!isZoomed));

document.querySelectorAll('.screenshot-open, .screenshot-trigger').forEach(button => {
  button.addEventListener('click', () => {
    screenshotOpener = button;
    priorOverflow = document.body.style.overflow;
    lenis?.stop();
    setZoom(false);
    screenshotDialog.showModal();
    document.body.style.overflow = 'hidden';
    requestAnimationFrame(positionAllThumbs);
    move(screenshotDialog, { opacity: [0, 1], y: [18, 0], scale: [0.97, 1] }, sheetSpring);
  });
});

screenshotDialog?.addEventListener('close', () => {
  reset(screenshotDialog);
  lenis?.start();
  document.body.style.overflow = priorOverflow;
  screenshotOpener?.focus({ preventScroll: true });
});

screenshotDialog?.addEventListener('click', event => {
  if (event.target !== screenshotDialog) return;
  const bounds = screenshotDialog.getBoundingClientRect();
  if (event.clientX < bounds.left || event.clientX > bounds.right || event.clientY < bounds.top || event.clientY > bounds.bottom) {
    screenshotDialog.close();
  }
});

/* Checksum Copy button with spring icon morph */
const copyButton = document.querySelector('.copy-button');
let copyResetTimer = null;
if (copyButton) {
  copyButton.disabled = false;
  copyButton.addEventListener('click', async () => {
    const status = document.querySelector('.copy-status');
    const checksum = document.querySelector('#checksum')?.textContent.trim() || '';
    const ok = await copyToClipboard(checksum);
    const message = ok ? 'copied' : 'failed';
    status.dataset.message = message;
    status.textContent = copy[language][message];
    if (ok) {
      copyButton.classList.add('is-copied');
      if (!motionPreference.matches) animate(copyButton, { scale: [0.9, 1.06, 1] }, crispSpring);
      clearTimeout(copyResetTimer);
      copyResetTimer = setTimeout(() => copyButton.classList.remove('is-copied'), 2000);
    }
  });
}

/* Staggered entrance & inView reveals via Motion */
if (!motionPreference.matches) {
  animate(
    '[data-intro]',
    { opacity: [0.001, 1], y: [14, 0] },
    { delay: stagger(0.065), duration: 0.56, ease: easeOut }
  );

  inView('[data-reveal]', el => {
    move(el, { opacity: [0.001, 1], y: [16, 0] }, { duration: 0.52 });
  }, { margin: '0px 0px -36px 0px' });

  inView('.quick-notes', el => {
    animate(el.querySelectorAll('.quick-note'), { opacity: [0.001, 1], y: [10, 0] }, { delay: stagger(0.07), duration: 0.44, ease: easeOut });
  });

  inView('.text-grid-columns', el => {
    animate(el.querySelectorAll('.cap-item'), { opacity: [0.001, 1], y: [14, 0] }, { delay: stagger(0.08), ...crispSpring });
  });

  inView('.faq-list', el => {
    animate(el.querySelectorAll('.accordion-item'), { opacity: [0.001, 1], y: [10, 0] }, { delay: stagger(0.07), duration: 0.42, ease: easeOut });
  });
}

press('.button, .copy-button, .header-download', (element, event) => {
  if (!event.pointerType || motionPreference.matches) return;
  move(element, { scale: [1, 0.96] }, { duration: 0.1 }, false);
  return () => move(element, { scale: [0.96, 1] }, crispSpring);
});

motionPreference.addEventListener('change', event => {
  if (event.matches) {
    destroyLenis();
    for (const el of [...styled]) reset(el);
  } else {
    initLenis();
  }
});

/* Initial sync */
syncLanguage();
updateHeaderState();
requestAnimationFrame(positionAllThumbs);
if (document.fonts && document.fonts.ready) {
  document.fonts.ready.then(positionAllThumbs);
}
