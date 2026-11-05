'use strict';

(() => {
  const $ = (id) => document.getElementById(id);
  const HISTORY_KEY = 'tingao.transcripts.v1';
  const labels = { manual_subtitles: '人工字幕', auto_subtitles: '自动字幕', whisper: 'Whisper 转写' };
  let sourceType = 'url';
  let currentResult = null;
  let currentHistoryKey = null;
  let viewMode = 'paragraph';
  let isBusy = false;
  let currentJobId = null;
  let pollTimer = null;
  let toastTimer = null;
  let copyTimer = null;
  let history = readHistory();
  let maxUploadMb = 250;
  let whisperAvailable = null;
  let pollFailures = 0;
  let resumePending = false;

  function readHistory() {
    try {
      const stored = JSON.parse(localStorage.getItem(HISTORY_KEY) || '[]');
      return Array.isArray(stored) ? stored.filter((item) => item && item.result && Array.isArray(item.result.segments)).slice(0, 12) : [];
    } catch (_) { return []; }
  }

  function persistHistory() {
    try {
      localStorage.setItem(HISTORY_KEY, JSON.stringify(history));
      return true;
    } catch (_) {
      while (history.length > 1) {
        history.pop();
        try { localStorage.setItem(HISTORY_KEY, JSON.stringify(history)); return true; } catch (_) { /* Try a smaller history. */ }
      }
      return false;
    }
  }

  function showToast(message) {
    $('toast').textContent = message;
    $('toast').hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { $('toast').hidden = true; }, 3000);
  }

  function formatTime(seconds, forceHours = false) {
    const value = Math.max(0, Math.floor(Number(seconds) || 0));
    const h = Math.floor(value / 3600);
    const m = Math.floor((value % 3600) / 60);
    const s = value % 60;
    return h || forceHours ? `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}` : `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
  }

  function durationLabel(seconds) {
    const value = Math.max(0, Math.round(Number(seconds) || 0));
    return value >= 3600 ? `${Math.floor(value / 3600)} 小时 ${Math.floor(value % 3600 / 60)} 分钟` : value >= 60 ? `${Math.floor(value / 60)} 分 ${value % 60} 秒` : `${value} 秒`;
  }

  function joinText(left, right) {
    if (!left) return right;
    if (!right) return left;
    const a = left.slice(-1);
    const b = right[0];
    return left + (/\s/.test(a) || /\s/.test(b) || /[\u2e80-\u9fff\u3040-\u30ff\uac00-\ud7af]/.test(a) || /^[，。！？、；：）】》,.!?;:]/.test(b) ? '' : ' ') + right;
  }

  function paragraphs(segments) {
    const output = [];
    let block = null;
    for (const segment of segments) {
      const text = String(segment.text || '').trim();
      if (!text) continue;
      if (!block) block = { start: Number(segment.start) || 0, text: '' };
      block.text = joinText(block.text, text);
      const elapsed = (Number(segment.start) || 0) + (Number(segment.duration) || 0) - block.start;
      if (block.text.length >= 540 || (elapsed >= 30 && /[。！？.!?]["”』」)]?$/.test(text)) || elapsed >= 65) {
        output.push(block);
        block = null;
      }
    }
    if (block) output.push(block);
    return output;
  }

  function safeSourceUrl(value) {
    try {
      const url = new URL(value);
      return url.protocol === 'https:' || url.protocol === 'http:' ? url.href : null;
    } catch (_) { return null; }
  }

  function timestampUrl(seconds) {
    if (!currentResult || !currentResult.video_id || !/^[\w-]{11}$/.test(currentResult.video_id)) return null;
    return `https://www.youtube.com/watch?v=${encodeURIComponent(currentResult.video_id)}&t=${Math.floor(Math.max(0, seconds))}s`;
  }

  function highlightedText(parent, value, query) {
    if (!query) { parent.textContent = value; return 0; }
    const lower = value.toLocaleLowerCase();
    const needle = query.toLocaleLowerCase();
    let cursor = 0;
    let at = lower.indexOf(needle);
    let count = 0;
    while (at !== -1) {
      parent.append(document.createTextNode(value.slice(cursor, at)));
      const mark = document.createElement('mark');
      mark.textContent = value.slice(at, at + query.length);
      parent.append(mark);
      cursor = at + query.length;
      count++;
      at = lower.indexOf(needle, cursor);
    }
    parent.append(document.createTextNode(value.slice(cursor)));
    return count;
  }

  function renderTranscript() {
    if (!currentResult) return;
    const container = $('transcript-content');
    const query = $('transcript-search').value.trim();
    const timestamps = $('show-timestamps').checked;
    const blocks = viewMode === 'paragraph' ? paragraphs(currentResult.segments) : currentResult.segments;
    const fragment = document.createDocumentFragment();
    let totalMatches = 0;
    let visibleBlocks = 0;
    container.classList.toggle('timeline', viewMode === 'timeline');
    for (const block of blocks) {
      const value = String(block.text || '').trim();
      if (!value || (query && !value.toLocaleLowerCase().includes(query.toLocaleLowerCase()))) continue;
      visibleBlocks++;
      const row = document.createElement('div');
      row.className = 'transcript-block' + (timestamps ? '' : ' without-timestamps');
      if (timestamps) {
        const link = timestampUrl(Number(block.start) || 0);
        const stamp = document.createElement(link ? 'a' : 'span');
        stamp.className = 'transcript-time';
        stamp.textContent = formatTime(block.start, currentResult.duration >= 3600);
        if (link) {
          stamp.href = link;
          stamp.target = '_blank';
          stamp.rel = 'noopener noreferrer';
          stamp.setAttribute('aria-label', `在 YouTube 打开 ${formatTime(block.start)}`);
        }
        row.append(stamp);
      }
      const text = document.createElement('p');
      text.className = 'transcript-text';
      totalMatches += highlightedText(text, value, query);
      row.append(text);
      fragment.append(row);
    }
    container.replaceChildren(fragment);
    $('no-search-results').hidden = visibleBlocks > 0 || !query;
    $('search-count').textContent = query ? `${totalMatches} 处匹配` : '';
  }

  function renderResult(result, key = null, scroll = false) {
    currentResult = result;
    currentHistoryKey = key;
    $('empty-state').hidden = true;
    $('result-view').hidden = false;
    $('source-badge').textContent = labels[result.source] || '文字稿';
    $('result-language').textContent = result.language || result.language_code || '语言未标注';
    $('result-duration').textContent = durationLabel(result.duration);
    $('result-title').textContent = result.title || '未命名文字稿';
    $('result-author').textContent = result.author || '本地音视频';
    const link = safeSourceUrl(result.source_url);
    $('source-link').hidden = !link;
    if (link) $('source-link').href = link;
    else $('source-link').removeAttribute('href');
    const characters = result.segments.reduce((count, segment) => count + String(segment.text || '').replace(/\s/g, '').length, 0);
    $('transcript-count').textContent = `${characters.toLocaleString()} 字符`;
    $('document-label').textContent = `${result.segments.length.toLocaleString()} 个片段 · 已完成`;
    $('transcript-search').value = '';
    closeExport();
    renderTranscript();
    renderHistory();
    if (scroll) $('transcript-heading').scrollIntoView({ behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth', block: 'start' });
  }

  function renderHistory() {
    const list = $('history-list');
    const fragment = document.createDocumentFragment();
    if (!history.length) {
      const empty = document.createElement('p');
      empty.className = 'history-empty';
      empty.append(document.createTextNode('还没有文字稿'), document.createElement('br'));
      const hint = document.createElement('span');
      hint.textContent = '完成的转写会留在这里';
      empty.append(hint);
      fragment.append(empty);
    }
    for (const item of history) {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'history-item' + (currentHistoryKey === item.key ? ' selected' : '');
      button.setAttribute('aria-label', `打开文字稿：${item.result.title || '未命名文字稿'}`);
      button.title = item.result.title || '未命名文字稿';
      const title = document.createElement('span');
      title.className = 'history-item-title';
      title.textContent = item.result.title || '未命名文字稿';
      const meta = document.createElement('span');
      meta.className = 'history-item-meta';
      const date = new Date(item.savedAt);
      const dateLabel = Number.isNaN(date.getTime()) ? '' : `${String(date.getMonth() + 1).padStart(2, '0')}.${String(date.getDate()).padStart(2, '0')}`;
      meta.textContent = `${dateLabel}  /  ${formatTime(item.result.duration)}  /  ${labels[item.result.source] || '文字稿'}`;
      button.append(title, meta);
      button.addEventListener('click', () => renderResult(item.result, item.key, true));
      fragment.append(button);
    }
    list.replaceChildren(fragment);
    $('clear-history').hidden = !history.length;
  }

  function saveResult(result) {
    const key = `${result.video_id || 'local'}-${result.created_at || Date.now()}`;
    history = history.filter((item) => item.key !== key);
    history.unshift({ key, result, savedAt: new Date().toISOString() });
    history = history.slice(0, 12);
    if (!persistHistory()) showToast('文字稿已生成；浏览器存储空间不足，最近记录未能保存。');
    return key;
  }

  function setSource(type) {
    if (isBusy) return;
    sourceType = type;
    for (const name of ['url', 'file']) {
      const active = type === name;
      $(`${name}-tab`).classList.toggle('active', active);
      $(`${name}-tab`).setAttribute('aria-selected', String(active));
      $(`${name}-tab`).tabIndex = active ? 0 : -1;
      $(`${name}-panel`).hidden = !active;
    }
    $('mode-option').hidden = type === 'file';
    $('error-box').hidden = true;
    updateHint();
  }

  function updateHint() {
    if (sourceType === 'file') {
      $('hint-copy').textContent = whisperAvailable === false ? '本地文件使用 Whisper 转写。当前尚未安装语音转写依赖，请先按 README 完成安装。' : '本地文件使用本机 Whisper 转写；首次使用会联网下载模型。';
    } else if ($('transcribe-mode').value === 'subtitles') {
      $('hint-copy').textContent = '只提取现成字幕；无可用字幕时会给出提示。';
    } else if ($('transcribe-mode').value === 'whisper') {
      $('hint-copy').textContent = whisperAvailable === false ? '当前尚未安装 Whisper 依赖，请先按 README 完成安装，或选择仅提取字幕。' : '下载视频音轨并在本机转写；首次使用会联网下载模型。';
    } else {
      $('hint-copy').textContent = whisperAvailable === false ? '优先读取现成字幕。本机尚未安装 Whisper，无字幕视频需先安装语音转写依赖。' : '优先读取现成字幕，通常更快；没有字幕时使用本机 Whisper。';
    }
  }

  function setBusy(busy) {
    isBusy = busy;
    for (const id of ['submit-url', 'submit-file', 'url-tab', 'file-tab', 'video-url', 'media-file', 'transcribe-mode', 'language', 'whisper-model', 'retry-button']) $(id).disabled = busy;
    $('transcribe-form').setAttribute('aria-busy', String(busy));
    $('submit-url').querySelector('span').textContent = busy ? '处理中…' : '生成文字稿';
    $('submit-file').querySelector('span').textContent = busy ? '处理中…' : '开始转写';
  }

  function showError(error, retry = true) {
    const detail = error && typeof error === 'object' ? error : { message: String(error || '处理失败') };
    $('error-title').textContent = detail.message || '处理失败，请稍后重试。';
    $('error-hint').textContent = detail.hint || '';
    $('error-hint').hidden = !detail.hint;
    $('retry-button').hidden = !retry;
    $('error-box').hidden = false;
  }

  async function parseResponse(response) {
    let body;
    try { body = await response.json(); } catch (_) { throw { message: '本机服务返回了无法读取的响应。', hint: '检查启动终端中的日志，然后重试。' }; }
    if (!response.ok) {
      const detail = body.detail || body.error || body;
      if (Array.isArray(detail)) throw { message: '输入信息未能通过检查。', hint: detail.map((item) => item.msg || '').filter(Boolean).join('；') };
      throw typeof detail === 'string' ? { message: detail } : detail;
    }
    return body;
  }

  function progress(job) {
    const value = Math.max(0, Math.min(100, Number(job.progress) || 0));
    const labels = { queued: '排队中', running: '正在整理你的文字稿', completed: '文字稿已就绪', failed: '本次转写未完成' };
    $('job-label').textContent = labels[job.status] || '正在准备';
    $('job-message').textContent = job.message || '正在处理，请稍候…';
    $('job-percent').textContent = value > 0 && value < 100 ? `${Math.round(value)}%` : '';
    $('job-progress').style.width = `${value}%`;
    $('progress-track').classList.toggle('indeterminate', value === 0);
    $('job-status').hidden = false;
  }

  function finishWithError(error) {
    clearTimeout(pollTimer);
    setBusy(false);
    $('job-status').hidden = true;
    showError(error);
  }

  async function pollJob() {
    if (!currentJobId || !isBusy) return;
    try {
      const response = await fetch(`/api/jobs/${encodeURIComponent(currentJobId)}`, { cache: 'no-store' });
      const job = await parseResponse(response);
      pollFailures = 0;
      progress(job);
      if (job.status === 'completed') {
        if (!job.result || !Array.isArray(job.result.segments) || !job.result.segments.length) {
          finishWithError({ message: '任务完成，但没有得到可用的文字片段。', hint: '可尝试更换提取方式，或确认音视频包含清晰语音。' });
          return;
        }
        const key = saveResult(job.result);
        renderResult(job.result, key, true);
        setBusy(false);
        $('job-status').hidden = true;
        showToast('文字稿已生成，可以开始阅读与导出。');
        return;
      }
      if (job.status === 'failed') {
        finishWithError(job.error || { message: job.message || '转写失败，请重试。' });
        return;
      }
      pollTimer = setTimeout(pollJob, 1100);
    } catch (error) {
      pollFailures++;
      if (pollFailures < 5) {
        $('job-message').textContent = '连接暂时中断，正在重新连接本机服务…';
        pollTimer = setTimeout(pollJob, 1800 * pollFailures);
      } else {
        resumePending = true;
        finishWithError({ message: error.message || '无法连接本机服务。', hint: error.hint || '请确认启动终端仍在运行。服务恢复后可点击重试，继续查看原任务。' });
      }
    }
  }

  async function submitJob(event) {
    if (event) event.preventDefault();
    if (isBusy) return;
    $('error-box').hidden = true;
    resumePending = false;
    const language = $('language').value;
    const model = $('whisper-model').value;
    let request;
    if (sourceType === 'url') {
      const url = $('video-url').value.trim();
      if (!url) { showError({ message: '先放入一个 YouTube 视频链接。' }, false); $('video-url').focus(); return; }
      if (!/^[\w-]{11}$/.test(url)) {
        let parsed;
        try { parsed = new URL(/^[a-z][a-z\d+.-]*:\/\//i.test(url) ? url : `https://${url}`); }
        catch (_) { showError({ message: '这个链接看起来不完整。', hint: '请粘贴 YouTube 视频链接，或输入 11 位视频 ID。' }, false); $('video-url').focus(); return; }
        const acceptedHosts = new Set(['youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com', 'youtu.be', 'www.youtu.be', 'youtube-nocookie.com', 'www.youtube-nocookie.com']);
        if (!['http:', 'https:'].includes(parsed.protocol) || !acceptedHosts.has(parsed.hostname.toLowerCase())) {
          showError({ message: '请使用 YouTube 视频链接或视频 ID。', hint: '支持 youtube.com/watch、youtu.be、Shorts 与直播回放链接。' }, false); $('video-url').focus(); return;
        }
      }
      request = { url: '/api/jobs', options: { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ url, language, model, mode: $('transcribe-mode').value }) } };
    } else {
      const file = $('media-file').files[0];
      if (!file) { showError({ message: '先选择一个音频或视频文件。' }, false); $('media-file').focus(); return; }
      if (file.size > maxUploadMb * 1024 * 1024) { showError({ message: `文件超过 ${maxUploadMb} MB。`, hint: '请压缩音视频，或剪成较短片段后再试。' }, false); return; }
      const body = new FormData();
      body.append('file', file);
      body.append('language', language);
      body.append('model', model);
      request = { url: '/api/jobs/upload', options: { method: 'POST', body } };
    }
    setBusy(true);
    progress({ status: 'queued', progress: 0, message: sourceType === 'file' ? '正在上传本地文件…' : '正在提交视频链接…' });
    try {
      const data = await parseResponse(await fetch(request.url, request.options));
      if (!data.id) throw { message: '本机服务没有返回任务编号。' };
      currentJobId = data.id;
      pollFailures = 0;
      await pollJob();
    } catch (error) {
      finishWithError({ message: error.message || '无法连接本机服务。', hint: error.hint || '请确认工具已启动，再重试。' });
    }
  }

  function plainText(withTimestamps = $('show-timestamps').checked) {
    const blocks = paragraphs(currentResult.segments);
    return blocks.map((block) => `${withTimestamps ? `[${formatTime(block.start, currentResult.duration >= 3600)}] ` : ''}${block.text}`).join('\n\n');
  }

  function srtTime(seconds) {
    const millis = Math.max(0, Math.round((Number(seconds) || 0) * 1000));
    return `${formatTime(Math.floor(millis / 1000), true)},${String(millis % 1000).padStart(3, '0')}`;
  }

  function exportFile(format) {
    if (!currentResult) return;
    let content;
    if (format === 'srt') {
      content = currentResult.segments.map((segment, index) => `${index + 1}\n${srtTime(segment.start)} --> ${srtTime((Number(segment.start) || 0) + Math.max(0.01, Number(segment.duration) || 0.01))}\n${String(segment.text || '').trim()}\n`).join('\n');
    } else if (format === 'md') {
      const title = String(currentResult.title || '文字稿').replace(/[\r\n]+/g, ' ');
      const meta = [currentResult.author, currentResult.language, durationLabel(currentResult.duration)].filter(Boolean).join(' · ');
      content = `# ${title}\n\n${meta}\n\n` + (safeSourceUrl(currentResult.source_url) ? `来源：${safeSourceUrl(currentResult.source_url)}\n\n` : '') + plainText() + '\n';
    } else {
      content = `${currentResult.title || '文字稿'}\n\n${plainText()}\n`;
    }
    const blob = new Blob(['\uFEFF', content], { type: format === 'srt' ? 'application/x-subrip;charset=utf-8' : 'text/plain;charset=utf-8' });
    const href = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = href;
    link.download = `${String(currentResult.title || '听稿文字稿').replace(/[<>:"/\\|?*\x00-\x1F]/g, '_').slice(0, 120)}.${format}`;
    document.body.append(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(href), 1000);
    closeExport();
    showToast(`已导出 ${format.toUpperCase()} 文件。`);
  }

  function closeExport() { $('export-menu').hidden = true; $('export-button').setAttribute('aria-expanded', 'false'); }

  async function copyTranscript() {
    if (!currentResult) return;
    const text = plainText();
    try {
      if (navigator.clipboard && window.isSecureContext) await navigator.clipboard.writeText(text);
      else {
        const area = document.createElement('textarea');
        area.value = text;
        area.style.cssText = 'position:fixed;left:-9999px;top:0';
        document.body.append(area);
        area.select();
        const success = document.execCommand('copy');
        area.remove();
        if (!success) throw new Error('copy failed');
      }
      $('copy-label').textContent = '已复制';
      clearTimeout(copyTimer);
      copyTimer = setTimeout(() => { $('copy-label').textContent = '复制'; }, 2200);
      showToast('已复制整份文字稿。');
    } catch (_) { showToast('浏览器未允许复制，请使用导出功能保存文字稿。'); }
  }

  function setView(mode) {
    viewMode = mode;
    for (const name of ['paragraph', 'timeline']) {
      const active = mode === name;
      $(`${name}-tab`).classList.toggle('active', active);
      $(`${name}-tab`).setAttribute('aria-selected', String(active));
      $(`${name}-tab`).tabIndex = active ? 0 : -1;
    }
    $('transcript-content').setAttribute('aria-labelledby', `${mode}-tab`);
    renderTranscript();
  }

  function bindTabs(ids, handler) {
    ids.forEach((id, index) => {
      $(id).addEventListener('click', () => handler(index));
      $(id).addEventListener('keydown', (event) => {
        if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) return;
        event.preventDefault();
        const next = event.key === 'Home' ? 0 : event.key === 'End' ? ids.length - 1 : (index + (event.key === 'ArrowRight' ? 1 : -1) + ids.length) % ids.length;
        if ($(ids[next]).disabled) return;
        handler(next);
        $(ids[next]).focus();
      });
    });
  }

  bindTabs(['url-tab', 'file-tab'], (index) => setSource(index ? 'file' : 'url'));
  bindTabs(['paragraph-tab', 'timeline-tab'], (index) => setView(index ? 'timeline' : 'paragraph'));
  $('transcribe-form').addEventListener('submit', submitJob);
  $('retry-button').addEventListener('click', () => {
    if (resumePending && currentJobId) {
      $('error-box').hidden = true;
      setBusy(true);
      pollFailures = 0;
      progress({ status: 'running', progress: 0, message: '正在重新连接原任务…' });
      pollJob();
    } else submitJob();
  });
  $('transcribe-mode').addEventListener('change', updateHint);
  $('media-file').addEventListener('change', () => {
    const file = $('media-file').files[0];
    $('file-label').textContent = file ? file.name : '选择音频或视频文件';
    $('file-size-note').textContent = file ? `${(file.size / 1024 / 1024).toFixed(1)} MB` : `最大 ${maxUploadMb} MB`;
  });
  $('transcript-search').addEventListener('input', renderTranscript);
  $('show-timestamps').addEventListener('change', renderTranscript);
  $('copy-button').addEventListener('click', copyTranscript);
  $('export-button').addEventListener('click', () => {
    const open = $('export-menu').hidden;
    $('export-menu').hidden = !open;
    $('export-button').setAttribute('aria-expanded', String(open));
    if (open) $('export-menu').querySelector('button').focus();
  });
  document.querySelectorAll('[data-format]').forEach((button) => button.addEventListener('click', () => exportFile(button.dataset.format)));
  document.addEventListener('click', (event) => { if (!event.target.closest('.export-control')) closeExport(); });
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') {
      if (!$('export-menu').hidden) { closeExport(); $('export-button').focus(); }
      $('advanced-options').open = false;
    }
  });
  $('clear-history').addEventListener('click', () => {
    history = [];
    currentHistoryKey = null;
    try { localStorage.removeItem(HISTORY_KEY); } catch (_) { /* Private browsing may deny storage. */ }
    renderHistory();
    showToast('本机最近记录已清空。');
  });
  $('workspace-nav').addEventListener('click', () => { $('input-heading').scrollIntoView({ behavior: 'smooth', block: 'center' }); if (!isBusy && sourceType === 'url') $('video-url').focus({ preventScroll: true }); });
  window.addEventListener('storage', (event) => { if (event.key === HISTORY_KEY) { history = readHistory(); renderHistory(); } });

  renderHistory();
  fetch('/api/health', { cache: 'no-store' }).then(parseResponse).then((health) => {
    $('connection-state').classList.add('connected');
    $('connection-label').textContent = health.network && health.network.proxy_configured ? '本机就绪 · 已配置代理' : '本机服务已就绪';
    whisperAvailable = Boolean(health.whisper_available);
    maxUploadMb = Number(health.max_upload_mb) || 250;
    if (['tiny', 'base', 'small'].includes(health.default_model)) $('whisper-model').value = health.default_model;
    $('file-size-note').textContent = `最大 ${maxUploadMb} MB`;
    updateHint();
  }).catch(() => {
    $('connection-state').classList.add('offline');
    $('connection-label').textContent = '本机服务未连接';
    $('hint-copy').textContent = '尚未连接本机服务，请确认已按 README 启动工具。';
  });
})();
