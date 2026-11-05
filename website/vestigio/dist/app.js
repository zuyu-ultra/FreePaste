import { animate, hover, press, inView, createIcons, icons } from './vendor/ui.js';

const root = document.documentElement;
const motionPreference = matchMedia('(prefers-reduced-motion: reduce)');
const easeOut = [0.22, 1, 0.36, 1];
const running = new Map();
const styled = new Set();
let language = root.dataset.language;
let inputMode = 'keyboard';

const copy = {
  zh: {
    title: 'FreePaste — 复制过的，随时找回。',
    description: '给 Mac 的剪贴板，多一点记忆。文字、图片、链接保存在本机，需要时，用快捷键找回。',
    home: 'FreePaste · 首页', screenshotRegion: '放大资料库截图', fullScreenshot: '完整资料库截图，可滚动查看', library: 'FreePaste 资料库：文字、链接、图片、颜色和文件整齐保存在一起，左侧可按收藏夹整理。', download: '下载', overview: '最新动态', navigation: '主导航', language: '切换语言', features: '产品功能', retention: '保留时间选项', copy: '复制 SHA-256 校验值',
    copied: '校验值已复制。', failed: '请选中上方校验值，手动复制。'
  },
  en: {
    title: 'FreePaste — Copy it. Find it again.',
    description: 'A little more memory for your Mac. Keep text, images, and links on your Mac. Bring them back with a shortcut.',
    home: 'FreePaste · Home', screenshotRegion: 'Enlarge the library screenshot', fullScreenshot: 'Full library screenshot, scroll to explore', library: 'The FreePaste library with text, links, images, colors, and files, organized into collections in the sidebar. The app is shown in Chinese with sample clips.', download: 'Download', overview: 'What’s new', navigation: 'Main navigation', language: 'Change language', features: 'Features', retention: 'History retention options', copy: 'Copy SHA-256 checksum',
    copied: 'Checksum copied.', failed: 'Select the checksum above and copy it manually.'
  }
};

createIcons({ icons, attrs: { 'stroke-width': 1.6, 'aria-hidden': 'true' } });
document.addEventListener('pointerdown', event => { if (event.pointerType) inputMode = 'pointer'; }, { passive: true, capture: true });
document.addEventListener('keydown', () => { inputMode = 'keyboard'; }, { capture: true });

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
  if (motionPreference.matches) return;
  const animation = animate(element, keyframes, { duration: 0.2, ease: easeOut, ...options });
  running.set(element, animation);
  styled.add(element);
  animation.finished.then(() => {
    if (running.get(element) !== animation) return;
    running.delete(element);
    if (restore) reset(element);
  }, () => { /* Replaced pointer animations may be cancelled before finishing. */ });
}

function syncLanguage() {
  root.lang = language === 'zh' ? 'zh-CN' : 'en';
  root.dataset.language = language;
  document.title = copy[language].title;
  document.querySelector('meta[property="og:title"]').content = copy[language].title;
  document.querySelectorAll('meta[name="description"], meta[property="og:description"]').forEach(meta => { meta.content = copy[language].description; });
  document.querySelectorAll('[data-aria]').forEach(element => { element.setAttribute('aria-label', copy[language][element.dataset.aria]); });
  document.querySelectorAll('[data-alt]').forEach(element => { element.alt = copy[language][element.dataset.alt]; });
  document.querySelectorAll('[data-set-language]').forEach(button => { button.setAttribute('aria-pressed', String(button.dataset.setLanguage === language)); });
  const status = document.querySelector('.copy-status');
  if (status.dataset.message) status.textContent = copy[language][status.dataset.message];
}

syncLanguage();
const indicator = document.querySelector('.language-indicator');
document.querySelectorAll('[data-set-language]').forEach(button => {
  button.addEventListener('click', () => {
    if (button.dataset.setLanguage === language) return;
    const from = getComputedStyle(indicator).transform;
    reset(indicator);
    language = button.dataset.setLanguage;
    syncLanguage();
    try { localStorage.setItem('vestigio-language', language); } catch {}
    if (inputMode === 'pointer') {
      move(indicator, { transform: [from, getComputedStyle(indicator).transform] }, { duration: 0.22 });
    }
  });
});

