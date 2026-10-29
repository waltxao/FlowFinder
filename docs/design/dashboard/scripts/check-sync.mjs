import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const repoRoot = path.resolve(root, '../../..');
const dataPath = path.join(root, 'assets/data.js');
const outPath = path.join(root, 'assets/sync-data.js');

const head = execSync('git rev-parse --short HEAD', { cwd: repoRoot, encoding: 'utf8' }).trim();
const synced = execSync('git log -1 --format=%h -- docs/design/dashboard/assets/data.js', { cwd: repoRoot, encoding: 'utf8' }).trim();
let desktop = 'unknown';
try {
  desktop = execSync('plutil -extract CFBundleVersion raw ~/Desktop/FlowFinder.app/Contents/Info.plist', { encoding: 'utf8' }).trim();
} catch {}

const data = fs.readFileSync(dataPath, 'utf8');
const lastSynced = (data.match(/lastSyncedCommit:\s*"([0-9a-f]+)"/) || [])[1] || '';
const payload = { head, synced, lastSynced, desktop, checkedAt: new Date().toISOString() };
fs.writeFileSync(outPath, `// 自动生成：node docs/design/dashboard/scripts/check-sync.mjs\nwindow.DASHBOARD_SYNC = ${JSON.stringify(payload, null, 2)};\n`);

if (head !== synced) {
  console.error(`dashboard stale: data.js last touched at ${synced}, HEAD ${head}`);
  process.exit(1);
}
console.log(`sync ok: HEAD ${head}, desktop ${desktop}`);
