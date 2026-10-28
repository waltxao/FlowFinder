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

function dumpDom(targetUrl) {
  try {
    return execFileSync(
      CHROME,
      [
        '--headless=new',
        '--disable-gpu',
        '--no-first-run',
        '--no-default-browser-check',
        `--user-data-dir=${profileDir}`,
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

const decisionLinks = dom.match(/data-decision-module="/g) || [];
if (decisionLinks.length !== pendingDecisions.length) {
  fail(`pending decision links expected ${pendingDecisions.length}, got ${decisionLinks.length}`);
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
if (!existsSync(ledgerPath) && !dom.includes('台账尚未接入（Task 8）')) {
  fail('ledger empty state missing while data/ledger.json is absent');
}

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

const relatedLedgerHtml = sectionHtml(moduleDom, 'related-ledger');
if (!existsSync(ledgerPath) && !relatedLedgerHtml.includes('台账尚未接入（Task 8）')) {
  fail('related-ledger empty state missing while data/ledger.json is absent');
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

// 阻塞双口径：designStatus=pending（sidebar 无决策）与 pending 决策（tag-manager 设计已冻结）。
const sidebarDom = dumpDom(`file://${indexPath}?selftest=1#/module/sidebar`);
if (!sidebarDom.includes('data-status="blocked"')) {
  fail('sidebar (designStatus=pending, no decision) is not blocked');
}
if (!sidebarDom.includes('阻塞（待确认）')) fail('sidebar blocked chip text missing');

const tagManagerDom = dumpDom(`file://${indexPath}?selftest=1#/module/tag-manager`);
if (!tagManagerDom.includes('data-status="blocked"')) {
  fail('tag-manager (locked design, pending decision) is not blocked');
}
if (!tagManagerDom.includes('data-decision-card="D-tag-colors"')) {
  fail('tag-manager decision card missing');
}

function decodeHtml(text) {
  return text
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&amp;/g, '&');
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
if (!blockedReasons.includes('design-pending') || !blockedReasons.includes('decision-pending')) {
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
if (!decisionDom.includes('data-status="blocked"')) fail('selected dock page lost blocked badge');
if (!decisionDom.includes('阻塞（待确认）')) fail('selected dock page lost blocked chip text');

console.log('smoke ok');