if (!motionPreference.matches) {
  document.querySelectorAll('[data-intro]').forEach((element, index) => {
    move(element, { opacity: [0, 1], transform: ['translateY(8px)', 'none'] }, { duration: 0.5, delay: Math.min(index * 0.045, 0.18) });
  });
  inView('[data-reveal]', element => {
    move(element, { opacity: [0, 1], transform: ['translateY(10px)', 'none'] }, { duration: 0.45 });
  }, { margin: '0px 0px -24px 0px' });
}

document.querySelectorAll('.button').forEach(button => {
  const fill = document.createElement('span');
  fill.className = 'button-fill';
  fill.setAttribute('aria-hidden', 'true');
  button.prepend(fill);
});
hover('.button, .text-link, .header-download, .back-top, .aside-note', element => {
  if (motionPreference.matches) return;
  const icon = element.querySelector('svg');
  const fill = element.querySelector('.button-fill');
  if (fill) move(fill, { opacity: [getComputedStyle(fill).opacity, 1] }, { duration: 0.2 }, false);
  if (icon) {
    const target = icon.classList.contains('lucide-arrow-up-right') ? 'translate(2px, -2px)' : `translateY(${element.classList.contains('back-top') ? -2 : 2}px)`;
    move(icon, { transform: [getComputedStyle(icon).transform, target] }, { duration: 0.18 }, false);
  }
  return () => {
    if (icon) move(icon, { transform: [getComputedStyle(icon).transform, 'none'] }, { duration: 0.18 });
    if (fill) move(fill, { opacity: [getComputedStyle(fill).opacity, 0] }, { duration: 0.18 });
  };
});
press('.button, .copy-button', (element, event) => {
  if (!event.pointerType || motionPreference.matches) return;
  move(element, { transform: [getComputedStyle(element).transform, 'scale(0.975)'] }, { duration: 0.12 }, false);
  return () => move(element, { transform: [getComputedStyle(element).transform, 'none'] }, { duration: 0.16 });
});

document.querySelectorAll('details').forEach(details => {
  details.addEventListener('toggle', () => {
    const icon = details.querySelector('summary svg');
    const panel = details.querySelector('.detail-content');
    if (!icon || !panel) return;
    reset(icon);
    reset(panel);
    if (inputMode !== 'pointer' || motionPreference.matches) return;
    move(icon, { transform: details.open ? ['rotate(0deg)', 'rotate(45deg)'] : ['rotate(45deg)', 'rotate(0deg)'] }, { duration: 0.18 });
    if (details.open) move(panel, { opacity: [0, 1], transform: ['translateY(3px)', 'none'] }, { duration: 0.2 });
  });
});

const copyButton = document.querySelector('.copy-button');
copyButton.disabled = false;
copyButton.addEventListener('click', async () => {
  const status = document.querySelector('.copy-status');
  let message = 'copied';
  try { await navigator.clipboard.writeText(document.querySelector('#checksum').textContent.trim()); }
  catch { message = 'failed'; }
  status.dataset.message = message;
  status.textContent = copy[language][message];
});

motionPreference.addEventListener('change', event => {
  if (!event.matches) return;
  for (const element of [...styled]) reset(element);
});

// Native dialog gives Escape dismissal, focus trapping, and focus return.
const screenshotDialog = document.querySelector('.screenshot-dialog');
let screenshotOpener = null;
let priorOverflow = '';
document.querySelectorAll('.screenshot-open, .screenshot-trigger').forEach(button => button.addEventListener('click', () => {
  screenshotOpener = button;
  priorOverflow = document.body.style.overflow;
  screenshotDialog.showModal();
  document.body.style.overflow = 'hidden';
  move(screenshotDialog, { opacity: [0, 1], transform: ['translateY(6px)', 'none'] }, { duration: 0.2 });
}));
screenshotDialog.addEventListener('close', () => {
  reset(screenshotDialog);
  document.body.style.overflow = priorOverflow;
  screenshotOpener?.focus({ preventScroll: true });
});
screenshotDialog.addEventListener('click', event => {
  if (event.target !== screenshotDialog) return;
  const bounds = screenshotDialog.getBoundingClientRect();
  if (event.clientX < bounds.left || event.clientX > bounds.right || event.clientY < bounds.top || event.clientY > bounds.bottom) screenshotDialog.close();
});
