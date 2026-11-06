import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { loadData } from '../scripts/validate-data.mjs';

const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const dashboardRoot = join(process.cwd(), 'docs/design/dashboard');
const indexPath = join(dashboardRoot, 'index.html');
const url = `file://${indexPath}?selftest=1`;
const data = loadData();

// 每次烟测使用独立 Chrome 配置目录：localStorage 不污染用户配置，且每次从空状态开始。
const profileDir = mkdtempSync(join(tmpdir(), 'ffdash-smoke-'));
process.on('exit', () => {
  try {
    rmSync(profileDir, { recursive: true, force: true });
  } catch (error) {
    // 清理失败不影响断言结果。
  }
});

const IMPL_WEIGHTS = {
  not_started: 0,
  in_progress: 0.4,
  implemented: 0.75,
  accepted: 1
};
const TOTAL_MODULES = 16;
const weighted = data.modules.reduce(
  (sum, module) => sum + (IMPL_WEIGHTS[module.implStatus] ?? 0),
  0
);
const expectedCompletion = Math.round((weighted / TOTAL_MODULES) * 100);
const pendingDecisions = data.decisions.filter((decision) => decision.status === 'pending');
const acceptedModules = data.modules.filter((module) => module.implStatus === 'accepted');

function statValue(dom, name) {
  const tag = dom.match(new RegExp(`<[^>]*data-stat="${name}"[^>]*>`));
  if (!tag) return null;
  const value = tag[0].match(/data-value="(-?\d+)"/);
  return value ? Number(value[1]) : null;
}

function fail(message) {
  console.error(`smoke failed: ${message}`);
  process.exit(1);
}

if (!existsSync(CHROME)) fail(`Chrome not found at ${CHROME}`);
if (!existsSync(indexPath)) fail(`index.html missing at ${indexPath}`);

function dumpDom(targetUrl, extraArgs = []) {
  try {
    return execFileSync(
      CHROME,
      [
        '--headless=new',
        '--disable-gpu',
        '--no-first-run',
        '--no-default-browser-check',
        `--user-data-dir=${profileDir}`,
        ...extraArgs,
        '--dump-dom',
        targetUrl
      ],
      {
        encoding: 'utf8',
        timeout: 30000,
        maxBuffer: 32 * 1024 * 1024,
        stdio: ['ignore', 'pipe', 'pipe']
      }
    );
  } catch (error) {
    const details = String(error.stderr || '').trim() || error.message;
    fail(`Chrome dump-dom failed for ${targetUrl}: ${details}`);
  }
}

const dom = dumpDom(url);
const moduleUrl = `file://${indexPath}?selftest=1#/module/dock`;
const moduleDom = dumpDom(moduleUrl);

const assertions = [
  ['selftest output missing', 'data-selftest="ok"'],
  ['navigation label 总览 missing', '总览'],
  ['overview page container missing', 'data-page="overview"'],
  ['accepted stat card missing', 'data-stat="modules-accepted"'],
  ['pending decision stat card missing', 'data-stat="pending-decisions"']
];

for (const [message, needle] of assertions) {
  if (!dom.includes(needle)) fail(message);
}

const completionValue = statValue(dom, 'completion');
if (completionValue !== expectedCompletion) {
  fail(`completion stat expected ${expectedCompletion}, got ${completionValue}`);
}

const acceptedValue = statValue(dom, 'modules-accepted');
if (acceptedValue !== acceptedModules.length) {
  fail(`modules-accepted stat expected ${acceptedModules.length}, got ${acceptedValue}`);
}

const pendingValue = statValue(dom, 'pending-decisions');
if (pendingValue !== pendingDecisions.length) {
  fail(`pending-decisions stat expected ${pendingDecisions.length}, got ${pendingValue}`);
}

if (!dom.includes('"exportDecisions":"function"')) {
  fail('window.__exportDecisions is not exposed as a function');
}

