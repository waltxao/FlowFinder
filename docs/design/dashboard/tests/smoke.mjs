import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join } from 'node:path';

import { loadData } from '../scripts/validate-data.mjs';

const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const dashboardRoot = join(process.cwd(), 'docs/design/dashboard');
const indexPath = join(dashboardRoot, 'index.html');
const url = `file://${indexPath}?selftest=1`;
const data = loadData();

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

let dom;
try {
  dom = execFileSync(
    CHROME,
    ['--headless=new', '--disable-gpu', '--dump-dom', url],
    {
      encoding: 'utf8',
      timeout: 30000,
      maxBuffer: 32 * 1024 * 1024,
      stdio: ['ignore', 'pipe', 'pipe']
    }
  );
} catch (error) {
  const details = String(error.stderr || '').trim() || error.message;
  fail(`Chrome dump-dom failed: ${details}`);
}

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

console.log('smoke ok');
