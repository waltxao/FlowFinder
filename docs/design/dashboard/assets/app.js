/*
 * FlowFinder 设计仪表盘 — SPA 壳与 hash 路由。
 * 主数据只读取 window.DASHBOARD_DATA，不使用外部依赖。
 * data/ledger.json 与 data/sync.json 为可选增强：读取失败时保持明确空态，
 * 页面在 file:// 下仍可完整使用（file:// 可能拦截本地 JSON 请求）。
 */
(function () {
  'use strict';

  const DATA = window.DASHBOARD_DATA;
  const TOTAL_MODULES = 16;
  const RECENT_LEDGER_LIMIT = 5;

  const ROUTE_LABELS = {
    overview: '总览',
    batches: '批次',
    ledger: '台账',
    project: '项目',
    archive: '归档',
    terms: '术语'
  };
  const UTILITY_ROUTES = ['batches', 'ledger', 'project', 'archive', 'terms'];

  const IMPL_STATUS = {
    not_started: { label: '未开始', tone: 'neutral' },
    in_progress: { label: '进行中', tone: 'progress' },
    implemented: { label: '已实现待验', tone: 'done' },
    accepted: { label: '验收通过', tone: 'accepted' }
  };

  const DESIGN_STATUS = {
    locked: { label: '已冻结', tone: 'locked' },
    pending: { label: '待确认', tone: 'pending' },
    archived: { label: '已归档', tone: 'archived' }
  };

  const BATCH_STATUS = {
    not_started: { label: '未开始', tone: 'neutral' },
    in_progress: { label: '进行中', tone: 'progress' },
    implemented: { label: '已实现待验', tone: 'done' },
    accepted: { label: '已验收', tone: 'accepted' }
  };

  const GROUP_LABELS = {
    window: '窗口',
    tools: '工具',
    system: '系统'
  };

  const DECISION_STATUS = {
    pending: { label: '待确认', tone: 'pending' },
    confirmed: { label: '已确认', tone: 'accepted' },
    deferred: { label: '暂缓', tone: 'neutral' },
    rejected: { label: '已拒绝', tone: 'neutral' }
  };

  // 决策选择只落浏览器本地：ffdash:decision:<id> = optionId，附 :at 时间戳。
  const DECISION_STORAGE_PREFIX = 'ffdash:decision:';
  const DECISION_STORAGE_AT_SUFFIX = ':at';

  // 令牌面板：滑块顺序、数据键与 CSS 变量一一对应。改动只写内存与 iframe，
  // 不写回 data.js；由维护者把 __exportTokens() 的结果落库。
  const TOKEN_CONTROLS = [
    { key: 'rowHeightSingle', label: '行高（单栏）', min: 28, max: 56, step: 1, unit: 'px' },
    { key: 'rowHeightDual', label: '行高（双栏）', min: 24, max: 52, step: 1, unit: 'px' },
    { key: 'pillWidth', label: '药丸宽', min: 200, max: 420, step: 2, unit: 'px' },
    { key: 'card132', label: '132 卡宽', min: 420, max: 720, step: 2, unit: 'px' },
    { key: 'card240', label: '240 卡宽', min: 420, max: 720, step: 2, unit: 'px' },
    { key: 'preview132', label: '132 预览', min: 40, max: 120, step: 1, unit: 'px' },
    { key: 'preview240', label: '240 预览', min: 60, max: 160, step: 1, unit: 'px' },
    { key: 'radius', label: '面板圆角', min: 6, max: 30, step: 1, unit: 'px' },
    { key: 'motion', label: '动效时长', min: 0.1, max: 1, step: 0.01, unit: 's' }
  ];

  // Task 4 起沿用同一权重口径：未开始 0 / 进行中 0.4 / 已实现待验 0.75 / 验收通过 1。
  const IMPL_WEIGHTS = {
    not_started: 0,
    in_progress: 0.4,
    implemented: 0.75,
    accepted: 1
  };

  const HTML_ESCAPES = {
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;'
  };

  let currentRoute = { name: 'overview', id: null, anchor: null, path: 'overview' };
  let ledgerShowAll = new URLSearchParams(window.location.search).get('ledger') === 'all';

  // 可选的运行时数据：存在时使用，缺省时保持空态，绝不伪造台账条目。
  const ledgerGlobal = window.DASHBOARD_LEDGER;
  const syncGlobal = window.DASHBOARD_SYNC;
  const externalData = {
    ledger: Array.isArray(ledgerGlobal)
      ? ledgerGlobal
      : isRecord(ledgerGlobal) && Array.isArray(ledgerGlobal.entries)
        ? ledgerGlobal.entries
        : hasData() && Array.isArray(DATA.ledger)
          ? DATA.ledger
          : null,
    sync: isRecord(syncGlobal) ? syncGlobal : hasData() && isRecord(DATA.sync) ? DATA.sync : null
  };

  function hasData() {
    return Boolean(DATA && Array.isArray(DATA.modules) && Array.isArray(DATA.batches));
  }

  function isRecord(value) {
    return value !== null && typeof value === 'object' && !Array.isArray(value);
  }

  // localStorage 在 file:// 或隐私模式下可能不可用；内存副本保证本次会话仍可记录与导出。
  const decisionMemory = new Map();

  // 令牌面板的当前值：仅本次会话内存，不写 localStorage / data.js。
  let tokenValues = null;
  let tokenTestPending = false;
  let tokenTestTimer = null;

  function storageGet(key) {
    if (decisionMemory.has(key)) return decisionMemory.get(key);
    try {
      return window.localStorage.getItem(key);
    } catch (error) {
      return null;
    }
  }

  function storageSet(key, value) {
    decisionMemory.set(key, value);
    try {
      window.localStorage.setItem(key, value);
    } catch (error) {
      // 忽略：本次会话仍可从内存导出。
    }
  }

  function defaultTokenValues() {
    const tokens = (DATA && DATA.tokens) || {};
    const rowHeight = tokens.rowHeight || {};
    const standard = Array.isArray(rowHeight.standard) ? rowHeight.standard : [40, 34];
    const dock = tokens.dock || {};
    const radius = tokens.radius || {};
    const motion = tokens.motion || {};
    return {
      rowHeightSingle: Number(standard[0]) || 40,
      rowHeightDual: Number(standard[1]) || 34,
      pillWidth: Number(dock.pillSingle) || 340,
      card132: Number(dock.card132Single) || 568,
      card240: Number(dock.card240Single) || 552,
      preview132: Number(dock.preview132) || 60,
      preview240: Number(dock.preview240) || 110,
      radius: Number(radius.panel) || 12,
      motion: Number(motion.standard) || 0.36
    };
  }

  function currentTokenValues() {
    if (!tokenValues) tokenValues = defaultTokenValues();
    return tokenValues;
  }

  // 只导出本次会话的滑块值；状态固定「待记录」，由维护者手动落回 data.js。
  function exportTokens() {
    const values = currentTokenValues();
    return {
      status: '待记录',
      values: {
        rowHeight: { single: values.rowHeightSingle, dual: values.rowHeightDual },
        dock: {
          pillSingle: values.pillWidth,
          card132Single: values.card132,
          card240Single: values.card240,
          preview132: values.preview132,
          preview240: values.preview240
        },
        radius: { panel: values.radius },
        motion: { standard: values.motion }
      }
    };
  }

  function formatTokenValue(control, value) {
    const decimals = control.step < 1 ? 2 : 0;
    return `${Number(value).toFixed(decimals)}${control.unit}`;
  }

  function tokenPanelHTML() {
    const values = currentTokenValues();
    const controls = TOKEN_CONTROLS.map((control) => `<label class="token-control" for="token-${control.key}">
      <span class="token-control__label">${escapeHtml(control.label)}</span>
      <input type="range" id="token-${control.key}" data-token="${control.key}" min="${control.min}" max="${control.max}" step="${control.step}" value="${values[control.key]}">
      <output class="token-control__value" data-token-output="${control.key}">${formatTokenValue(control, values[control.key])}</output>
    </label>`).join('');

    return `<div class="token-panel" data-token-panel data-token-status="pending">
      <div class="token-panel__header">
        <div>
          <h3 class="module-block__title">令牌面板（实时调参）</h3>
          <p class="token-panel__lede">滑块写入预览 iframe 的 CSS 变量；本页不改写 data.js。</p>
        </div>
        <span class="decision-record-chip" data-record-chip="pending">待记录</span>
      </div>
      <div class="token-controls">${controls}</div>
      <p class="token-panel__metrics" data-token-metrics data-token-ready="false">等待预览回传计算几何…</p>
      <div class="token-panel__actions">
        <button type="button" class="decision-option__button" data-token-reset>恢复 data.js 值</button>
        <span class="token-panel__export">导出：<code>window.__exportTokens()</code></span>
      </div>
      <p class="decision-card__note">「待记录」表示值只在当前浏览器会话内生效；维护者确认后再写回 assets/data.js。</p>
    </div>`;
  }

  function applyTokenMetrics(metrics) {
    const output = document.querySelector('[data-token-metrics]');
    if (!output || !metrics) return;
    output.setAttribute('data-token-ready', 'true');
    output.textContent = [
      `行高 ${metrics.rowHeightSingle}/${metrics.rowHeightDual}px`,
      `药丸 ${metrics.pillWidth}px`,
      `132 卡 ${metrics.card132Width}px`,
      `240 卡 ${metrics.card240Width}px`,
      `预览 ${metrics.preview132}/${metrics.preview240}px`,
      `圆角 ${metrics.radius}px`,
      `动效 ${metrics.motion}`
    ].join(' · ');
  }

  function postTokensToFrame() {
    const frame = document.querySelector('[data-token-frame]');
    if (!frame || !frame.contentWindow) return;
    if (frame.getAttribute('data-token-loaded') !== 'true') return;
    frame.contentWindow.postMessage({ type: 'tokens', values: currentTokenValues() }, '*');
  }

  function finishTokenTest(metrics, error) {
    if (!tokenTestPending) return;
    tokenTestPending = false;
    if (tokenTestTimer) {
      clearTimeout(tokenTestTimer);
      tokenTestTimer = null;
    }

    const previous = document.querySelector('pre[data-tokentest]');
    if (previous) previous.remove();

    const payload = {
      rowHeightSingle: 42,
      metrics: metrics || null,
      exported: typeof window.__exportTokens === 'function' ? window.__exportTokens() : null,
      panel: Boolean(document.querySelector('[data-token-panel]')),
      frame: Boolean(document.querySelector('[data-token-frame]'))
    };
    if (error) payload.error = error;

    const output = document.createElement('pre');
    output.setAttribute('data-tokentest', 'ok');
    output.setAttribute('aria-hidden', 'true');
    output.textContent = JSON.stringify(payload);
    document.body.appendChild(output);
  }

  function runTokenTest(force) {
    if (!force && (tokenTestPending || document.querySelector('pre[data-tokentest]'))) return;
    const panel = document.querySelector('[data-token-panel]');
    const input = panel ? panel.querySelector('input[data-token="rowHeightSingle"]') : null;
    if (!input) return;

    tokenTestPending = true;
    input.value = '42';
    input.dispatchEvent(new Event('input', { bubbles: true }));
    if (tokenTestTimer) clearTimeout(tokenTestTimer);
    tokenTestTimer = setTimeout(() => finishTokenTest(null, 'preview-timeout'), 2500);
  }

  function handleTokenMessage(event) {
    const data = event.data;
    if (!data || (data.type !== 'token-ready' && data.type !== 'token-metrics')) return;

    const frame = document.querySelector('[data-token-frame]');
    if (!frame || event.source !== frame.contentWindow) return;

    frame.setAttribute('data-token-loaded', 'true');
    if (data.type === 'token-ready') {
      postTokensToFrame();
      return;
    }

    applyTokenMetrics(data.metrics);
    if (tokenTestPending) finishTokenTest(data.metrics);
  }

  function syncTokenControls(panel) {
    if (!panel) return;
    for (const control of TOKEN_CONTROLS) {
      const input = panel.querySelector(`input[data-token="${control.key}"]`);
      const output = panel.querySelector(`[data-token-output="${control.key}"]`);
      if (input) input.value = String(tokenValues[control.key]);
      if (output) output.textContent = formatTokenValue(control, tokenValues[control.key]);
    }
  }

  function bindTokenPanel() {
    const panel = document.querySelector('[data-token-panel]');
    if (!panel) return;

    tokenValues = currentTokenValues();
    syncTokenControls(panel);

    panel.addEventListener('input', (event) => {
      const input = event.target && event.target.closest ? event.target.closest('input[data-token]') : null;
      if (!input) return;
      const control = TOKEN_CONTROLS.find((candidate) => candidate.key === input.getAttribute('data-token'));
      if (!control) return;
      const value = Number(input.value);
      if (!Number.isFinite(value)) return;
      tokenValues[control.key] = value;
      const output = panel.querySelector(`[data-token-output="${control.key}"]`);
      if (output) output.textContent = formatTokenValue(control, value);
      postTokensToFrame();
    });

    panel.addEventListener('click', (event) => {
      const reset = event.target && event.target.closest ? event.target.closest('[data-token-reset]') : null;
      if (!reset) return;
      tokenValues = defaultTokenValues();
      syncTokenControls(panel);
      postTokensToFrame();
    });

    const frame = document.querySelector('[data-token-frame]');
    if (frame) {
      const markLoaded = () => {
        frame.setAttribute('data-token-loaded', 'true');
        postTokensToFrame();
      };
      if (frame.getAttribute('data-token-loaded') === 'true') {
        postTokensToFrame();
      } else {
        frame.addEventListener('load', markLoaded, { once: true });
      }
    }
  }

  function escapeHtml(value) {
    return String(value == null ? '' : value).replace(/[&<>"']/g, (character) => HTML_ESCAPES[character]);
  }

  function modulesInOrder() {
    return [...DATA.modules].sort((left, right) => left.order - right.order);
  }

  function implStatusInfo(status) {
    return IMPL_STATUS[status] || { label: '未知', tone: 'neutral' };
  }

  function designStatusInfo(status) {
    return DESIGN_STATUS[status] || { label: '未知', tone: 'neutral' };
  }

  function batchStatusInfo(status) {
    return BATCH_STATUS[status] || { label: '未知', tone: 'neutral' };
  }

  function statusChip(kind, status) {
    const info = kind === 'design' ? designStatusInfo(status) : implStatusInfo(status);
    return `<span class="status-chip" data-tone="${info.tone}" data-status="${escapeHtml(status)}">${info.label}</span>`;
  }

  function batchStatusChip(status) {
    const info = batchStatusInfo(status);
    return `<span class="status-chip" data-tone="${info.tone}" data-status="${escapeHtml(status)}">${info.label}</span>`;
  }

  function moduleHref(module, anchor) {
    const base = `#/module/${encodeURIComponent(module.id)}`;
    return anchor ? `${base}/${anchor}` : base;
  }

  function decisionAnchor(decision) {
    return `decision-${decision.id}`;
  }

  function parseRoute(hash) {
    const overviewRoute = { name: 'overview', id: null, anchor: null, path: 'overview' };
    const raw = String(hash || '')
      .replace(/^#/, '')
      .replace(/^\/+/, '')
      .replace(/\/+$/, '');

    if (!raw) return overviewRoute;

    const segments = raw.split('/').filter(Boolean);
    if (segments.length === 0) return overviewRoute;

    if (segments[0] === 'module') {
      // #/module/<id>/decision-<decisionId> 在打开模块页后滚动到对应决策卡。
      const hasAnchor = segments.length === 3 && /^decision-[A-Za-z0-9][A-Za-z0-9-]*$/.test(segments[2]);
      if (segments.length !== 2 && !hasAnchor) return overviewRoute;

      let id;
      let anchor = null;
      try {
        id = decodeURIComponent(segments[1]);
        anchor = hasAnchor ? decodeURIComponent(segments[2]) : null;
      } catch (error) {
        return overviewRoute;
      }

      if (!hasData() || !DATA.modules.some((module) => module.id === id)) {
        return overviewRoute;
      }
      return { name: 'module', id, anchor, path: `module/${id}` };
    }

    if (segments.length === 1 && Object.prototype.hasOwnProperty.call(ROUTE_LABELS, segments[0])) {
      return { name: segments[0], id: null, anchor: null, path: segments[0] };
    }

    return overviewRoute;
  }

  function normalizeInitialHash() {
    if (window.location.hash) return;
    try {
      window.history.replaceState(null, '', '#/overview');
    } catch (error) {
      // 部分 file:// 环境禁止改写历史；无 hash 时仍会渲染总览。
    }
  }

  // 测试钩子始终落在 dock 模块页，避免调用方必须拼 hash；取值 1 或 confirmed。
  function ensureDecisionTestRoute() {
    const mode = new URLSearchParams(window.location.search).get('decisiontest');
    if (!mode) return;
    if (window.location.hash === '#/module/dock') return;
    try {
      const base = window.location.href.split('#')[0];
      window.history.replaceState(null, '', `${base}#/module/dock`);
    } catch (error) {
      window.location.hash = '#/module/dock';
    }
  }

  // 令牌测试钩子落在动效与令牌模块页，方便 headless 直接读取面板与 iframe 几何。
  function ensureTokenTestRoute() {
    const mode = new URLSearchParams(window.location.search).get('tokentest');
    if (!mode) return;
    if (window.location.hash === '#/module/motion-tokens') return;
    try {
      const base = window.location.href.split('#')[0];
      window.history.replaceState(null, '', `${base}#/module/motion-tokens`);
    } catch (error) {
      window.location.hash = '#/module/motion-tokens';
    }
  }

  function moduleLinkHTML(module) {
    const active = currentRoute.name === 'module' && currentRoute.id === module.id;
    const info = implStatusInfo(module.implStatus);
    const label = module.nav || module.title || module.id;
    return `<a class="nav-link${active ? ' is-active' : ''}" href="${moduleHref(module)}" data-nav="module" data-module-id="${escapeHtml(module.id)}" title="${escapeHtml(`${label} · ${info.label}`)}"${active ? ' aria-current="page"' : ''}>
      <span class="nav-link__label">${escapeHtml(label)}</span>
      <span class="nav-status" data-tone="${info.tone}" aria-hidden="true"></span>
    </a>`;
  }

  function utilityLinkHTML(route) {
    const active = currentRoute.name === route;
    return `<a class="nav-link${active ? ' is-active' : ''}" href="#/${route}" data-nav="${route}"${active ? ' aria-current="page"' : ''}>
      <span class="nav-link__label">${ROUTE_LABELS[route]}</span>
    </a>`;
  }

  function sidebarHTML() {
    const meta = (hasData() && DATA.meta) || {};
    const overviewActive = currentRoute.name === 'overview';
    return `<aside class="sidebar">
      <div class="brand" aria-label="FlowFinder 设计仪表盘">
        <span class="brand__mark" aria-hidden="true">FF</span>
        <span class="brand__text"><strong>FlowFinder</strong><span>设计仪表盘</span></span>
      </div>
      <nav class="nav" aria-label="主导航">
        <a class="nav-link${overviewActive ? ' is-active' : ''}" href="#/overview" data-nav="overview"${overviewActive ? ' aria-current="page"' : ''}>
          <span class="nav-link__label">总览</span>
        </a>
        <div class="nav-group">
          <p class="nav-group__title">模块</p>
          ${modulesInOrder().map(moduleLinkHTML).join('')}
        </div>
        <div class="nav-group nav-group--utility" aria-label="资料">
          ${UTILITY_ROUTES.map(utilityLinkHTML).join('')}
        </div>
      </nav>
      <div class="sidebar__footer">
        <span>数据版本 ${escapeHtml(meta.version || '—')}</span>
        <span>同步 ${escapeHtml(meta.lastSyncedCommit || '—')}</span>
      </div>
    </aside>`;
  }

  function pageHeaderHTML(title, lede, metaHTML) {
    return `<header class="page-header">
      <div>
        <p class="eyebrow">FlowFinder 设计仪表盘</p>
        <h1>${escapeHtml(title)}</h1>
        <p class="page-lede">${escapeHtml(lede)}</p>
      </div>
      ${metaHTML || ''}
    </header>`;
  }

  function computeProgress() {
    const modules = modulesInOrder();
    const totals = { not_started: 0, in_progress: 0, implemented: 0, accepted: 0 };
    let weighted = 0;

    for (const module of modules) {
      const known = Object.prototype.hasOwnProperty.call(IMPL_WEIGHTS, module.implStatus);
      const status = known ? module.implStatus : 'not_started';
      totals[status] += 1;
      weighted += IMPL_WEIGHTS[status];
    }

    return {
      modules,
      totals,
      weighted,
      completion: TOTAL_MODULES === 0 ? 0 : Math.round((weighted / TOTAL_MODULES) * 100)
    };
  }

  function completionRingHTML(completion) {
    const dashOffset = 100 - completion;
    return `<div class="completion-ring" role="img" aria-label="完成度 ${completion}%">
      <svg viewBox="0 0 120 120" aria-hidden="true" focusable="false">
        <circle class="completion-ring__track" cx="60" cy="60" r="50" pathLength="100"></circle>
        <circle class="completion-ring__value" cx="60" cy="60" r="50" pathLength="100" stroke-dasharray="100" stroke-dashoffset="${dashOffset}"></circle>
      </svg>
      <span class="completion-ring__text"><strong>${completion}%</strong><span>加权完成度</span></span>
    </div>`;
  }

  function batchStripHTML() {
    const batches = Array.isArray(DATA.batches) ? DATA.batches : [];
    return `<section class="card batch-strip-card" data-section="batches" aria-labelledby="batch-strip-title">
      <div class="card__header">
        <h2 id="batch-strip-title">批次状态</h2>
        <a class="text-link" href="#/batches">全部批次</a>
      </div>
      <ol class="batch-strip">
        ${batches.map((batch) => `<li class="batch-pill" data-batch="${escapeHtml(batch.id)}" data-status="${escapeHtml(batch.status)}">
          <span class="batch-pill__id">${escapeHtml(batch.id)}</span>
          <span class="batch-pill__title">${escapeHtml(batch.title)}</span>
          ${batchStatusChip(batch.status)}
        </li>`).join('')}
      </ol>
    </section>`;
  }

  function pendingDecisionsCardHTML(pending) {
    if (pending.length === 0) {
      return `<section class="card" data-section="pending-decisions" aria-labelledby="pending-decisions-title">
        <div class="card__header"><h2 id="pending-decisions-title">待确认决策</h2><span class="card__hint">0 条待确认</span></div>
        <p class="empty-note">暂无待确认决策。</p>
      </section>`;
    }

    const moduleById = new Map(modulesInOrder().map((module) => [module.id, module]));
    const rows = pending.map((decision) => {
      const module = moduleById.get(decision.moduleId);
      const moduleTitle = module ? module.title : decision.moduleId;
      const selection = readDecisionSelection(decision);
      const selectedOption = selection ? findDecisionOption(decision, selection.option) : null;
      const anchor = decisionAnchor(decision);
      const link = module
        ? `<a class="text-link" href="${moduleHref(module, anchor)}" data-decision-module="${escapeHtml(module.id)}" data-decision-anchor="${escapeHtml(anchor)}">查看决策卡</a>`
        : '';
      const selectionHTML = selection
        ? `<span class="decision-record-chip" data-record-chip="pending">待记录：${escapeHtml(selectedOption ? selectedOption.label : selection.option)}</span>`
        : '';
      return `<li class="decision-row" data-pending-decision="${escapeHtml(decision.id)}">
        <div class="decision-row__body">
          <p class="decision-row__title">${escapeHtml(decision.title)}</p>
          <p class="decision-row__meta">${escapeHtml(moduleTitle)} · ${escapeHtml(decision.question)} ${selectionHTML}</p>
        </div>
        ${link}
      </li>`;
    }).join('');

    return `<section class="card" data-section="pending-decisions" aria-labelledby="pending-decisions-title">
      <div class="card__header">
        <h2 id="pending-decisions-title">待确认决策</h2>
        <span class="card__hint">${pending.length} 条待确认 · 确认前阻塞实现</span>
      </div>
      <ul class="decision-list">${rows}</ul>
    </section>`;
  }

  function ledgerEntryHTML(entry) {
    const moduleLinks = (Array.isArray(entry.moduleIds) ? entry.moduleIds : [])
      .map((moduleId) => modulesInOrder().find((module) => module.id === moduleId))
      .filter(Boolean)
      .map((module) => `<a class="ledger-row__module" href="${moduleHref(module)}">${escapeHtml(module.nav || module.title)}</a>`)
      .join('');
    const batch = entry.batch ? `<span class="ledger-row__batch">${escapeHtml(entry.batch)}</span>` : '';
    const meta = [batch, moduleLinks].filter(Boolean).join(' ');
    return `<li class="ledger-row" data-ledger-entry>
      <span class="ledger-row__date">${escapeHtml(entry.date || '—')}</span>
      <div class="ledger-row__body">
        <p class="ledger-row__text">${escapeHtml(entry.text)}</p>
        ${meta ? `<p class="ledger-row__meta">${meta}</p>` : ''}
      </div>
    </li>`;
  }

  function recentChangesCardHTML() {
    const ledger = externalData.ledger;
    if (!Array.isArray(ledger)) {
      return `<section class="card" data-section="recent-changes" aria-labelledby="recent-changes-title">
        <div class="card__header"><h2 id="recent-changes-title">最近变更</h2><span class="card__hint">等待台账抽取</span></div>
        <p class="empty-note">台账尚未接入（Task 8）</p>
      </section>`;
    }

    const entries = ledger
      .map((entry, index) => ({ entry, index }))
      .filter(({ entry }) => isRecord(entry) && typeof entry.text === 'string' && entry.text.trim())
      .sort((left, right) => {
        const byDate = String(right.entry.date || '').localeCompare(String(left.entry.date || ''));
        return byDate !== 0 ? byDate : left.index - right.index;
      })
      .slice(0, RECENT_LEDGER_LIMIT)
      .map(({ entry }) => entry);

    return `<section class="card" data-section="recent-changes" aria-labelledby="recent-changes-title">
      <div class="card__header">
        <h2 id="recent-changes-title">最近变更</h2>
        <span class="card__hint">最近 ${RECENT_LEDGER_LIMIT} 条台账记录</span>
      </div>
      ${entries.length === 0
        ? '<p class="empty-note">暂无台账条目。</p>'
        : `<ol class="ledger-list">${entries.map(ledgerEntryHTML).join('')}</ol>`}
    </section>`;
  }

  function evidenceVersionMismatches() {
    const desktopVersion = (DATA.meta && DATA.meta.desktopVersion) || '';
    const mismatches = [];
    for (const module of modulesInOrder()) {
      const evidence = Array.isArray(module.evidence) ? module.evidence : [];
      for (const entry of evidence) {
        if (!isRecord(entry) || !entry.version) continue;
        if (entry.version !== desktopVersion) mismatches.push({ module, entry });
      }
    }
    return mismatches;
  }

  function staleState() {
    const meta = DATA.meta || {};
    const reasons = [];
    const sync = externalData.sync;

    const synced = sync && (sync.synced || meta.lastSyncedCommit);
    if (isRecord(sync) && sync.head && synced && sync.head !== synced) {
      reasons.push(`数据最后同步于 ${synced}，当前 HEAD 为 ${sync.head}`);
    }

    const mismatches = evidenceVersionMismatches();
    if (mismatches.length > 0) {
      const versions = [...new Set(mismatches.map(({ entry }) => entry.version))].join('、');
      const modules = [...new Set(mismatches.map(({ module }) => module.title))].join('、');
      reasons.push(`证据版本 ${versions} 与桌面版本 ${meta.desktopVersion || '—'} 不一致（${modules}）`);
    }

    return reasons.length === 0 ? null : { reasons, hasSync: isRecord(sync) };
  }

  function staleBannerHTML() {
    const stale = staleState();
    if (!stale) return '';
    return `<aside class="stale-banner" data-banner="stale" role="status">
      <div class="stale-banner__body">
        <strong>数据过期</strong>
        <p>${stale.reasons.map(escapeHtml).join('；')}</p>
      </div>
      <span class="stale-banner__source">${stale.hasSync ? '来源 data/sync.json' : '来源 data.js 证据'}</span>
    </aside>`;
  }

  function moduleTableRow(module) {
    return `<tr>
      <td><a class="table-link" href="${moduleHref(module)}">${escapeHtml(module.title)}</a><span class="table-sub">${escapeHtml(module.id)}</span></td>
      <td>${statusChip('design', module.designStatus)}</td>
      <td>${statusChip('impl', module.implStatus)}</td>
      <td class="mono">${escapeHtml(module.batches.join(' / '))}</td>
      <td><a class="text-link" href="${moduleHref(module)}">查看</a></td>
    </tr>`;
  }

  function renderOverview() {
    const { modules, totals, weighted, completion } = computeProgress();
    const decisions = Array.isArray(DATA.decisions) ? DATA.decisions : [];
    const pending = decisions.filter((decision) => decision.status === 'pending');
    const meta = DATA.meta || {};

    return `${staleBannerHTML()}
    <header class="page-header">
      <div>
        <p class="eyebrow">设计与实现事实源</p>
        <h1>总览</h1>
        <p class="page-lede">${modules.length} 个模块的设计规格、实现状态与批次进度。设计为源，实现状态只描述事实。</p>
      </div>
      <div class="page-meta">
        <span>数据更新 ${escapeHtml(meta.updatedAt || '—')}</span>
        <span>同步提交 ${escapeHtml(meta.lastSyncedCommit || '—')}</span>
        <span>桌面版本 ${escapeHtml(meta.desktopVersion || '—')}</span>
      </div>
    </header>
    <section class="stat-grid" aria-label="完成度统计">
      <article class="stat-card stat-card--hero completion-card" data-stat="completion" data-value="${completion}">
        ${completionRingHTML(completion)}
        <p class="completion-formula">加权 ${weighted.toFixed(2)} / ${TOTAL_MODULES} · 权重 0 / 0.4 / 0.75 / 1</p>
      </article>
      <article class="stat-card" data-stat="modules-accepted" data-value="${totals.accepted}">
        <span class="stat-label">验收通过</span>
        <strong class="stat-value">${totals.accepted}</strong>
        <span class="stat-hint">设计、实现与证据齐全</span>
      </article>
      <article class="stat-card" data-stat="modules-implemented" data-value="${totals.implemented}">
        <span class="stat-label">已实现待验</span>
        <strong class="stat-value">${totals.implemented}</strong>
        <span class="stat-hint">已落地，等待验收</span>
      </article>
      <article class="stat-card" data-stat="modules-in-progress" data-value="${totals.in_progress}">
        <span class="stat-label">进行中</span>
        <strong class="stat-value">${totals.in_progress}</strong>
        <span class="stat-hint">设计或实现尚未收口</span>
      </article>
      <article class="stat-card" data-stat="modules-not-started" data-value="${totals.not_started}">
        <span class="stat-label">未开始</span>
        <strong class="stat-value">${totals.not_started}</strong>
        <span class="stat-hint">等待设计冻结后实施</span>
      </article>
      <article class="stat-card" data-stat="pending-decisions" data-value="${pending.length}">
        <span class="stat-label">待确认决策</span>
        <strong class="stat-value">${pending.length}</strong>
        <span class="stat-hint">确认前阻塞对应实现</span>
      </article>
    </section>
    ${batchStripHTML()}
    <div class="overview-columns">
      ${pendingDecisionsCardHTML(pending)}
      ${recentChangesCardHTML()}
    </div>
    <section class="card module-status-card" aria-labelledby="module-status-title">
      <div class="card__header">
        <h2 id="module-status-title">模块状态</h2>
        <span class="card__hint">${totals.implemented + totals.accepted} 个已实现 · ${pending.length} 个决策待确认</span>
      </div>
      <div class="table-wrap">
        <table class="table">
          <thead><tr><th>模块</th><th>设计状态</th><th>实现状态</th><th>批次</th><th></th></tr></thead>
          <tbody>${modules.map(moduleTableRow).join('')}</tbody>
        </table>
      </div>
    </section>
    <p class="formula-note">完成度权重：未开始 0 · 进行中 0.4 · 已实现待验 0.75 · 验收通过 1；当前加权 ${weighted.toFixed(2)} / ${TOTAL_MODULES}（分母固定 16）。</p>`;
  }

  function allDecisions() {
    if (!DATA || !Array.isArray(DATA.decisions)) return [];
    return DATA.decisions.filter(isRecord);
  }

  function decisionsForModule(moduleId) {
    return allDecisions().filter((decision) => decision.moduleId === moduleId);
  }

  function pendingDecisionsForModule(moduleId) {
    return decisionsForModule(moduleId).filter((decision) => decision.status === 'pending');
  }

  function findDecision(decisionId) {
    return allDecisions().find((decision) => decision.id === decisionId) || null;
  }

  function findDecisionOption(decision, optionId) {
    if (!decision || !Array.isArray(decision.options)) return null;
    return decision.options.find((option) => isRecord(option) && option.id === optionId) || null;
  }

  // 只认当前 data.js 仍为「待确认」的决策及其仍存在的 option。
  // 已确认/暂缓/已拒绝的决策只读；其 localStorage 里的陈旧键一律忽略。
  function readDecisionSelection(decision) {
    if (!decision || decision.status !== 'pending') return null;
    const optionId = storageGet(`${DECISION_STORAGE_PREFIX}${decision.id}`);
    if (!optionId || !findDecisionOption(decision, optionId)) return null;
    const at = storageGet(`${DECISION_STORAGE_PREFIX}${decision.id}${DECISION_STORAGE_AT_SUFFIX}`);
    return { option: optionId, at: at || null };
  }

  function recordDecisionSelection(decisionId, optionId) {
    const decision = findDecision(decisionId);
    if (!decision || decision.status !== 'pending') return false;
    if (!findDecisionOption(decision, optionId)) return false;
    const at = new Date().toISOString();
    storageSet(`${DECISION_STORAGE_PREFIX}${decisionId}`, optionId);
    storageSet(`${DECISION_STORAGE_PREFIX}${decisionId}${DECISION_STORAGE_AT_SUFFIX}`, at);
    return true;
  }

  // 只导出待确认决策的本地选择；已确认决策的选择属于 data.js，不导出。
  function exportDecisions() {
    const exported = [];
    for (const decision of allDecisions()) {
      if (decision.status !== 'pending') continue;
      const selection = readDecisionSelection(decision);
      if (!selection) continue;
      exported.push({ id: decision.id, option: selection.option, at: selection.at });
    }
    return exported;
  }

  function moduleBlockReasons(module) {
    const reasons = [];
    if (module.designStatus === 'pending') reasons.push('design-pending');
    if (decisionsForModule(module.id).some((decision) => decision.status === 'pending')) {
      reasons.push('decision-pending');
    }
    return reasons;
  }

  function moduleIsBlocked(module) {
    return moduleBlockReasons(module).length > 0;
  }

  function blockedChipHTML(reasons) {
    const list = Array.isArray(reasons) ? reasons : [];
    const reasonAttribute = list.length > 0 ? ` data-blocked-reason="${escapeHtml(list.join(' '))}"` : '';
    return `<span class="status-chip" data-tone="blocked" data-status="blocked" data-blocked="true"${reasonAttribute}>阻塞（待确认）</span>`;
  }

  function decisionStatusChip(status) {
    const info = DECISION_STATUS[status] || { label: '未知', tone: 'neutral' };
    return `<span class="status-chip" data-tone="${info.tone}" data-decision-status="${escapeHtml(status)}">${info.label}</span>`;
  }

  function decisionOptionTradeoff(option) {
    return typeof option.description === 'string' && option.description.trim()
      ? option.description
      : '缺少取舍说明（data.js 未填写）';
  }

  // A/B 1:1 规格卡：label + 原样 values + 每个选项自己的取舍说明。
  // 已确认决策只读：展示 data.js 的 confirmedOption，不显示「待记录」、不导出。
  function renderDecisionCard(decision) {
    const isPending = decision.status === 'pending';
    const selection = readDecisionSelection(decision);
    const selectedOption = selection ? selection.option : null;
    const confirmedOption = decision.status === 'confirmed'
      ? findDecisionOption(decision, decision.confirmedOption)
      : null;
    const cardState = !isPending
      ? (decision.status === 'confirmed' ? 'confirmed' : 'read-only')
      : (selection ? 'pending-record' : 'unselected');
    const recordChip = selection
      ? `<span class="decision-record-chip" data-record-chip="pending" title="本地记录于 ${escapeHtml(selection.at || '未知时间')}">待记录</span>`
      : '';
    const confirmedLine = confirmedOption
      ? `<p class="decision-card__confirmed" data-confirmed-choice="${escapeHtml(confirmedOption.id)}">已确认：${escapeHtml(confirmedOption.label)} · <code>${escapeHtml(confirmedOption.values)}</code></p>`
      : '';
    const options = Array.isArray(decision.options) ? decision.options : [];
    const previewLayout = options.some((option) => option.preview && Array.isArray(option.preview.frame) && option.preview.frame[0] >= 520)
      ? 'stack'
      : 'grid';
    const optionsHTML = options.map((option, index) => {
      const selected = selectedOption === option.id;
      const confirmed = Boolean(confirmedOption && confirmedOption.id === option.id);
      const buttonLabel = !isPending
        ? (confirmed ? '已确认（只读）' : '只读')
        : (selected ? '已选（待记录）' : `选择「${option.label}」`);
      const buttonState = isPending
        ? ` aria-pressed="${selected ? 'true' : 'false'}"`
        : ' disabled aria-disabled="true"';
      const preview = option.preview
        ? `<iframe class="decision-option__preview" data-decision-preview="${escapeHtml(decision.id)}:${escapeHtml(option.id)}" src="assets/demos/preview-lab.html?kind=${encodeURIComponent(option.preview.kind)}&variant=${encodeURIComponent(option.preview.variant)}" width="${option.preview.frame[0]}" height="${option.preview.frame[1]}" loading="lazy" scrolling="no" title="${escapeHtml(`${decision.title} · ${option.label} 预览`)}"></iframe>`
        : '';
      return `<article class="decision-option" data-option-card="${escapeHtml(option.id)}"${selected ? ' data-selected="true"' : ''}${confirmed ? ' data-confirmed="true"' : ''}>
        <div class="decision-option__head">
          <span class="decision-option__index">选项 ${String.fromCharCode(65 + index)}</span>
          <span class="decision-option__label">${escapeHtml(option.label)}</span>
        </div>
        ${preview}
        <p class="decision-option__desc" data-option-desc="${escapeHtml(option.id)}"><span class="decision-option__desc-label">取舍</span>${escapeHtml(decisionOptionTradeoff(option))}</p>
        <p class="decision-option__spec">
          <span class="decision-option__spec-label">规格值</span>
          <code class="decision-option__values">${escapeHtml(option.values)}</code>
        </p>
        <button type="button" class="decision-option__button" data-decision="${escapeHtml(decision.id)}" data-option="${escapeHtml(option.id)}"${buttonState}>${escapeHtml(buttonLabel)}</button>
      </article>`;
    }).join('');

    return `<article class="decision-card" id="${escapeHtml(decisionAnchor(decision))}" data-decision-card="${escapeHtml(decision.id)}" data-card-state="${cardState}"${isPending ? '' : ' data-read-only="true"'}${selectedOption ? ` data-selected-option="${escapeHtml(selectedOption)}"` : ''}${confirmedOption ? ` data-confirmed-option="${escapeHtml(confirmedOption.id)}"` : ''}>
      <div class="decision-card__header">
        <div class="decision-card__heading">
          <h4 class="decision-card__title">${escapeHtml(decision.title)}</h4>
          <p class="decision-card__question">${escapeHtml(decision.question)}</p>
        </div>
        <div class="decision-card__badges">${decisionStatusChip(decision.status)}${recordChip}</div>
      </div>
      <p class="decision-card__meta">来源：${escapeHtml(decision.source)} · <span class="mono">${escapeHtml(decision.id)}</span></p>
      ${confirmedLine}
      <div class="decision-options" data-layout="${previewLayout}">${optionsHTML}</div>
      <p class="decision-card__note">本地选择只写入浏览器 localStorage（键 <code>${escapeHtml(DECISION_STORAGE_PREFIX)}${escapeHtml(decision.id)}</code>），且只对「待确认」决策生效；已确认决策只读，不写本地选择、不导出，由维护者把选择落回 data.js。</p>
    </article>`;
  }

  // Task 8 前台账为空数组：只按 moduleIds 精确过滤，不凭关键词伪造条目。
  function ledgerForModule(moduleId) {
    if (!Array.isArray(externalData.ledger)) return [];
    return externalData.ledger.filter(
      (entry) => isRecord(entry) && Array.isArray(entry.moduleIds) && entry.moduleIds.includes(moduleId)
    );
  }

  function moduleListHTML(items, attribute) {
    return `<ul class="entity-list">${items
      .map((item, index) => `<li ${attribute}="${index}">${escapeHtml(item)}</li>`)
      .join('')}</ul>`;
  }

  function demoAreaHTML(module) {
    const isLive = module.demo.type === 'live';
    const placeholder = isLive ? '演示待接入（Task 11–13）' : '静态帧待生成（Task 14）';
    const frame = Array.isArray(module.demo.frame) ? module.demo.frame : [900, 720];

    // 令牌预览是 Task 7 的唯一演示页，直接内联 iframe，避免存在性探测延迟。
    if (module.id === 'motion-tokens' && isLive) {
      return `<div class="demo-area" data-demo-area data-demo-module="${escapeHtml(module.id)}" data-demo-type="${escapeHtml(module.demo.type)}" data-demo-ready="true">
        <iframe class="demo-frame demo-frame--live" data-demo-frame="live" data-token-frame src="${escapeHtml(module.demo.src)}" title="${escapeHtml(`${module.title} · 可操作演示`)}" width="${frame[0]}" height="${frame[1]}"></iframe>
      </div>`;
    }

    return `<div class="demo-area" data-demo-area data-demo-module="${escapeHtml(module.id)}" data-demo-type="${escapeHtml(module.demo.type)}">
      <p class="demo-placeholder" data-demo-placeholder="${escapeHtml(module.demo.type)}">${placeholder}</p>
    </div>`;
  }

  function evidenceListHTML(module) {
    const entries = Array.isArray(module.evidence) ? module.evidence : [];
    if (entries.length === 0) {
      return '<p class="empty-note">暂无已采集证据；真机截图与测试日志将在 Task 15 接入。</p>';
    }
    return `<ul class="entity-list">${entries
      .map((entry, index) => {
        if (!isRecord(entry)) return '';
        const meta = [entry.date, entry.version].filter(Boolean).map(escapeHtml).join(' · ');
        return `<li data-evidence="${index}">
          <span class="entity-title">${escapeHtml(entry.label || '证据')}</span>
          ${entry.path ? `<span class="entity-meta mono">${escapeHtml(entry.path)}</span>` : ''}
          ${meta ? `<span class="entity-meta">${meta}</span>` : ''}
        </li>`;
      })
      .join('')}</ul>`;
  }

  // 本地文件存在性探测：file:// 下 fetch 被拦截，样式表/图片子资源仍可加载。
  const assetProbeCache = new Map();

  function probeAsset(src, kind, callback) {
    const key = `${kind}:${src}`;
    if (assetProbeCache.has(key)) {
      callback(assetProbeCache.get(key));
      return;
    }

    let settled = false;
    const settle = (exists) => {
      if (settled) return;
      settled = true;
      assetProbeCache.set(key, exists);
      callback(exists);
    };

    if (kind === 'image') {
      const image = new Image();
      image.onload = () => settle(true);
      image.onerror = () => settle(false);
      image.src = src;
      return;
    }

    const probe = document.createElement('link');
    probe.rel = 'stylesheet';
    probe.media = 'not all';
    probe.href = src;
    probe.onload = () => {
      probe.remove();
      settle(true);
    };
    probe.onerror = () => {
      probe.remove();
      settle(false);
    };
    document.head.appendChild(probe);
  }

  function hydrateDemoAreas() {
    const areas = document.querySelectorAll('[data-demo-area]');

    for (const area of areas) {
      const moduleId = area.getAttribute('data-demo-module');
      const module = DATA.modules.find((candidate) => candidate.id === moduleId);
      if (!module) continue;
      if (area.querySelector('[data-demo-frame]')) continue;

      const isLive = module.demo.type === 'live';
      const frame = Array.isArray(module.demo.frame) ? module.demo.frame : [900, 720];
      const label = `${module.title} · ${isLive ? '可操作演示' : '静态帧'}`;

      probeAsset(module.demo.src, isLive ? 'document' : 'image', (exists) => {
        if (!exists || !area.isConnected) return;

        if (isLive) {
          area.innerHTML = `<iframe class="demo-frame demo-frame--live" data-demo-frame="live" src="${escapeHtml(module.demo.src)}" title="${escapeHtml(label)}" width="${frame[0]}" height="${frame[1]}"></iframe>`;
        } else {
          area.innerHTML = `<img class="demo-frame" data-demo-frame="static" src="${escapeHtml(module.demo.src)}" alt="${escapeHtml(label)}" width="${frame[0]}" height="${frame[1]}">`;
        }
        area.setAttribute('data-demo-ready', 'true');
      });
    }
  }

  function modulePageHTML() {
    const module = DATA.modules.find((candidate) => candidate.id === currentRoute.id);
    if (!module) return renderOverview();

    const moduleDecisions = decisionsForModule(module.id);
    const pending = pendingDecisionsForModule(module.id);
    const blockedReasons = moduleBlockReasons(module);
    const isBlocked = blockedReasons.length > 0;
    const groupLabel = GROUP_LABELS[module.group] || module.group;
    const demoLabel = module.demo.type === 'live' ? '可操作演示' : '静态帧';
    const frame = Array.isArray(module.demo.frame) ? module.demo.frame : [];
    const gaps = Array.isArray(module.gaps) ? module.gaps : [];
    const designHintParts = [demoLabel];
    if (frame.length === 2) designHintParts.push(`${frame[0]}×${frame[1]}`);
    if (moduleDecisions.length > 0) designHintParts.push(`${moduleDecisions.length} 条决策`);
    const designHint = designHintParts.join(' · ');
    const gapsHint = isBlocked
      ? (pending.length > 0 ? `${pending.length} 条待确认决策，确认前阻塞实现` : '设计待确认，确认前阻塞实现')
      : `${gaps.length} 条差距`;
    const sourceMocks = module.sourceMocks.length > 0
      ? module.sourceMocks.map(escapeHtml).join('、')
      : '无独立确认稿';
    const evidence = Array.isArray(module.evidence) ? module.evidence : [];
    const ledgerEntries = ledgerForModule(module.id);
    const hasLedger = Array.isArray(externalData.ledger);

    const decisionCardsHTML = moduleDecisions.length > 0
      ? `<div class="module-block" data-decisions-block>
          <h3 class="module-block__title">决策卡（${moduleDecisions.length}）</h3>
          <div class="decision-cards">${moduleDecisions.map(renderDecisionCard).join('')}</div>
        </div>`
      : '';

    const relatedDecisionsHTML = moduleDecisions.length > 0
      ? `<ul class="entity-list">${moduleDecisions.map((decision) => {
          const selection = readDecisionSelection(decision);
          const selectedOption = selection ? findDecisionOption(decision, selection.option) : null;
          const confirmedOption = decision.status === 'confirmed'
            ? findDecisionOption(decision, decision.confirmedOption)
            : null;
          const localChip = confirmedOption
            ? `<span class="decision-record-chip" data-record-chip="confirmed">已确认：${escapeHtml(confirmedOption.label)}</span>`
            : selection
              ? `<span class="decision-record-chip" data-record-chip="pending">待记录：${escapeHtml(selectedOption ? selectedOption.label : selection.option)}</span>`
              : '';
          return `<li data-related-decision="${escapeHtml(decision.id)}">
          <span class="entity-title">${escapeHtml(decision.title)} ${decisionStatusChip(decision.status)} ${localChip}</span>
          <span class="entity-meta">${escapeHtml(decision.question)}</span>
        </li>`;
        }).join('')}</ul>`
      : '<p class="empty-note">本模块暂无关联决策。</p>';

    const relatedGapsHTML = gaps.length > 0
      ? `<ul class="entity-list">${gaps
        .map((gap, index) => `<li data-related-gap="${index}">${escapeHtml(gap)}</li>`)
        .join('')}</ul>`
      : '<p class="empty-note">暂无差距记录。</p>';

    let ledgerBody;
    if (!hasLedger) {
      ledgerBody = '<p class="empty-note">台账尚未接入（Task 8）</p>';
    } else if (ledgerEntries.length === 0) {
      ledgerBody = `<p class="empty-note">暂无与「${escapeHtml(module.nav || module.title)}」相关的台账条目。</p>`;
    } else {
      ledgerBody = `<ol class="ledger-list">${ledgerEntries.map(ledgerEntryHTML).join('')}</ol>`;
    }

    return `<nav class="breadcrumb" aria-label="面包屑">
      <a href="#/overview">总览</a><span aria-hidden="true">/</span><span>模块</span><span aria-hidden="true">/</span><span>${escapeHtml(module.title)}</span>
    </nav>
    <header class="page-header">
      <div>
        <p class="eyebrow">模块 ${module.order} / ${DATA.modules.length} · ${escapeHtml(groupLabel)}</p>
        <h1>${escapeHtml(module.title)}</h1>
        <p class="page-lede">${escapeHtml(module.responsibility)}</p>
      </div>
      <div class="chip-row">${statusChip('design', module.designStatus)}${statusChip('impl', module.implStatus)}${isBlocked ? blockedChipHTML(blockedReasons) : ''}</div>
    </header>
    <section class="card module-section" data-section="responsibility" aria-labelledby="module-responsibility-title">
      <div class="card__header">
        <h2 id="module-responsibility-title">职责与范围</h2>
        <span class="card__hint">${escapeHtml(module.id)} · ${escapeHtml(module.batches.join(' / '))}</span>
      </div>
      <p class="module-lede">${escapeHtml(module.responsibility)}</p>
      <dl class="facts">
        <div><dt>所属分组</dt><dd>${escapeHtml(groupLabel)}</dd></div>
        <div><dt>实现批次</dt><dd>${escapeHtml(module.batches.join(' / '))}</dd></div>
        <div><dt>设计来源稿</dt><dd>${sourceMocks}</dd></div>
      </dl>
      ${module.sourceNote ? `<p class="module-note">${escapeHtml(module.sourceNote)}</p>` : ''}
    </section>
    <section class="card module-section" data-section="design" aria-labelledby="module-design-title">
      <div class="card__header">
        <h2 id="module-design-title">设计目标</h2>
        <span class="card__hint">${designHint}</span>
      </div>
      <div data-slot="design">
        ${demoAreaHTML(module)}
        ${module.id === 'motion-tokens' ? tokenPanelHTML() : ''}
        <div class="module-block">
          <h3 class="module-block__title">必须一致（${module.mustMatch.length} 条）</h3>
          ${moduleListHTML(module.mustMatch, 'data-must-match')}
        </div>
        ${decisionCardsHTML}
      </div>
    </section>
    <section class="card module-section" data-section="interactions" aria-labelledby="module-interactions-title">
      <div class="card__header">
        <h2 id="module-interactions-title">交互与状态</h2>
        <span class="card__hint">${module.interactions.length} 个交互 · ${module.states.length} 个状态</span>
      </div>
      <div class="module-columns">
        <div class="module-block">
          <h3 class="module-block__title">交互</h3>
          ${moduleListHTML(module.interactions, 'data-interaction')}
        </div>
        <div class="module-block">
          <h3 class="module-block__title">状态</h3>
          ${moduleListHTML(module.states, 'data-state')}
        </div>
      </div>
    </section>
    <section class="card module-section" data-section="implementation" aria-labelledby="module-implementation-title">
      <div class="card__header">
        <h2 id="module-implementation-title">当前实现与证据</h2>
        <span class="card__hint">${implStatusInfo(module.implStatus).label} · ${escapeHtml(module.acceptance.desktopVersion)}</span>
      </div>
      <div data-slot="implementation">
        <dl class="facts">
          <div><dt>实现状态</dt><dd>${statusChip('impl', module.implStatus)}</dd></div>
          <div><dt>实现门禁</dt><dd>${isBlocked ? blockedChipHTML(blockedReasons) : '<span class="status-chip" data-tone="done">可继续</span>'}</dd></div>
          <div><dt>验收测试</dt><dd>${escapeHtml(module.acceptance.tests)}</dd></div>
          <div><dt>真机截图</dt><dd>${module.acceptance.screenshots} 张</dd></div>
          <div><dt>文档同步</dt><dd>${module.acceptance.docs ? '已同步' : '未同步'}</dd></div>
          <div><dt>桌面对照版本</dt><dd class="mono">${escapeHtml(module.acceptance.desktopVersion)}</dd></div>
        </dl>
        <div class="module-block">
          <h3 class="module-block__title">证据（${evidence.length} 条）</h3>
          ${evidenceListHTML(module)}
        </div>
      </div>
    </section>
    <section class="card module-section" data-section="gaps" aria-labelledby="module-gaps-title">
      <div class="card__header">
        <h2 id="module-gaps-title">差距与待办</h2>
        <span class="card__hint">${gapsHint}</span>
      </div>
      <div data-slot="gaps">
        ${gaps.length > 0 ? moduleListHTML(gaps, 'data-gap') : '<p class="empty-note">暂无差距记录。</p>'}
      </div>
    </section>
    <section class="card module-section" data-section="code-map" aria-labelledby="module-code-map-title">
      <div class="card__header">
        <h2 id="module-code-map-title">代码映射</h2>
        <span class="card__hint">${module.codeMap.length} 条路径 · ${moduleDecisions.length} 条关联决策</span>
      </div>
      <div class="module-block">
        <h3 class="module-block__title">代码路径</h3>
        <ul class="code-map">${module.codeMap
          .map((entry, index) => `<li data-code-map-entry="${index}"><code>${escapeHtml(entry.path)}:${escapeHtml(entry.symbol)}</code></li>`)
          .join('')}</ul>
      </div>
      <div class="module-columns">
        <div class="module-block">
          <h3 class="module-block__title">关联决策</h3>
          ${relatedDecisionsHTML}
        </div>
        <div class="module-block">
          <h3 class="module-block__title">关联差距</h3>
          ${relatedGapsHTML}
        </div>
      </div>
    </section>
    <section class="card module-section" data-section="related-ledger" aria-labelledby="module-ledger-title">
      <div class="card__header">
        <h2 id="module-ledger-title">相关台账</h2>
        <span class="card__hint">${hasLedger ? `匹配 ${ledgerEntries.length} 条` : '等待台账抽取'}</span>
      </div>
      <p class="module-note">台账关键词：${module.ledgerTags.map(escapeHtml).join(' · ')}</p>
      ${ledgerBody}
    </section>`;
  }

  function batchRollupHTML(batch) {
    const modules = (batch.moduleIds || [])
      .map((id) => DATA.modules.find((module) => module.id === id))
      .filter(Boolean);
    if (modules.length === 0) return '<span class="mono">—</span>';
    const count = (status) => modules.filter((module) => module.implStatus === status).length;
    return `<span class="mono">${modules.length} 模块 · 验收 ${count('accepted')} · 待验 ${count('implemented')} · 进行中 ${count('in_progress')} · 未开始 ${count('not_started')}</span>`;
  }

  function batchesPageHTML() {
    const batches = DATA.batches;
    const accepted = batches.filter((batch) => batch.status === 'accepted').length;
    const inProgress = batches.filter((batch) => batch.status === 'in_progress').length;
    const rows = batches.map((batch) => `<tr>
      <td class="mono">${escapeHtml(batch.id)}</td>
      <td><strong>${escapeHtml(batch.title)}</strong></td>
      <td>${batchStatusChip(batch.status)}</td>
      <td data-batch-rollup>${batchRollupHTML(batch)}</td>
      <td>${escapeHtml(batch.acceptance)}</td>
    </tr>`).join('');

    return `${pageHeaderHTML('批次', `${batches.length} 个实现批次与验收口径。`, `<div class="page-meta"><span>已验收 ${accepted}</span><span>进行中 ${inProgress}</span></div>`)}
    <section class="card" aria-labelledby="batch-list-title">
      <div class="card__header">
        <h2 id="batch-list-title">批次列表</h2>
        <span class="card__hint">批次详情将在后续任务中补充</span>
      </div>
      <div class="table-wrap">
        <table class="table">
          <thead><tr><th>批次</th><th>名称</th><th>状态</th><th>模块汇总（只读）</th><th>验收口径</th></tr></thead>
          <tbody>${rows}</tbody>
        </table>
      </div>
    </section>`;
  }

  function ledgerPageHTML() {
    if (!Array.isArray(externalData.ledger)) {
      return `${pageHeaderHTML('台账', '需求台账与历史变更记录。', '<div class="page-meta"><span>数据源 docs/REQUIREMENTS-LEDGER.md</span></div>')}
      <section class="card" aria-labelledby="ledger-empty-title">
        <div class="card__header"><h2 id="ledger-empty-title">台账时间线</h2><span class="card__hint">等待抽取</span></div>
        <p class="empty-note">台账尚未接入（Task 8）</p>
      </section>`;
    }
    const since = (isRecord(ledgerGlobal) && ledgerGlobal.since) || '2026-10-26';
    const all = externalData.ledger
      .filter((entry) => isRecord(entry) && typeof entry.text === 'string' && entry.text.trim())
      .map((entry, index) => ({ entry, index }))
      .sort((left, right) => {
        const byDate = String(right.entry.date || '').localeCompare(String(left.entry.date || ''));
        return byDate !== 0 ? byDate : left.index - right.index;
      })
      .map(({ entry }) => entry);
    const entries = ledgerShowAll ? all : all.filter((entry) => String(entry.date || '') >= since);
    const unclassified = entries.filter((entry) => !Array.isArray(entry.moduleIds) || entry.moduleIds.length === 0).length;
    const rows = entries.length === 0
      ? '<p class="empty-note">当前范围内没有台账条目。</p>'
      : `<ol class="ledger-list" data-ledger-list>${entries.map((entry) => {
          const moduleLinks = (Array.isArray(entry.moduleIds) ? entry.moduleIds : [])
            .map((moduleId) => modulesInOrder().find((module) => module.id === moduleId))
            .filter(Boolean)
            .map((module) => `<a class="ledger-row__module" href="${moduleHref(module)}">${escapeHtml(module.nav || module.title)}</a>`)
            .join('');
          const batch = entry.batch ? `<span class="ledger-row__batch">${escapeHtml(entry.batch)}</span>` : '';
          const meta = [batch, moduleLinks || '<span class="ledger-row__unclassified">未分类</span>'].filter(Boolean).join(' ');
          return `<li class="ledger-row" data-ledger-entry data-date="${escapeHtml(entry.date || '')}">
            <span class="ledger-row__date">${escapeHtml(entry.date || '—')}</span>
            <div class="ledger-row__body"><p class="ledger-row__text">${escapeHtml(entry.text)}</p><p class="ledger-row__meta">${meta}</p></div>
          </li>`;
        }).join('')}</ol>`;
    return `${pageHeaderHTML('台账', '需求台账与历史变更记录：默认只看 V1（2026-10-26 起），可切换全部历史。', '<div class="page-meta"><span>数据源 docs/REQUIREMENTS-LEDGER.md</span></div>')}
    <section class="card" aria-labelledby="ledger-list-title" data-ledger-scope="${ledgerShowAll ? 'all' : 'v1'}">
      <div class="card__header">
        <h2 id="ledger-list-title">台账时间线</h2>
        <span class="card__hint">${entries.length} 条 · ${ledgerShowAll ? '全部历史' : `V1（${since} 起）`}${unclassified ? ` · ${unclassified} 条未分类` : ''}</span>
        <button type="button" class="button button--small" data-ledger-toggle>${ledgerShowAll ? '只看 V1' : '显示全部历史'}</button>
      </div>
      ${rows}
    </section>`;
  }

  function projectPageHTML() {
    const project = window.DASHBOARD_PROJECT;
    if (!isRecord(project)) {
      return `${pageHeaderHTML('项目', '项目交接、架构与版本信息。', '<div class="page-meta"><span>数据源 docs/HANDOVER.md</span></div>')}
      <section class="card"><div class="card__header"><h2>项目概况</h2><span class="card__hint">等待抽取</span></div>
      <p class="empty-note">项目数据尚未接入。</p></section>`;
    }
    const list = (items, attribute) => `<ul class="entity-list">${(items || []).map((item, index) => `<li ${attribute}="${index}">${escapeHtml(item)}</li>`).join('')}</ul>`;
    const architecture = (project.architecture || []).map((item, index) => `<div class="project-block" data-project-block="architecture-${index}"><h3>${escapeHtml(item.title)}</h3><p>${escapeHtml(item.body)}</p></div>`).join('');
    const versions = (project.versions || []).map((item) => `<div class="project-version"><span class="mono">${escapeHtml(item.version)}</span><span>${escapeHtml(item.note)}</span></div>`).join('');
    return `${pageHeaderHTML('项目', '项目交接、架构、技术栈、版本、已实现与待办。', `<div class="page-meta"><span>数据源 ${escapeHtml(project.source)}</span><span>${escapeHtml(project.generatedAt)}</span></div>`)}
    <p class="module-note">${escapeHtml(project.note)}</p>
    <section class="card" data-project-section="architecture" aria-labelledby="project-architecture-title">
      <div class="card__header"><h2 id="project-architecture-title">架构</h2><span class="card__hint">${project.architecture.length} 个模块</span></div>
      <div class="project-grid">${architecture}</div>
    </section>
    <section class="card" data-project-section="stack" aria-labelledby="project-stack-title">
      <div class="card__header"><h2 id="project-stack-title">技术栈</h2><span class="card__hint">${project.stack.length} 项</span></div>
      ${list(project.stack, 'data-project-stack')}
    </section>
    <section class="card" data-project-section="versions" aria-labelledby="project-versions-title">
      <div class="card__header"><h2 id="project-versions-title">版本</h2><span class="card__hint">Release / 桌面副本 / 分支</span></div>
      <div class="project-versions">${versions}</div>
    </section>
    <section class="card" data-project-section="features" aria-labelledby="project-features-title">
      <div class="card__header"><h2 id="project-features-title">已实现</h2><span class="card__hint">${project.features.length} 项</span></div>
      ${list(project.features, 'data-project-feature')}
    </section>
    <section class="card" data-project-section="todos" aria-labelledby="project-todos-title">
      <div class="card__header"><h2 id="project-todos-title">待办</h2><span class="card__hint">${project.todos.length} 项</span></div>
      ${list(project.todos, 'data-project-todo')}
    </section>`;
  }

  function archivePageHTML() {
    const entries = Array.isArray(DATA.archive) ? DATA.archive : [];
    const rows = entries.map((entry) => `<li class="record">
      <div>
        <p class="record__title">${escapeHtml(entry.title)}</p>
        <p class="record__meta">来源 ${escapeHtml(entry.source)} · 被「${escapeHtml(entry.replacedBy)}」取代</p>
      </div>
      <span class="record__meta">${entry.link ? `<a href="${escapeHtml(entry.link)}" target="_blank" rel="noopener" data-archive-link>${escapeHtml(entry.link)}</a>` : '—'}</span>
      <span class="record__date">${escapeHtml(entry.date)}</span>
    </li>`).join('');

    return `${pageHeaderHTML('归档', `${entries.length} 条已被取代的设计与文档记录，只读保留。`)}
    <section class="card" aria-labelledby="archive-list-title">
      <div class="card__header">
        <h2 id="archive-list-title">归档条目</h2>
        <span class="card__hint">旧稿仅作追溯，不作为实现依据</span>
      </div>
      <ul class="record-list">${rows}</ul>
    </section>`;
  }

  function termsPageHTML() {
    const terms = Array.isArray(DATA.terms) ? DATA.terms : [];
    const rows = terms.map((entry) => `<div class="term">
      <dt>${escapeHtml(entry.term)}</dt>
      <dd>${escapeHtml(entry.definition)}</dd>
    </div>`).join('');

    return `${pageHeaderHTML('术语', `${terms.length} 个仪表盘与设计流程术语。`)}
    <section class="card" aria-labelledby="terms-list-title">
      <div class="card__header">
        <h2 id="terms-list-title">术语文档</h2>
        <span class="card__hint">状态与验收口径的统一解释</span>
      </div>
      <dl class="term-list">${rows}</dl>
    </section>`;
  }

  function pageHTML() {
    switch (currentRoute.name) {
      case 'module':
        return modulePageHTML();
      case 'batches':
        return batchesPageHTML();
      case 'ledger':
        return ledgerPageHTML();
      case 'project':
        return projectPageHTML();
      case 'archive':
        return archivePageHTML();
      case 'terms':
        return termsPageHTML();
      case 'overview':
      default:
        return renderOverview();
    }
  }

  function pageTitle() {
    if (currentRoute.name === 'module' && hasData()) {
      const module = DATA.modules.find((candidate) => candidate.id === currentRoute.id);
      if (module) return module.title;
    }
    return ROUTE_LABELS[currentRoute.name] || ROUTE_LABELS.overview;
  }

  function selfTestResult() {
    const modules = hasData() ? modulesInOrder() : [];
    const result = {
      route: currentRoute.path,
      modules: modules.length,
      navItems: document.querySelectorAll('.sidebar nav a').length,
      moduleRoutes: modules.map((module) => moduleHref(module)),
      exportDecisions: typeof window.__exportDecisions === 'function' ? 'function' : typeof window.__exportDecisions,
      exportTokens: typeof window.__exportTokens === 'function' ? 'function' : typeof window.__exportTokens
    };

    if (currentRoute.name === 'module') {
      result.tokenPanel = Boolean(document.querySelector('[data-token-panel]'));
      result.tokenFrame = Boolean(document.querySelector('[data-token-frame]'));
    }

    if (currentRoute.name === 'overview' && hasData()) {
      const progress = computeProgress();
      const decisions = Array.isArray(DATA.decisions) ? DATA.decisions : [];
      result.overview = {
        completion: progress.completion,
        pendingDecisions: decisions.filter((decision) => decision.status === 'pending').length,
        stale: staleState() !== null,
        ledgerLoaded: Array.isArray(externalData.ledger)
      };
    }

    return JSON.stringify(result);
  }

  function appendSelfTest() {
    if (new URLSearchParams(window.location.search).get('selftest') !== '1') return;

    const previous = document.querySelector('pre[data-selftest]');
    if (previous) previous.remove();

    const output = document.createElement('pre');
    output.setAttribute('data-selftest', 'ok');
    output.setAttribute('aria-hidden', 'true');
    output.textContent = selfTestResult();
    document.body.appendChild(output);
  }

  // 确定性测试钩子：
  // ?decisiontest=1 在 dock 选择 D-dock-geometry=confirmed；
  // ?decisiontest=confirmed 临时把该决策标为已确认并写入陈旧本地键，验证只读。
  let decisionTestRunning = false;

  function applyDecisionTestFixture() {
    const mode = new URLSearchParams(window.location.search).get('decisiontest');
    if (!mode) return;
    if (mode === '1') {
      // 真实数据中的 D-dock-geometry 已确认；测试钩子在内存里恢复为待确认，
      // 以继续验证「点选 → localStorage → 阻塞」链路。
      const decision = findDecision('D-dock-geometry');
      if (!decision) return;
      decision.status = 'pending';
      delete decision.confirmedOption;
      return;
    }
    if (mode !== 'confirmed') return;

    const decision = findDecision('D-dock-geometry');
    if (!decision) return;
    decision.status = 'confirmed';
    decision.confirmedOption = 'current';
    // 模拟旧版仪表盘留下的陈旧本地选择：已确认后必须忽略。
    storageSet(`${DECISION_STORAGE_PREFIX}${decision.id}`, 'confirmed');
    storageSet(`${DECISION_STORAGE_PREFIX}${decision.id}${DECISION_STORAGE_AT_SUFFIX}`, '2026-10-01T00:00:00.000Z');
  }

  function decisionTestPayload() {
    const mode = new URLSearchParams(window.location.search).get('decisiontest');
    if (mode === 'confirmed') return confirmedDecisionTestPayload();

    const button = document.querySelector('[data-decision="D-dock-geometry"][data-option="confirmed"]');
    if (!button) return null;

    button.click();

    const card = document.querySelector('[data-decision-card="D-dock-geometry"]');
    const main = document.querySelector('main[data-page="module"]');
    const moduleId = main ? main.getAttribute('data-module-id') : null;
    const module = moduleId ? DATA.modules.find((candidate) => candidate.id === moduleId) : null;
    const decision = findDecision('D-dock-geometry');
    let stored = null;
    try {
      stored = window.localStorage.getItem(`${DECISION_STORAGE_PREFIX}D-dock-geometry`);
    } catch (error) {
      // 记录不可用时保持 null，让烟测能识别。
    }

    return {
      mode: 'pending',
      chosen: button.getAttribute('data-option'),
      stored,
      exported: window.__exportDecisions(),
      cardState: card ? card.getAttribute('data-card-state') : null,
      decisionStatus: decision ? decision.status : null,
      blockedModule: module
        ? { id: module.id, blocked: moduleIsBlocked(module), reasons: moduleBlockReasons(module) }
        : null
    };
  }

  function confirmedDecisionTestPayload() {
    const decision = findDecision('D-dock-geometry');
    const card = document.querySelector('[data-decision-card="D-dock-geometry"]');
    const button = document.querySelector('[data-decision="D-dock-geometry"][data-option="current"]');
    const staleStored = storageGet(`${DECISION_STORAGE_PREFIX}D-dock-geometry`);

    // 只读卡片上的按钮是 disabled；click() 不应产生任何本地记录。
    if (button) button.click();

    return {
      mode: 'confirmed',
      decisionStatus: decision ? decision.status : null,
      confirmedOption: card ? card.getAttribute('data-confirmed-option') : null,
      cardState: card ? card.getAttribute('data-card-state') : null,
      readOnly: card ? card.getAttribute('data-read-only') : null,
      recordChip: Boolean(card && card.querySelector('[data-record-chip]')),
      buttonDisabled: button ? button.disabled : null,
      staleStored,
      stored: storageGet(`${DECISION_STORAGE_PREFIX}D-dock-geometry`),
      exported: window.__exportDecisions()
    };
  }

  function appendDecisionTest() {
    if (!new URLSearchParams(window.location.search).get('decisiontest')) return;
    if (decisionTestRunning) return;

    const previous = document.querySelector('pre[data-decisiontest]');
    if (previous) previous.remove();

    decisionTestRunning = true;
    let payload = null;
    try {
      payload = decisionTestPayload();
    } finally {
      decisionTestRunning = false;
    }
    if (!payload) return;

    const output = document.createElement('pre');
    output.setAttribute('data-decisiontest', 'ok');
    output.setAttribute('aria-hidden', 'true');
    output.textContent = JSON.stringify(payload);
    document.body.appendChild(output);
  }

  function handleDecisionClick(event) {
    const target = event.target;
    if (!target || typeof target.closest !== 'function') return;

    const button = target.closest('[data-decision][data-option]');
    if (!button) return;

    const decisionId = button.getAttribute('data-decision');
    const optionId = button.getAttribute('data-option');
    if (!recordDecisionSelection(decisionId, optionId)) return;

    event.preventDefault();
    const scrollX = window.scrollX;
    const scrollY = window.scrollY;
    renderRoute();
    try {
      window.scrollTo(scrollX, scrollY);
    } catch (error) {
      // 忽略：滚动位置恢复失败不影响记录。
    }

    // 重渲染会替换按钮节点；把焦点交还给同一选项，键盘操作不丢位置。
    const buttons = document.querySelectorAll('[data-decision][data-option]');
    for (const candidate of buttons) {
      if (
        candidate.getAttribute('data-decision') === decisionId &&
        candidate.getAttribute('data-option') === optionId
      ) {
        try {
          candidate.focus({ preventScroll: true });
        } catch (error) {
          // 忽略：旧环境不支持 focus options。
        }
        break;
      }
    }
  }

  function scrollToRouteAnchor() {
    if (!currentRoute.anchor) return;
    const target = document.getElementById(currentRoute.anchor);
    if (!target) return;
    try {
      target.scrollIntoView({ block: 'start' });
    } catch (error) {
      // 忽略：旧环境不支持 scroll options。
    }
  }

  function renderRoute() {
    currentRoute = parseRoute(window.location.hash);

    const app = document.getElementById('app');
    if (!app) return;

    if (!hasData()) {
      app.innerHTML = `<main data-page="${currentRoute.name}" data-route="${escapeHtml(currentRoute.path)}">
        <header class="page-header"><div><p class="eyebrow">FlowFinder 设计仪表盘</p><h1>数据未加载</h1><p class="page-lede">请确认 assets/data.js 已在本页之前加载。</p></div></header>
      </main>`;
      document.title = '数据未加载 · FlowFinder 设计仪表盘';
      return;
    }

    const moduleAttribute =
      currentRoute.name === 'module' ? ` data-module-id="${escapeHtml(currentRoute.id)}"` : '';
    const anchorAttribute = currentRoute.anchor ? ` data-anchor="${escapeHtml(currentRoute.anchor)}"` : '';
    app.innerHTML = `${sidebarHTML()}<main data-page="${currentRoute.name}" data-route="${escapeHtml(currentRoute.path)}"${moduleAttribute}${anchorAttribute}>${pageHTML()}</main>`;
    document.title = `${pageTitle()} · FlowFinder 设计仪表盘`;
    if (currentRoute.name === 'module') {
      hydrateDemoAreas();
      bindTokenPanel();
      if (new URLSearchParams(window.location.search).get('tokentest') === '1') runTokenTest(false);
      scrollToRouteAnchor();
    }
    appendSelfTest();
    appendDecisionTest();
  }

  window.__exportDecisions = exportDecisions;
  window.__exportTokens = exportTokens;
  window.__dashboardSelfTest = selfTestResult;

  function init() {
    normalizeInitialHash();
    ensureDecisionTestRoute();
    ensureTokenTestRoute();
    applyDecisionTestFixture();
    window.addEventListener('hashchange', renderRoute);
    window.addEventListener('message', handleTokenMessage);
    document.addEventListener('click', handleDecisionClick);
    document.addEventListener('click', (event) => {
      if (!event.target.closest('[data-ledger-toggle]')) return;
      ledgerShowAll = !ledgerShowAll;
      renderRoute();
    });
    renderRoute();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init, { once: true });
  } else {
    init();
  }
})();
