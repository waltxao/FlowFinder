import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const repoRoot = path.resolve(root, '../../..');
const ledgerPath = path.join(repoRoot, 'docs/REQUIREMENTS-LEDGER.md');
const mapPath = path.join(root, 'assets/ledger-map.js');
const outPath = path.join(root, 'assets/ledger-data.js');

const sandbox = { window: {} };
vm.runInNewContext(fs.readFileSync(mapPath, 'utf8'), sandbox, { filename: mapPath });
const map = sandbox.window.LEDGER_MAP || [];

const lines = fs.readFileSync(ledgerPath, 'utf8').split('\n');
const entries = [];
for (const line of lines) {
  const match = line.match(/^\|\s*(\d{4}-\d{2}-\d{2})\s*\|\s*(.*?)\s*\|\s*$/);
  if (!match) continue;
  const date = match[1];
  const text = match[2].replace(/\|/g, '／').trim();
  if (!text) continue;
  const moduleIds = [];
  for (const rule of map) {
    if (rule.keywords.some((keyword) => text.includes(keyword))) {
      for (const id of rule.modules) if (!moduleIds.includes(id)) moduleIds.push(id);
    }
  }
  const batchMatch = text.match(/\bB[0-6]\b/);
  entries.push({ date, text, moduleIds, batch: batchMatch ? batchMatch[0] : null });
}

const data = {
  generatedAt: new Date().toISOString(),
  source: 'docs/REQUIREMENTS-LEDGER.md',
  since: '2026-10-26',
  entries
};
const banner = '// 自动生成：node docs/design/dashboard/scripts/extract-ledger.mjs --write\n';
fs.writeFileSync(outPath, `${banner}window.DASHBOARD_LEDGER = ${JSON.stringify(data, null, 2)};\n`);
const mapped = entries.filter((entry) => entry.moduleIds.length > 0).length;
console.log(`ledger entries: ${entries.length}; mapped: ${mapped}; unclassified: ${entries.length - mapped}`);
