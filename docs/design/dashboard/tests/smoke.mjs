import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join } from 'node:path';

const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const indexPath = join(process.cwd(), 'docs/design/dashboard/index.html');
const url = `file://${indexPath}?selftest=1`;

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
  ['overview page container missing', 'data-page="overview"']
];

for (const [message, needle] of assertions) {
  if (!dom.includes(needle)) fail(message);
}

console.log('smoke ok');