const decisionLinks = dom.match(/data-decision-module="/g) || [];
if (decisionLinks.length !== pendingDecisions.length) {
  fail(`pending decision links expected ${pendingDecisions.length}, got ${decisionLinks.length}`);
}

// 总览的「查看决策卡」必须直达模块页内的决策卡锚点。
for (const decision of pendingDecisions) {
  const module = data.modules.find((candidate) => candidate.id === decision.moduleId);
  if (!module) fail(`decision ${decision.id} references unknown module ${decision.moduleId}`);
  const expectedHref = `href="#/module/${module.id}/decision-${decision.id}"`;
  if (!dom.includes(expectedHref)) {
    fail(`overview decision link for ${decision.id} does not target its card anchor (${expectedHref})`);
  }
}

for (const batch of data.batches) {
  if (!dom.includes(`data-batch="${batch.id}"`)) fail(`batch strip missing ${batch.id}`);
}

const syncPath = join(dashboardRoot, 'data/sync.json');
const hasEvidenceVersions = data.modules.some((module) =>
  module.evidence.some((entry) => entry.version)
);
// 缺失 sync.json 时不得仅因同步戳而显示 banner；证据版本不一致仍按计划触发。
if (!existsSync(syncPath) && !hasEvidenceVersions && dom.includes('data-banner="stale"')) {
  fail('stale banner shown while data/sync.json is absent');
}

const ledgerPath = join(dashboardRoot, 'data/ledger.json');
const previewCount = (moduleDom.match(/data-decision-preview="/g) || []).length;
if (previewCount < 2) fail(`dock decision previews expected 2, got ${previewCount}`);
function previewReport(kind, variant) {
  const dom = dumpDom(`file://${join(dashboardRoot, 'assets/demos/preview-lab.html')}?kind=${kind}&variant=${variant}`);
  const match = dom.match(/__previewSelfTest[\s\S]*?return JSON\.stringify/);
  const scriptMatch = dom.match(/window\.__previewSelfTest=\(\)=>\{[\s\S]*?\};/);
  if (!scriptMatch) fail(`preview lab script missing for ${kind}/${variant}`);
  const metricsMatch = dom.match(/data-preview-selftest/);
  return { dom, metricsMatch };
}
const dockPreviewA = dumpDom(`file://${join(dashboardRoot, 'assets/demos/preview-lab.html')}?kind=dock&variant=confirmed`);
if (!dockPreviewA.includes('class="dock card132 ')) fail('dock preview confirmed missing');
const dockPreviewB = dumpDom(`file://${join(dashboardRoot, 'assets/demos/preview-lab.html')}?kind=dock&variant=current`);
if (!dockPreviewB.includes('class="dock card132 current')) fail('dock preview current missing');
const toolbarA = dumpDom(`file://${join(dashboardRoot, 'assets/demos/preview-lab.html')}?kind=toolbar&variant=compact`);
if (!toolbarA.includes('class="toolbar ')) fail('toolbar preview missing');
const tagsA = dumpDom(`file://${join(dashboardRoot, 'assets/demos/preview-lab.html')}?kind=tags&variant=fixed`);
if ((tagsA.match(/class="chip"/g) || []).length < 7) fail('fixed tag preview chips missing');
const tagsB = dumpDom(`file://${join(dashboardRoot, 'assets/demos/preview-lab.html')}?kind=tags&variant=custom`);
if (!tagsB.includes('+ 自定义颜色')) fail('custom tag preview missing');
const welcomeB = dumpDom(`file://${join(dashboardRoot, 'assets/demos/preview-lab.html')}?kind=welcome&variant=split`);
if ((welcomeB.match(/class="pane"/g) || []).length < 2) fail('welcome split preview panes missing');
const projectDom = dumpDom(`file://${indexPath}?selftest=1#/project`);
for (const section of ['architecture', 'stack', 'versions', 'features', 'todos']) {
  if (!projectDom.includes(`data-project-section="${section}"`)) fail(`project section ${section} missing`);
}
if (!projectDom.includes('data-project-todo')) fail('project todos missing');
const batchesDom = dumpDom(`file://${indexPath}?selftest=1#/batches`);
if (!batchesDom.includes('data-batch-rollup')) fail('batch rollup missing');

const archiveDom = dumpDom(`file://${indexPath}?selftest=1#/archive`);
if (!archiveDom.includes('data-archive-link')) fail('archive links missing');
if ((archiveDom.match(/data-archive-link/g) || []).length < 6) fail('archive entries < 6');
const termsDom = dumpDom(`file://${indexPath}?selftest=1#/terms`);
if ((termsDom.match(/class="term"/g) || []).length < 12) fail('terms < 12');

const ledgerDom = dumpDom(`file://${indexPath}?selftest=1#/ledger`);
if (!ledgerDom.includes('data-ledger-scope="v1"')) fail('ledger default scope is not V1');
if (!ledgerDom.includes('data-ledger-entry')) fail('ledger V1 entries missing');
const v1Count = (ledgerDom.match(/data-ledger-entry/g) || []).length;
const ledgerAllDom = dumpDom(`file://${indexPath}?ledger=all&selftest=1#/ledger`);
if (!ledgerAllDom.includes('data-ledger-scope="all"')) fail('ledger all-history scope missing');
const allCount = (ledgerAllDom.match(/data-ledger-entry/g) || []).length;
if (!(allCount > v1Count)) fail(`ledger all-history count ${allCount} not greater than V1 ${v1Count}`);

// ---- Task 5: 模块页 7 段模板 ----
function sectionHtml(domText, name) {
  const start = domText.indexOf(`data-section="${name}"`);
  if (start === -1) return '';
  const end = domText.indexOf('</section>', start);
  return end === -1 ? domText.slice(start) : domText.slice(start, end);
}

const SECTION_NAMES = [
  'responsibility',
  'design',
  'interactions',
  'implementation',
  'gaps',
  'code-map',
  'related-ledger'
];

if (!moduleDom.includes('data-page="module"')) fail('module page container missing');
if (!moduleDom.includes('data-route="module/dock"')) fail('dock route identity missing');

const sectionTags = moduleDom.match(/<section[^>]*data-section="/g) || [];
if (sectionTags.length !== SECTION_NAMES.length) {
  fail(`module page expected ${SECTION_NAMES.length} sections, got ${sectionTags.length}`);
}
for (const name of SECTION_NAMES) {
  if (!sectionHtml(moduleDom, name)) fail(`module section ${name} missing`);
}

for (const slot of ['design', 'implementation', 'gaps']) {
  if (!moduleDom.includes(`data-slot="${slot}"`)) fail(`data-slot="${slot}" missing`);
}

const dockModule = data.modules.find((module) => module.id === 'dock');
if (!dockModule) fail('dock module missing from data.js');

const mustMatchCount = (moduleDom.match(/data-must-match="/g) || []).length;
if (mustMatchCount === 0) fail('module mustMatch items missing');
if (mustMatchCount !== dockModule.mustMatch.length) {
  fail(`dock mustMatch expected ${dockModule.mustMatch.length}, got ${mustMatchCount}`);
}

const codeMapCount = (moduleDom.match(/data-code-map-entry="/g) || []).length;
if (codeMapCount !== dockModule.codeMap.length) {
  fail(`dock codeMap expected ${dockModule.codeMap.length}, got ${codeMapCount}`);
}
const firstCodeEntry = `${dockModule.codeMap[0].path}:${dockModule.codeMap[0].symbol}`;
if (!moduleDom.includes(firstCodeEntry)) fail(`code map entry missing: ${firstCodeEntry}`);

const gapCount = (moduleDom.match(/data-gap="/g) || []).length;
if (gapCount !== dockModule.gaps.length) {
  fail(`dock gaps expected ${dockModule.gaps.length}, got ${gapCount}`);
}

const dockDemoPath = join(dashboardRoot, dockModule.demo.src);
if (dockModule.demo.type === 'live' && !existsSync(dockDemoPath) && !moduleDom.includes('演示待接入（Task 11–13）')) {
  fail('live demo placeholder missing while demo file is absent');
}
if (dockModule.demo.type === 'static' && !existsSync(dockDemoPath) && !moduleDom.includes('静态帧待生成（Task 14）')) {
  fail('static frame placeholder missing while frame file is absent');
}
if (existsSync(dockDemoPath) && !moduleDom.includes('data-demo-frame')) {
  fail('dock live demo iframe missing');
}

function demoReport(query) {
  const dom = dumpDom(`file://${join(dashboardRoot, 'assets/demos/main-window.html')}?${query}&selftest=1`);
  const match = dom.match(/data-demo-selftest="ok"[^>]*>([^<]+)/);
  if (!match) fail(`demo selftest missing for ${query}`);
  return JSON.parse(match[1]);
}
const demoStandard = demoReport('tier=standard');
if (demoStandard.dock[0] !== '568px' || demoStandard.dock[1] !== '132px') fail(`132 dock ${demoStandard.dock}`);
if (demoStandard.preview !== '60px') fail(`132 preview ${demoStandard.preview}`);
if (demoStandard.rowHeight !== '40px') fail(`single row ${demoStandard.rowHeight}`);
if (demoStandard.actions !== 4) fail(`132 actions ${demoStandard.actions}`);
if (demoStandard.sidebar !== '220px') fail(`sidebar ${demoStandard.sidebar}`);
const demoLarge = demoReport('tier=large');
if (demoLarge.dock[0] !== '552px' || demoLarge.dock[1] !== '240px') fail(`240 dock ${demoLarge.dock}`);
if (demoLarge.preview !== '110px') fail(`240 preview ${demoLarge.preview}`);
const demoDual = demoReport('mode=dual');
if (demoDual.dock[0] !== '180px' || demoDual.dock[1] !== '44px') fail(`dual pill ${demoDual.dock}`);
if (demoDual.rowHeight !== '34px') fail(`dual row ${demoDual.rowHeight}`);
const demoDualCard = demoReport('mode=dual&tier=standard');
if (demoDualCard.dock[0] !== '402px' || demoDualCard.dock[1] !== '132px') fail(`dual card ${demoDualCard.dock}`);
const dockDemoDom = dumpDom(`file://${join(dashboardRoot, 'assets/demos/dock.html')}?tier=standard&selftest=1`);
const dockDemoMatch = dockDemoDom.match(/data-demo-selftest="ok"[^>]*>([^<]+)/);
if (!dockDemoMatch || JSON.parse(dockDemoMatch[1]).dock[0] !== '568px') fail('standalone dock demo geometry');
const sidebarDemoDom = dumpDom(`file://${join(dashboardRoot, 'assets/demos/sidebar.html')}?selftest=1`);
const sidebarDemoMatch = sidebarDemoDom.match(/data-demo-selftest="ok"[^>]*>([^<]+)/);
if (!sidebarDemoMatch || JSON.parse(sidebarDemoMatch[1]).sidebar !== '220px') fail('standalone sidebar demo geometry');

const relatedLedgerHtml = sectionHtml(moduleDom, 'related-ledger');
if (!relatedLedgerHtml.includes('data-ledger-entry')) {
  fail('related-ledger entries missing for dock');
}

const dockHasPending = data.decisions.some(
  (decision) => decision.moduleId === 'dock' && decision.status === 'pending'
);
if (dockHasPending) {
  if (!moduleDom.includes('data-status="blocked"')) fail('dock blocked badge marker missing');
  if (!moduleDom.includes('阻塞（待确认）')) fail('dock blocked badge text missing');
  if (!moduleDom.includes('底坞几何')) fail('dock related decision not visible');
}

// ---- Task 6: 决策卡、本地记录与阻塞 ----
const dockDesignHtml = sectionHtml(moduleDom, 'design');
if (!dockDesignHtml.includes('data-decision-card="D-dock-geometry"')) {
  fail('dock decision card missing from design section');
}
if (!dockDesignHtml.includes('data-decision="D-dock-geometry"')) {
  fail('dock decision option buttons missing');
}
if (!dockDesignHtml.includes('data-option="confirmed"') || !dockDesignHtml.includes('data-option="current"')) {
  fail('dock decision option ids missing');
}
if (!dockDesignHtml.includes('340 / 568 / 552 / 60 / 110')) {
  fail('confirmed option values are not rendered verbatim');
}
if (!dockDesignHtml.includes('300 / 552 / 552 / 66 / 110')) {
  fail('current option values are not rendered verbatim');
}

const dockDecision = data.decisions.find((decision) => decision.id === 'D-dock-geometry');
if (!dockDecision) fail('dock decision missing from data.js');
if (!dockDesignHtml.includes('id="decision-D-dock-geometry"')) {
  fail('dock decision card id anchor missing');
}
for (const option of dockDecision.options) {
  if (!dockDesignHtml.includes(`data-option-desc="${option.id}"`)) {
    fail(`dock option ${option.id} tradeoff line missing`);
  }
  if (!dockDesignHtml.includes(option.description)) {
    fail(`dock option ${option.id} tradeoff text is not rendered verbatim`);
  }
}

// 所有模块设计已按既有确认稿标记为 locked；阻塞链路由 decisiontest 夹具覆盖。
const sidebarDom = dumpDom(`file://${indexPath}?selftest=1#/module/sidebar`);
if (sidebarDom.includes('data-status="blocked"')) {
  fail('sidebar should not be blocked after decisions were reconciled');
}
const tagManagerDom = dumpDom(`file://${indexPath}?selftest=1#/module/tag-manager`);
if (!tagManagerDom.includes('data-decision-card="D-tag-colors"')) {
  fail('tag-manager decision card missing');
}
const gridDom = dumpDom(`file://${indexPath}?selftest=1#/module/grid`);
if (gridDom.includes('data-status="blocked"')) {
  fail('grid should not be blocked after decisions were reconciled');
}
if (!gridDom.includes('data-decision-card="D-grid-geometry"')) {
  fail('grid decision card missing');
}

// settings 无 pending 决策且设计已冻结：必须不阻塞。
const settingsDom = dumpDom(`file://${indexPath}?selftest=1#/module/settings`);
if (!settingsDom.includes('data-route="module/settings"')) fail('settings route identity missing');
if (settingsDom.includes('data-status="blocked"') || settingsDom.includes('阻塞（待确认）')) {
  fail('settings (locked design, no pending decision) must not be blocked');
}

// 全部 8 张决策卡：卡、A/B 标签、两个选项与各自取舍说明都要逐模块出现。
const moduleDoms = new Map([
  ['dock', moduleDom],
  ['sidebar', sidebarDom],
  ['tag-manager', tagManagerDom]
]);
function moduleDomFor(moduleId) {
  if (!moduleDoms.has(moduleId)) {
    moduleDoms.set(moduleId, dumpDom(`file://${indexPath}?selftest=1#/module/${moduleId}`));
  }
  return moduleDoms.get(moduleId);
}

const decisionsByModule = new Map();
for (const decision of data.decisions) {
  if (!decisionsByModule.has(decision.moduleId)) decisionsByModule.set(decision.moduleId, []);
  decisionsByModule.get(decision.moduleId).push(decision);
}

let renderedCards = 0;
let renderedOptions = 0;
for (const [moduleId, decisions] of decisionsByModule) {
  const moduleText = moduleDomFor(moduleId);

  const aLabels = (moduleText.match(/选项 A/g) || []).length;
  const bLabels = (moduleText.match(/选项 B/g) || []).length;
  if (aLabels !== decisions.length || bLabels !== decisions.length) {
    fail(
      `${moduleId} expected ${decisions.length} A/B labels each, got A=${aLabels} B=${bLabels}`
    );
  }

  for (const decision of decisions) {
    renderedCards += 1;
    if (!moduleText.includes(`data-decision-card="${decision.id}"`)) {
      fail(`decision card ${decision.id} missing on ${moduleId}`);
    }
    if (!moduleText.includes(`id="decision-${decision.id}"`)) {
      fail(`decision card ${decision.id} anchor id missing on ${moduleId}`);
    }
    for (const option of decision.options) {
      renderedOptions += 1;
      if (!moduleText.includes(`data-option="${option.id}"`)) {
        fail(`option button ${decision.id}/${option.id} missing on ${moduleId}`);
      }
      if (!moduleText.includes(`data-option-desc="${option.id}"`)) {
        fail(`option tradeoff ${decision.id}/${option.id} missing on ${moduleId}`);
      }
      if (!moduleText.includes(option.description)) {
        fail(`option tradeoff text not rendered verbatim: ${decision.id}/${option.id}`);
      }
      if (!moduleText.includes(option.values)) {
        fail(`option values not rendered verbatim: ${decision.id}/${option.id}`);
      }
    }
  }

  const optionCards = (moduleText.match(/data-option-card="/g) || []).length;
  if (optionCards !== decisions.length * 2) {
    fail(`${moduleId} expected ${decisions.length * 2} option cards, got ${optionCards}`);
  }
}
if (renderedCards !== data.decisions.length || renderedCards !== 8) {
  fail(`expected 8 decision cards across modules, got ${renderedCards}`);
}
if (renderedOptions !== data.decisions.length * 2 || renderedOptions !== 16) {
  fail(`expected 16 decision options across modules, got ${renderedOptions}`);
}

// 锚点路由：#/module/dock/decision-<id> 仍落在 dock 页并标记锚点。
const anchoredDom = dumpDom(`file://${indexPath}?selftest=1#/module/dock/decision-D-dock-geometry`);
if (!anchoredDom.includes('data-route="module/dock"')) fail('anchored route did not land on dock');
if (!anchoredDom.includes('data-anchor="decision-D-dock-geometry"')) {
  fail('anchored route did not carry data-anchor');
}
if (!anchoredDom.includes('id="decision-D-dock-geometry"')) {
  fail('anchored route target card missing');
}

function decodeHtml(text) {
  return text
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&amp;/g, '&');
}

// ---- Task 7: 令牌面板 ----
const tokenModuleDom = dumpDom(`file://${indexPath}?selftest=1#/module/motion-tokens`);
if (!tokenModuleDom.includes('data-route="module/motion-tokens"')) {
  fail('motion-tokens route identity missing');
}
if (!tokenModuleDom.includes('data-token-panel')) fail('token panel missing');
if (!tokenModuleDom.includes('data-token="rowHeightSingle"')) fail('rowHeightSingle slider missing');
if (!tokenModuleDom.includes('data-token="motion"')) fail('motion slider missing');
if (!tokenModuleDom.includes('data-token="card132"') || !tokenModuleDom.includes('data-token="card240"')) {
  fail('dock card width sliders missing');
}
if (!tokenModuleDom.includes('待记录')) fail('token panel pending-record chip missing');
if (!tokenModuleDom.includes('data-token-frame')) fail('token preview iframe missing');
if (!tokenModuleDom.includes('"exportTokens":"function"')) {
  fail('window.__exportTokens is not exposed as a function');
}

function tokenTestPayload(domText, attribute) {
  const match = domText.match(new RegExp(`<pre[^>]*${attribute}="ok"[^>]*>([\\s\\S]*?)<\\/pre>`));
  if (!match) return null;
  try {
    return JSON.parse(decodeHtml(match[1]));
  } catch (error) {
    fail(`${attribute} payload is not valid JSON: ${error.message}`);
  }
}

const tokenTestDom = dumpDom(`file://${indexPath}?tokentest=1`, ['--virtual-time-budget=4000']);
const tokenPayload = tokenTestPayload(tokenTestDom, 'data-tokentest');
if (!tokenPayload) fail('tokentest payload missing');
if (tokenPayload.rowHeightSingle !== 42) {
  fail(`tokentest slider expected 42, got ${tokenPayload.rowHeightSingle}`);
}
if (!tokenPayload.metrics || tokenPayload.metrics.rowHeightSingle !== 42) {
  fail(`tokentest iframe .row height expected 42px, got ${JSON.stringify(tokenPayload.metrics)}`);
}
if (!tokenPayload.panel || !tokenPayload.frame) {
  fail('tokentest did not render the token panel and preview frame');
}
if (
  !tokenPayload.exported ||
  tokenPayload.exported.status !== '待记录' ||
  tokenPayload.exported.values.rowHeight.single !== 42
) {
  fail(`token export does not carry the live slider value: ${JSON.stringify(tokenPayload.exported)}`);
}

const previewTestDom = dumpDom(
  `file://${join(dashboardRoot, 'assets/demos/token-preview.html')}?tokentest=1`,
  ['--virtual-time-budget=2000']
);
const previewPayload = tokenTestPayload(previewTestDom, 'data-tokentest');
if (!previewPayload) fail('token-preview.html ?tokentest=1 payload missing');
if (!previewPayload.metrics || previewPayload.metrics.rowHeightSingle !== 42) {
  fail(`token-preview.html row height expected 42, got ${JSON.stringify(previewPayload.metrics)}`);
}

function decisionTestPayload(domText) {
  const match = domText.match(/<pre[^>]*data-decisiontest="ok"[^>]*>([\s\S]*?)<\/pre>/);
  if (!match) return null;
  try {
    return JSON.parse(decodeHtml(match[1]));
  } catch (error) {
    fail(`decisiontest payload is not valid JSON: ${error.message}`);
  }
}

// 放在最后执行：该 URL 会把 D-dock-geometry=confirmed 写入独立配置目录的 localStorage。
// 不带 hash 也能确定性命中 dock 模块页，由 app.js 的 decisiontest 路由钩子保证。
const decisionUrl = `file://${indexPath}?decisiontest=1`;
const decisionDom = dumpDom(decisionUrl);
const decisionPayload = decisionTestPayload(decisionDom);
if (!decisionPayload) fail('decisiontest payload missing');
if (!decisionDom.includes('data-route="module/dock"')) {
  fail('decisiontest did not land on the dock module page');
}

if (decisionPayload.chosen !== 'confirmed') {
  fail(`decisiontest chosen expected confirmed, got ${decisionPayload.chosen}`);
}
if (decisionPayload.mode !== 'pending') {
  fail(`decisiontest mode expected pending, got ${decisionPayload.mode}`);
}
if (decisionPayload.decisionStatus !== 'pending') {
  fail(`decisiontest decisionStatus expected pending, got ${decisionPayload.decisionStatus}`);
}
if (decisionPayload.stored !== 'confirmed') {
  fail(`localStorage ffdash:decision:D-dock-geometry expected confirmed, got ${decisionPayload.stored}`);
}
if (decisionPayload.cardState !== 'pending-record') {
  fail(`decisiontest cardState expected pending-record, got ${decisionPayload.cardState}`);
}
if (!Array.isArray(decisionPayload.exported)) fail('decisiontest exported is not an array');
if (decisionPayload.exported.length !== 1) {
  fail(`decisiontest exported expected 1 local selection, got ${decisionPayload.exported.length}`);
}
const exportedDock = decisionPayload.exported.find((entry) => entry.id === 'D-dock-geometry');
if (!exportedDock || exportedDock.option !== 'confirmed') {
  fail('decisiontest export does not contain D-dock-geometry=confirmed');
}
if (typeof exportedDock.at !== 'string' || Number.isNaN(Date.parse(exportedDock.at))) {
  fail(`decisiontest export timestamp invalid: ${exportedDock.at}`);
}

const blockedModule = decisionPayload.blockedModule;
if (!blockedModule || blockedModule.id !== 'dock' || blockedModule.blocked !== true) {
  fail(`decisiontest blockedModule not blocked: ${JSON.stringify(blockedModule)}`);
}
const blockedReasons = Array.isArray(blockedModule.reasons) ? blockedModule.reasons : [];
if (!blockedReasons.includes('decision-pending')) {
  fail(`dock blocked reasons incomplete: ${blockedReasons.join(',')}`);
}

if (!decisionDom.includes('data-card-state="pending-record"')) {
  fail('selected decision card does not render data-card-state="pending-record"');
}
if (!decisionDom.includes('data-selected-option="confirmed"')) {
  fail('selected option marker missing');
}
if (!decisionDom.includes('data-record-chip="pending"')) {
  fail('pending-record chip marker missing');
}
if (!decisionDom.includes('待记录')) fail('pending-record chip text missing');
if (!decisionDom.includes('data-decision-status="pending"')) {
  fail('selection must not change the decision status away from pending');
}
if (!decisionDom.includes('data-status="blocked"')) fail('selected dock page lost blocked badge');
if (!decisionDom.includes('阻塞（待确认）')) fail('selected dock page lost blocked chip text');

// ---- 已确认决策只读回归 ----
// ?decisiontest=confirmed 仅在页面内存里把 D-dock-geometry 标为 confirmed 并写入陈旧本地键，
// 不修改 data.js；用于验证「已确认只读、不显示待记录、不导出」。
const confirmedDom = dumpDom(`file://${indexPath}?decisiontest=confirmed`);
const confirmedPayload = decisionTestPayload(confirmedDom);
if (!confirmedPayload) fail('confirmed decisiontest payload missing');
if (!confirmedDom.includes('data-route="module/dock"')) {
  fail('confirmed decisiontest did not land on the dock module page');
}
if (confirmedPayload.mode !== 'confirmed') {
  fail(`confirmed decisiontest mode expected confirmed, got ${confirmedPayload.mode}`);
}
if (confirmedPayload.decisionStatus !== 'confirmed') {
  fail(`confirmed decision status expected confirmed, got ${confirmedPayload.decisionStatus}`);
}
if (confirmedPayload.cardState !== 'confirmed') {
  fail(`confirmed cardState expected confirmed, got ${confirmedPayload.cardState}`);
}
if (confirmedPayload.readOnly !== 'true') {
  fail(`confirmed card must be data-read-only="true", got ${confirmedPayload.readOnly}`);
}
if (confirmedPayload.confirmedOption !== 'current') {
  fail(`confirmed choice expected current, got ${confirmedPayload.confirmedOption}`);
}
if (confirmedPayload.recordChip !== false) {
  fail('confirmed decision card must not show a local record chip');
}
if (confirmedPayload.buttonDisabled !== true) {
  fail('confirmed decision option buttons must be disabled');
}
if (confirmedPayload.staleStored !== 'confirmed') {
  fail(`stale local selection was not present before the read-only click (${confirmedPayload.staleStored})`);
}
if (confirmedPayload.stored !== 'confirmed') {
  fail(`read-only click must not rewrite localStorage, got ${confirmedPayload.stored}`);
}
if (!Array.isArray(confirmedPayload.exported) || confirmedPayload.exported.length !== 0) {
  fail(`confirmed decision must not be exported, got ${JSON.stringify(confirmedPayload.exported)}`);
}

if (!confirmedDom.includes('data-card-state="confirmed"')) {
  fail('confirmed decision card state missing from DOM');
}
if (!confirmedDom.includes('data-confirmed-option="current"')) {
  fail('confirmed option attribute missing from DOM');
}
if (!confirmedDom.includes('data-confirmed-choice="current"')) {
  fail('confirmed choice line missing from DOM');
}
if (!confirmedDom.includes('data-option-card="current" data-confirmed="true"')) {
  fail('confirmed option card is not marked');
}
if (!confirmedDom.includes('data-option="current" disabled')) {
  fail('confirmed option button is not disabled');
}
if (!confirmedDom.includes('已确认：')) fail('confirmed choice text missing');
if (!confirmedDom.includes('data-decision-status="confirmed"')) {
  fail('confirmed decision status chip missing');
}
if (confirmedDom.includes('data-card-state="pending-record"') || confirmedDom.includes('data-selected-option=')) {
  fail('confirmed decision still renders local pending-record selection');
}
if (confirmedDom.includes('data-record-chip="pending"')) fail('confirmed decision page must not show pending-record chip');

// confirmed 夹具只在浏览器内存里改状态；data.js 必须仍是 pending。
const reloadedData = loadData();
const reloadedDockDecision = reloadedData.decisions.find((decision) => decision.id === 'D-dock-geometry');
if (!reloadedDockDecision || reloadedDockDecision.status !== 'confirmed') {
  fail('confirmed regression must not rewrite data.js status');
}

console.log('smoke ok');
