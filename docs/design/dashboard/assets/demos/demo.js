/* FlowFinder 设计演示：主窗口 / 侧栏 / 底坞。数值取自确认稿，无外部依赖。 */
(function () {
  'use strict';
  const kind = document.body.dataset.demoKind || 'main';
  const params = new URLSearchParams(location.search);
  const files = [
    { n: 'FlowFinder.app', k: '文件夹', s: '—', d: '10月20日 00:39', tags: [], ic: '▦', c: '#8fd0ff' },
    { n: '5303c407fcba8563b4f7ecaa393e08a0.png', k: 'PNG 图像', s: '305 KB', d: '10月1日 14:56', tags: ['工作'], extra: '2800 × 1800 像素', ic: '▧', c: '#4c9aff' },
    { n: '截屏2026-10-01 下午2.54.21 (2).png', k: 'PNG 图像', s: '6.9 MB', d: '10月1日 14:54', tags: [], ic: '▧', c: '#4c9aff' },
    { n: '截屏2026-10-01 下午2.54.21.png', k: 'PNG 图像', s: '7.2 MB', d: '10月1日 14:54', tags: [], ic: '▧', c: '#4c9aff' },
    { n: '截屏2026-10-01 下午3.34.10 (2).png', k: 'PNG 图像', s: '4.8 MB', d: '10月1日 15:34', tags: [], ic: '▧', c: '#4c9aff' },
    { n: '截屏2026-10-09 晚上9.08.49.png', k: 'PNG 图像', s: '8.6 MB', d: '10月9日 21:08', tags: [], ic: '▧', c: '#4c9aff' },
    { n: '生育福利管理办法（第三版）.docx', k: 'Word 文档', s: '43 KB', d: '10月1日 13:08', tags: [], ic: '▤', c: '#3d8bfd' },
    { n: 'FlowFinder-v080-布局对比.png', k: 'PNG 图像', s: '1.1 MB', d: '10月17日 20:46', tags: ['个人'], ic: '▧', c: '#4c9aff' },
    { n: 'FlowFinder-v080-侧栏细节.png', k: 'PNG 图像', s: '106 KB', d: '10月17日 22:22', tags: [], ic: '▧', c: '#4c9aff' },
    { n: 'cover+10%.mp3', k: 'MP3 音频', s: '180 KB', d: '10月28日 10:09', tags: [], ic: '♪', c: '#a06bff' },
    { n: 'copy-v3.json', k: 'JSON', s: '34 KB', d: '10月28日 10:13', tags: [], ic: '▤', c: '#ff9f0a' },
    { n: 'fav', k: '文件夹', s: '—', d: '10月28日 07:24', tags: [], ic: '▦', c: '#8fd0ff' }
  ];
  const rightFiles = [
    { n: '项目报告.docx', k: 'Word 文档', s: '1.8 MB', d: '10月27日 08:45', tags: ['工作'], ic: '▤', c: '#3d8bfd' },
    { n: '数据统计.xlsx', k: 'Excel 表格', s: '3.4 MB', d: '10月26日 16:20', tags: [], ic: '▦', c: '#34c759' },
    { n: '演示文稿.pptx', k: 'PowerPoint', s: '12 MB', d: '10月25日 11:10', tags: [], ic: '▤', c: '#ff9f0a' },
    { n: '设计源文件.psd', k: 'PSD 图像', s: '56 MB', d: '10月18日 17:35', tags: [], ic: '▧', c: '#a06bff' }
  ];
  const state = {
    theme: params.get('theme') === 'dark' ? 'dark' : 'light',
    mode: params.get('mode') === 'dual' ? 'dual' : 'single',
    tier: params.get('tier') || 'collapsed',
    geometry: params.get('geometry') === 'current' ? 'current' : 'confirmed',
    scroll: params.get('scroll') === '1' ? 1 : 0,
    focus: 'left',
    sel: 1,
    tagFilter: new Set()
  };
  const $ = (s) => document.querySelector(s);
  const root = document.getElementById('demo');
  const esc = (v) => String(v).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

  function sidebarHTML() {
    return `<aside class="side">
      <div class="brand">FlowFinder</div>
      <div class="sect">个人收藏</div>
      ${['桌面', '文档', '下载', '应用程序'].map((name, i) => `<div class="item ${i === 0 ? 'on' : ''}"><span class="ic">▦</span>${name}</div>`).join('')}
      <div class="sect">位置</div>
      <div class="dev"><div class="r"><span class="ic">▣</span>Macintosh HD</div><div class="cap">15.8 GB 可用，共 245 GB</div><div class="bar"><i class="warn" style="width:94%"></i></div></div>
      <div class="dev"><div class="r"><span class="ic">▣</span>Iris-Data</div><div class="cap">586 GB 可用，共 1 TB</div><div class="bar"><i style="width:42%"></i></div></div>
      <div class="dev"><div class="r"><span class="ic">▣</span>Parallels Desktop</div><div class="cap">168 MB 可用，共 669 MB</div><div class="bar"><i style="width:75%"></i></div></div>
      <div class="sect">标签</div>
      <div class="tags">${[['重要', 'rgba(255,59,48,.14)', '#b8342a'], ['工作', 'rgba(10,132,255,.14)', '#0a63c4'], ['个人', 'rgba(52,199,89,.14)', '#1d8a3c']]
        .map(([name, bg, fg]) => `<span class="tchip" data-tag="${name}" style="background:${bg};color:${fg}">${name}${name === '个人' ? ' <b>1</b>' : ''}</span>`).join('')}</div>
    </aside>`;
  }
  function topbarHTML() {
    return `<div class="topbar"><span class="gtab on">● 桌面</span><span class="gtab">AI 生图</span><span class="tc">+</span><span style="margin-left:auto"></span><span class="tc">⌕</span><span class="tc">⚒</span></div>`;
  }
  function rowsHTML() {
    return files.map((f, i) => {
      const hidden = state.tagFilter.size && ![...state.tagFilter].every((tag) => f.tags.includes(tag));
      const dot = f.tags.length ? `<span class="dot" style="background:${f.tags[0] === '工作' ? '#0a84ff' : '#34c759'}"></span>` : '';
      return `<div class="row ${state.sel === i ? 'sel' : ''}" data-i="${i}" style="${hidden ? 'display:none' : ''}">
        <span class="rn"><span class="fic" style="background:${f.c}">${f.ic}</span><span>${esc(f.n)}</span>${dot}</span>
        <span class="size">${f.s}</span><span class="date">${f.d}</span>
      </div>`;
    }).join('');
  }
  function panelHTML() {
    return `<div class="panel">
      <div class="hero"><h3>桌面</h3><span class="n">13 项 · 36.6 MB</span><span class="path"><b>Iris</b> › Users › waltxao › <b>Desktop</b></span><span class="chev">⌃</span></div>
      <div class="colhead"><span>名称</span><span class="size">大小</span><span class="date">修改日期</span></div>
      <div class="rows" data-rows>${rowsHTML()}</div>
      ${dockHTML()}
      <span class="toolcircle">⚒</span>
    </div>`;
  }
  function dockHTML() {
    const f = files[state.sel] || files[0];
    return `<div class="dock" data-dock>
      <div class="pillrow"><span class="thumb" style="background:${f.c}">${f.ic}</span><div style="min-width:0"><div class="dn">${esc(f.n)}</div><div class="ds">${f.s} · ${f.k}</div></div><span class="dchev">⌄</span></div>
      <div class="cardbody">
        <span class="topacts"><span class="act">↗</span><span class="act">⧉</span><span class="act">→</span><span class="act">···</span></span>
        <div class="bodyrow"><span class="prev" style="background:${f.c}">${f.ic}</span>
          <div class="meta">
            <div class="mcell"><b>种类</b><span>${f.k}</span></div><div class="mcell"><b>大小</b><span>${f.s}</span></div><div class="mcell"><b>尺寸</b><span>${f.extra || '—'}</span></div>
            <div class="mcell"><b>修改</b><span>${f.d}</span></div><div class="mcell"><b>标签</b><span>${f.tags.join('、') || '无标签'}</span></div><div class="mcell"><b>位置</b><span>Desktop</span></div>
          </div>
        </div>
        <div class="extras"><div class="tagrow"><span class="tagpill">${f.tags[0] || '工作'}</span><span class="ghost">+ 编辑标签</span></div><div class="desc">双击添加说明</div></div>
      </div>
      <div class="handle"><span class="ht" style="background:${f.c}">${f.ic}</span><div style="min-width:0;flex:1"><div class="hn">${esc(f.n)}</div><div class="hs">${f.s} · ${f.k}</div></div><span class="dchev">⌄</span></div>
    </div>`;
  }
  function dualHTML() {
    const pane = (side, active) => `<section class="pane2 ${active ? 'active' : ''}" data-pane2="${side}">
      <div class="p2tabs"><span class="p2tab on">${side === 'left' ? '桌面' : '文稿'}</span><span class="p2tab">${side === 'left' ? 'AI 生图' : '参考'}</span><span class="tc" style="width:20px;height:20px">+</span></div>
      <div class="p2crumb"><span>‹</span><span>›</span><span>↑</span><b>${side === 'left' ? 'Desktop' : '文稿'}</b></div>
      <div class="p2h"><span>名称</span><span>大小</span><span>日期</span></div>
      <div class="rows" data-rows2="${side}">${(side === 'left' ? files : rightFiles).map((f, i) => `<div class="row ${side === 'left' && state.sel === i ? 'sel' : ''}" data-side2="${side}" data-i2="${i}"><span class="rn"><span class="fic" style="background:${f.c}">${f.ic}</span><span>${esc(f.n)}</span></span><span class="size">${f.s}</span><span class="date">${f.d}</span></div>`).join('')}</div>
      ${active ? dockHTML() + '<span class="toolcircle">⚒</span>' : ''}
    </section>`;
    return `<div class="dual">${pane('left', state.focus === 'left')}${pane('right', state.focus === 'right')}</div>`;
  }
  function render() {
    root.dataset.theme = state.theme;
    root.dataset.mode = kind === 'main' ? state.mode : 'single';
    root.dataset.tier = state.tier;
    root.dataset.geometry = state.geometry;
    root.dataset.scroll = String(state.scroll);
    root.dataset.demoKind = kind;
    const content = `<div class="content">${topbarHTML()}${panelHTML()}</div>`;
    const body = kind === 'main' && state.mode === 'dual' ? dualHTML() : content;
    root.innerHTML = `<div class="win">${sidebarHTML()}${body}</div>`;
    bind();
    readout();
  }
  function bind() {
    const rows = document.querySelectorAll('[data-rows] .row');
    rows.forEach((row) => row.addEventListener('click', () => { state.sel = Number(row.dataset.i); render(); }));
    const dock = document.querySelector('[data-dock]');
    if (dock) dock.addEventListener('click', (event) => {
      if (event.target.closest('.act')) return;
      const order = ['collapsed', 'standard', 'large'];
      state.tier = order[(order.indexOf(state.tier) + 1) % order.length];
      render();
    });
    document.querySelectorAll('.tchip').forEach((chip) => chip.addEventListener('click', () => {
      const tag = chip.dataset.tag;
      state.tagFilter.has(tag) ? state.tagFilter.delete(tag) : state.tagFilter.add(tag);
      render();
    }));
    const rowsPane = document.querySelector('[data-rows]');
    if (rowsPane) rowsPane.addEventListener('scroll', () => {
      const next = rowsPane.scrollTop > 8 ? 1 : 0;
      if (next !== state.scroll) { state.scroll = next; root.dataset.scroll = String(next); }
    });
    document.querySelectorAll('.pane2 .row').forEach((row) => row.addEventListener('click', () => {
      state.focus = row.dataset.side2; render();
    }));
  }
  function readout() {
    const el = document.getElementById('demo-readout');
    if (!el) return;
    const dock = document.querySelector('[data-dock]');
    const prev = document.querySelector('.prev');
    const row = document.querySelector('[data-rows] .row');
    const cs = dock ? getComputedStyle(dock) : null;
    el.textContent = `dock ${cs ? Math.round(parseFloat(cs.width)) + '×' + Math.round(parseFloat(cs.height)) : '—'} · 预览 ${prev ? Math.round(parseFloat(getComputedStyle(prev).width)) : '—'} · 行高 ${row ? getComputedStyle(row).height : '—'} · ${root.dataset.mode}/${state.tier} · ${state.geometry}`;
  }
  function buildHud() {
    const hud = document.createElement('div');
    hud.className = 'demo-hud';
    hud.innerHTML = `<span><b>档位</b><span class="seg" data-seg="tier"><button data-v="collapsed" aria-pressed="${state.tier === 'collapsed'}">54</button><button data-v="standard" aria-pressed="${state.tier === 'standard'}">132</button><button data-v="large" aria-pressed="${state.tier === 'large'}">240</button></span></span>
      <span><b>几何</b><span class="seg" data-seg="geometry"><button data-v="confirmed" aria-pressed="${state.geometry === 'confirmed'}">确认稿</button><button data-v="current" aria-pressed="${state.geometry === 'current'}">当前</button></span></span>
      <span><b>主题</b><span class="seg" data-seg="theme"><button data-v="light" aria-pressed="${state.theme === 'light'}">浅色</button><button data-v="dark" aria-pressed="${state.theme === 'dark'}">深色</button></span></span>
      ${kind === 'main' ? `<span><b>模式</b><span class="seg" data-seg="mode"><button data-v="single" aria-pressed="${state.mode === 'single'}">单栏</button><button data-v="dual" aria-pressed="${state.mode === 'dual'}">双栏</button></span></span>` : ''}
      <span class="readout" id="demo-readout"></span>`;
    document.querySelector('.demo-page').insertBefore(hud, root);
    hud.addEventListener('click', (event) => {
      const button = event.target.closest('.seg button[data-v]');
      if (!button) return;
      const axis = button.closest('.seg').dataset.seg;
      state[axis] = button.dataset.v;
      render();
    });
  }
  buildHud();
  render();
  window.__demoSelfTest = function () {
    const dock = document.querySelector('[data-dock]');
    const prev = document.querySelector('.prev');
    const row = document.querySelector('[data-rows] .row, [data-rows2] .row');
    return JSON.stringify({
      kind,
      mode: root.dataset.mode,
      tier: state.tier,
      geometry: state.geometry,
      theme: state.theme,
      dock: dock ? [getComputedStyle(dock).width, getComputedStyle(dock).height] : null,
      preview: prev ? getComputedStyle(prev).width : null,
      rowHeight: row ? getComputedStyle(row).height : null,
      actions: document.querySelectorAll('.topacts .act').length,
      sidebar: document.querySelector('.side') ? getComputedStyle(document.querySelector('.side')).width : null
    });
  };
  if (params.get('selftest') === '1') {
    const pre = document.createElement('pre');
    pre.setAttribute('data-demo-selftest', 'ok');
    pre.hidden = true;
    pre.textContent = window.__demoSelfTest();
    document.body.appendChild(pre);
  }
})();
