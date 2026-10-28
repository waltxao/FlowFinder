/*
 * FlowFinder 设计仪表盘 — SPA 壳与 hash 路由。
 * 纯静态实现：只读取 window.DASHBOARD_DATA，不使用网络、fetch 或外部依赖。
 */
(function () {
  'use strict';

  const DATA = window.DASHBOARD_DATA;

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

  let currentRoute = { name: 'overview', id: null, path: 'overview' };

  function hasData() {
    return Boolean(DATA && Array.isArray(DATA.modules) && Array.isArray(DATA.batches));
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

  function moduleHref(module) {
    return `#/module/${encodeURIComponent(module.id)}`;
  }

  function parseRoute(hash) {
    const overviewRoute = { name: 'overview', id: null, path: 'overview' };
    const raw = String(hash || '')
      .replace(/^#/, '')
      .replace(/^\/+/, '')
      .replace(/\/+$/, '');

    if (!raw) return overviewRoute;

    const segments = raw.split('/').filter(Boolean);
    if (segments.length === 0) return overviewRoute;

    if (segments[0] === 'module') {
      if (segments.length !== 2 || !segments[1]) return overviewRoute;

      let id;
      try {
        id = decodeURIComponent(segments[1]);
      } catch (error) {
        return overviewRoute;
      }

      if (!hasData() || !DATA.modules.some((module) => module.id === id)) {
        return overviewRoute;
      }
      return { name: 'module', id, path: `module/${id}` };
    }

    if (segments.length === 1 && Object.prototype.hasOwnProperty.call(ROUTE_LABELS, segments[0])) {
      return { name: segments[0], id: null, path: segments[0] };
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
      completion: modules.length === 0 ? 0 : Math.round((weighted / modules.length) * 100)
    };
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

  function overviewPageHTML() {
    const { modules, totals, weighted, completion } = computeProgress();
    const decisions = Array.isArray(DATA.decisions) ? DATA.decisions : [];
    const pendingDecisions = decisions.filter((decision) => decision.status === 'pending').length;
    const meta = DATA.meta || {};

    return `<header class="page-header">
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
      <article class="stat-card stat-card--hero" data-stat="completion" data-value="${completion}">
        <span class="stat-label">完成度</span>
        <strong class="stat-value">${completion}%</strong>
        <span class="stat-hint">按实现状态加权 · 分母 ${modules.length} 个模块</span>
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
      <article class="stat-card" data-stat="modules-accepted" data-value="${totals.accepted}">
        <span class="stat-label">验收通过</span>
        <strong class="stat-value">${totals.accepted}</strong>
        <span class="stat-hint">设计、实现与证据齐全</span>
      </article>
      <article class="stat-card" data-stat="pending-decisions" data-value="${pendingDecisions}">
        <span class="stat-label">待确认决策</span>
        <strong class="stat-value">${pendingDecisions}</strong>
        <span class="stat-hint">确认前阻塞对应实现</span>
      </article>
    </section>
    <section class="card" aria-labelledby="module-status-title">
      <div class="card__header">
        <h2 id="module-status-title">模块状态</h2>
        <span class="card__hint">${totals.implemented + totals.accepted} 个已实现 · ${pendingDecisions} 个决策待确认</span>
      </div>
      <div class="table-wrap">
        <table class="table">
          <thead><tr><th>模块</th><th>设计状态</th><th>实现状态</th><th>批次</th><th></th></tr></thead>
          <tbody>${modules.map(moduleTableRow).join('')}</tbody>
        </table>
      </div>
    </section>
    <p class="formula-note">完成度权重：未开始 0 · 进行中 0.4 · 已实现待验 0.75 · 验收通过 1；当前加权 ${weighted.toFixed(2)} / ${modules.length}。</p>`;
  }

  function modulePageHTML() {
    const module = DATA.modules.find((candidate) => candidate.id === currentRoute.id);
    if (!module) return overviewPageHTML();

    const decisions = Array.isArray(DATA.decisions) ? DATA.decisions : [];
    const pending = decisions.filter(
      (decision) => decision.moduleId === module.id && decision.status === 'pending'
    );
    const gaps = module.gaps.length > 0 ? module.gaps.map(escapeHtml).join('；') : '暂无差距记录';

    return `<nav class="breadcrumb" aria-label="面包屑">
      <a href="#/overview">总览</a><span aria-hidden="true">/</span><span>模块</span><span aria-hidden="true">/</span><span>${escapeHtml(module.title)}</span>
    </nav>
    <header class="page-header">
      <div>
        <p class="eyebrow">模块 ${module.order} / ${DATA.modules.length}</p>
        <h1>${escapeHtml(module.title)}</h1>
        <p class="page-lede">${escapeHtml(module.responsibility)}</p>
      </div>
      <div class="chip-row">${statusChip('design', module.designStatus)}${statusChip('impl', module.implStatus)}</div>
    </header>
    <section class="card" aria-labelledby="module-skeleton-title">
      <div class="card__header">
        <h2 id="module-skeleton-title">模块页骨架</h2>
        <span class="card__hint">七段模板由后续任务填充</span>
      </div>
      <dl class="facts">
        <div><dt>批次</dt><dd>${escapeHtml(module.batches.join(' / '))}</dd></div>
        <div><dt>演示类型</dt><dd>${module.demo.type === 'live' ? '可操作演示' : '静态帧'}</dd></div>
        <div><dt>待确认决策</dt><dd>${pending.length > 0 ? pending.map((decision) => escapeHtml(decision.title)).join('、') : '无'}</dd></div>
        <div><dt>差距</dt><dd>${gaps}</dd></div>
      </dl>
      <p class="placeholder">本模块的「职责与范围 / 设计目标 / 交互与状态 / 当前实现与证据 / 差距与待办 / 代码映射 / 相关台账」将在后续任务中展开。</p>
    </section>`;
  }

  function batchesPageHTML() {
    const batches = DATA.batches;
    const accepted = batches.filter((batch) => batch.status === 'accepted').length;
    const inProgress = batches.filter((batch) => batch.status === 'in_progress').length;
    const rows = batches.map((batch) => `<tr>
      <td class="mono">${escapeHtml(batch.id)}</td>
      <td><strong>${escapeHtml(batch.title)}</strong></td>
      <td>${batchStatusChip(batch.status)}</td>
      <td>${batch.moduleIds.length}</td>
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
          <thead><tr><th>批次</th><th>名称</th><th>状态</th><th>模块数</th><th>验收口径</th></tr></thead>
          <tbody>${rows}</tbody>
        </table>
      </div>
    </section>`;
  }

  function ledgerPageHTML() {
    return `${pageHeaderHTML('台账', '需求台账与历史变更记录。', '<div class="page-meta"><span>数据源 docs/REQUIREMENTS-LEDGER.md</span></div>')}
    <section class="card" aria-labelledby="ledger-placeholder-title">
      <div class="card__header">
        <h2 id="ledger-placeholder-title">台账时间线</h2>
        <span class="card__hint">抽取任务完成后接入</span>
      </div>
      <p class="placeholder">台账抽取尚未接入。完成台账抽取任务后，这里将按日期展示历史条目，并映射到对应模块与批次。</p>
    </section>`;
  }

  function projectPageHTML() {
    return `${pageHeaderHTML('项目', '项目交接、架构与版本信息。', '<div class="page-meta"><span>数据源 docs/HANDOVER.md</span></div>')}
    <section class="card" aria-labelledby="project-placeholder-title">
      <div class="card__header">
        <h2 id="project-placeholder-title">项目概况</h2>
        <span class="card__hint">抽取任务完成后接入</span>
      </div>
      <p class="placeholder">项目页数据将从交接文档抽取；抽取完成前仅保留页面骨架。</p>
    </section>`;
  }

  function archivePageHTML() {
    const entries = Array.isArray(DATA.archive) ? DATA.archive : [];
    const rows = entries.map((entry) => `<li class="record">
      <div>
        <p class="record__title">${escapeHtml(entry.title)}</p>
        <p class="record__meta">来源 ${escapeHtml(entry.source)} · 被「${escapeHtml(entry.replacedBy)}」取代</p>
      </div>
      <span class="record__meta">${escapeHtml(entry.link)}</span>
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
        return overviewPageHTML();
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
    return JSON.stringify({
      route: currentRoute.path,
      modules: modules.length,
      navItems: document.querySelectorAll('.sidebar nav a').length,
      moduleRoutes: modules.map((module) => moduleHref(module))
    });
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
    app.innerHTML = `${sidebarHTML()}<main data-page="${currentRoute.name}" data-route="${escapeHtml(currentRoute.path)}"${moduleAttribute}>${pageHTML()}</main>`;
    document.title = `${pageTitle()} · FlowFinder 设计仪表盘`;
    appendSelfTest();
  }

  window.__dashboardSelfTest = selfTestResult;

  function init() {
    normalizeInitialHash();
    window.addEventListener('hashchange', renderRoute);
    renderRoute();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init, { once: true });
  } else {
    init();
  }
})();
