import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { loadData, validateData } from '../scripts/validate-data.mjs';

const data = loadData();
const clone = () => structuredClone(data);

const MODULE_FIELDS = [
  'id',
  'order',
  'title',
  'nav',
  'group',
  'designStatus',
  'implStatus',
  'batches',
  'sourceMocks',
  'demo',
  'responsibility',
  'mustMatch',
  'interactions',
  'states',
  'gaps',
  'codeMap',
  'ledgerTags',
  'evidence',
  'acceptance'
];

test('data.js loads through a fake window and passes schema validation', () => {
  assert.equal(typeof data, 'object');
  assert.ok(Array.isArray(data.modules));
  assert.deepEqual(validateData(data), []);
});

test('module inventory matches MODULE-INVENTORY.md', () => {
  const expected = [
    { id: 'main-window', order: 1, designStatus: 'locked', implStatus: 'implemented', batches: ['B1', 'B2'], demoType: 'live' },
    { id: 'sidebar', order: 2, designStatus: 'locked', implStatus: 'implemented', batches: ['B2', 'B3'], demoType: 'live' },
    { id: 'tabs', order: 3, designStatus: 'locked', implStatus: 'implemented', batches: ['B1', 'B2'], demoType: 'live' },
    { id: 'top-bar', order: 4, designStatus: 'locked', implStatus: 'in_progress', batches: ['B2'], demoType: 'live' },
    { id: 'list', order: 5, designStatus: 'locked', implStatus: 'implemented', batches: ['B2'], demoType: 'live' },
    { id: 'grid', order: 6, designStatus: 'locked', implStatus: 'implemented', batches: ['B2'], demoType: 'static' },
    { id: 'dock', order: 7, designStatus: 'locked', implStatus: 'in_progress', batches: ['B2'], demoType: 'live' },
    { id: 'settings', order: 8, designStatus: 'locked', implStatus: 'not_started', batches: ['B5'], demoType: 'static' },
    { id: 'tag-manager', order: 9, designStatus: 'locked', implStatus: 'implemented', batches: ['B3'], demoType: 'static' },
    { id: 'duplicate', order: 10, designStatus: 'locked', implStatus: 'not_started', batches: ['B4'], demoType: 'static' },
    { id: 'tasks', order: 11, designStatus: 'locked', implStatus: 'not_started', batches: ['B4'], demoType: 'static' },
    { id: 'welcome-preview', order: 12, designStatus: 'locked', implStatus: 'not_started', batches: ['B5'], demoType: 'static' },
    { id: 'sheets', order: 13, designStatus: 'locked', implStatus: 'not_started', batches: ['B5'], demoType: 'static' },
    { id: 'states', order: 14, designStatus: 'locked', implStatus: 'not_started', batches: ['B5'], demoType: 'static' },
    { id: 'icons', order: 15, designStatus: 'locked', implStatus: 'in_progress', batches: ['B2', 'B5'], demoType: 'static' },
    { id: 'motion-tokens', order: 16, designStatus: 'locked', implStatus: 'in_progress', batches: ['B2', 'B5'], demoType: 'live' }
  ];

  assert.equal(data.modules.length, 16);
  assert.deepEqual(
    data.modules.map(({ id, order, designStatus, implStatus, batches, demo }) => ({
      id,
      order,
      designStatus,
      implStatus,
      batches,
      demoType: demo.type
    })),
    expected
  );
});

test('every module has the complete field set and usable content', () => {
  const ids = new Set();
  const orders = new Set();

  for (const module of data.modules) {
    for (const field of MODULE_FIELDS) {
      assert.ok(Object.hasOwn(module, field), `${module.id} missing ${field}`);
    }

    assert.match(module.id, /^[a-z0-9]+(?:-[a-z0-9]+)*$/);
    assert.ok(!ids.has(module.id), `duplicate module ${module.id}`);
    ids.add(module.id);

    assert.ok(Number.isInteger(module.order));
    assert.ok(!orders.has(module.order), `duplicate order ${module.order}`);
    orders.add(module.order);

    assert.ok(module.title.trim(), `${module.id} title`);
    assert.ok(module.nav.trim(), `${module.id} nav`);
    assert.ok(module.responsibility.trim(), `${module.id} responsibility`);
    assert.ok(module.mustMatch.length > 0, `${module.id} mustMatch`);
    assert.ok(module.interactions.length > 0, `${module.id} interactions`);
    assert.ok(module.states.length > 0, `${module.id} states`);
    assert.ok(module.codeMap.length > 0, `${module.id} codeMap`);
    assert.ok(module.ledgerTags.length > 0, `${module.id} ledgerTags`);
    assert.ok(Array.isArray(module.evidence), `${module.id} evidence`);
    assert.ok(Array.isArray(module.sourceMocks), `${module.id} sourceMocks`);

    assert.ok(['live', 'static'].includes(module.demo.type), `${module.id} demo.type`);
    if (module.demo.type === 'live') {
      assert.match(module.demo.src, /^assets\/demos\/.+\.html$/, `${module.id} live demo src`);
    } else {
      assert.match(module.demo.src, /^assets\/frames\/.+\.jpg$/, `${module.id} static frame src`);
    }
    assert.equal(module.demo.frame.length, 2);

    assert.ok(module.acceptance.tests.trim(), `${module.id} acceptance.tests`);
    assert.ok(Number.isInteger(module.acceptance.screenshots));
    assert.equal(typeof module.acceptance.docs, 'boolean');
    assert.ok(module.acceptance.desktopVersion.trim(), `${module.id} acceptance.desktopVersion`);
  }

  assert.equal(ids.size, 16);
  assert.equal(orders.size, 16);
});

test('seven batches and all module references agree in both directions', () => {
  assert.equal(data.batches.length, 7);
  const batchIds = new Set(data.batches.map((batch) => batch.id));
  assert.equal(batchIds.size, 7);

  const moduleIds = new Set(data.modules.map((module) => module.id));
  for (const batch of data.batches) {
    assert.ok(batch.id.trim());
    assert.ok(batch.title.trim());
    assert.ok(['not_started', 'in_progress', 'implemented', 'accepted'].includes(batch.status));
    assert.ok(batch.acceptance.trim());
    assert.ok(Array.isArray(batch.moduleIds));
    for (const moduleId of batch.moduleIds) {
      assert.ok(moduleIds.has(moduleId), `${batch.id} references unknown module ${moduleId}`);
    }
  }

  for (const module of data.modules) {
    for (const batchId of module.batches) {
      assert.ok(batchIds.has(batchId), `${module.id} references unknown batch ${batchId}`);
      const batch = data.batches.find((candidate) => candidate.id === batchId);
      assert.ok(batch.moduleIds.includes(module.id), `${batchId} omits ${module.id}`);
    }
  }
});

test('all eight decisions have two concrete options and an existing module', () => {
  const decisionIds = [
    'D-dock-geometry',
    'D-topbar-density',
    'D-tag-colors',
    'D-meta-columns',
    'D-grid-geometry',
    'D-dark-mode',
    'D-single-pane-chrome',
    'D-welcome-placement'
  ];

  assert.equal(data.decisions.length, 8);
  assert.deepEqual(data.decisions.map((decision) => decision.id), decisionIds);

  for (const decision of data.decisions) {
    assert.ok(decision.title.trim(), `${decision.id} title`);
    assert.ok(decision.question.trim(), `${decision.id} question`);
    assert.ok(decision.source.trim(), `${decision.id} source`);
    assert.ok(data.modules.some((module) => module.id === decision.moduleId), decision.id);
    assert.equal(decision.options.length, 2, `${decision.id} options`);
    assert.equal(new Set(decision.options.map((option) => option.id)).size, 2, `${decision.id} option ids`);
    for (const option of decision.options) {
      assert.ok(option.id.trim(), `${decision.id} option id`);
      assert.ok(option.label.trim(), `${decision.id} option label`);
      assert.ok(option.values.trim(), `${decision.id} option values`);
      assert.ok(option.description.trim(), `${decision.id} ${option.id} option description`);
    }
    // 取舍说明必须是逐选项的真实差异，不能是两个选项共用一句话。
    assert.equal(
      new Set(decision.options.map((option) => option.description)).size,
      2,
      `${decision.id} option descriptions must differ`
    );
  }
});

test('tokens and meta carry the confirmed values', () => {
  assert.match(data.meta.lastSyncedCommit, /^[0-9a-f]{7,}$/);
  assert.equal(data.meta.desktopVersion, '26103101');
  assert.deepEqual(data.meta.sourceDocs, ['docs/HANDOVER.md', 'docs/REQUIREMENTS-LEDGER.md']);

  assert.deepEqual(data.tokens.rowHeight, {
    compact: [36, 30],
    standard: [40, 34],
    relaxed: [44, 38]
  });
  assert.deepEqual(data.tokens.dock, {
    pillSingle: 340,
    pillDual: 180,
    card132Single: 568,
    card132Dual: 402,
    card240Single: 552,
    card240Dual: 402,
    preview132: 60,
    preview240: 110
  });
  assert.deepEqual(data.tokens.radius, { panel: 12, pill: 27, tag: 9 });
  assert.deepEqual(data.tokens.motion, { standard: 0.36, reduce: 0.12, hero: 0.2 });
});

test('token model covers all live panel sliders and stays inside their bounds', () => {
  const values = {
    rowHeightSingle: data.tokens.rowHeight.standard[0],
    rowHeightDual: data.tokens.rowHeight.standard[1],
    pillWidth: data.tokens.dock.pillSingle,
    card132: data.tokens.dock.card132Single,
    card240: data.tokens.dock.card240Single,
    preview132: data.tokens.dock.preview132,
    preview240: data.tokens.dock.preview240,
    radius: data.tokens.radius.panel,
    motion: data.tokens.motion.standard
  };

  for (const [key, value] of Object.entries(values)) {
    assert.ok(Number.isFinite(value) && value > 0, `${key} must be a positive number`);
  }

  assert.ok(values.rowHeightSingle >= 28 && values.rowHeightSingle <= 56);
  assert.ok(values.rowHeightDual >= 24 && values.rowHeightDual <= 52);
  assert.ok(values.pillWidth >= 200 && values.pillWidth <= 420);
  assert.ok(values.card132 >= 420 && values.card132 <= 720);
  assert.ok(values.card240 >= 420 && values.card240 <= 720);
  assert.ok(values.preview132 >= 40 && values.preview132 <= 120);
  assert.ok(values.preview240 >= 60 && values.preview240 <= 160);
  assert.ok(values.radius >= 6 && values.radius <= 30);
  assert.ok(values.motion >= 0.1 && values.motion <= 1);
});

test('glossary has all twelve terms and archive has at least four entries', () => {
  const requiredTerms = [
    '模块页',
    '设计状态',
    '实现状态',
    '决策卡',
    '冻结',
    '证据',
    '数据过期',
    '规格级一致',
    '五件套验收',
    '待记录',
    '批次',
    '台账条目'
  ];

  assert.ok(data.terms.length >= 12);
  for (const term of requiredTerms) {
    assert.ok(data.terms.some((entry) => entry.term === term), `missing term ${term}`);
  }
  for (const entry of data.terms) {
    assert.ok(entry.term.trim(), 'term name');
    assert.ok(entry.definition.trim(), `${entry.term} definition`);
  }

  assert.ok(data.archive.length >= 4);
  for (const entry of data.archive) {
    assert.ok(entry.title.trim());
    assert.match(entry.date, /^\d{4}-\d{2}-\d{2}$/);
    assert.ok(entry.source.trim(), `${entry.title} source`);
    assert.ok(entry.replacedBy.trim(), `${entry.title} replacedBy`);
    assert.ok(entry.link.trim(), `${entry.title} link`);
  }
});

test('validator rejects duplicate ids and wrong module counts', () => {
  const duplicate = clone();
  duplicate.modules[1].id = duplicate.modules[0].id;
  assert.ok(validateData(duplicate).some((error) => error.includes('duplicate module id')));

  const shortened = clone();
  shortened.modules.pop();
  assert.ok(validateData(shortened).some((error) => error.includes('exactly 16 modules')));
});

test('validator rejects illegal enums, batch refs and decision targets', () => {
  const fixture = clone();
  fixture.modules[0].designStatus = 'frozen';
  fixture.modules[0].implStatus = 'partial';
  fixture.modules[0].group = 'misc';
  fixture.modules[0].batches.push('B99');
  fixture.decisions[0].moduleId = 'ghost';
  fixture.decisions[1].options.pop();

  const errors = validateData(fixture);
  const expectedFragments = [
    'designStatus',
    'implStatus',
    'group',
    'B99',
    'unknown module ghost',
    'exactly 2 options'
  ];

  for (const fragment of expectedFragments) {
    assert.ok(errors.some((error) => error.includes(fragment)), `missing error for ${fragment}`);
  }
});

test('validator requires a per-option tradeoff and a confirmed choice', () => {
  const missingDescription = clone();
  delete missingDescription.decisions[0].options[0].description;
  assert.ok(
    validateData(missingDescription).some((error) =>
      error.includes('options[0] must contain id, label, values and description')
    ),
    validateData(missingDescription).join('\n')
  );

  const confirmed = clone();
  confirmed.decisions[0].status = 'confirmed';
  delete confirmed.decisions[0].confirmedOption;
  assert.ok(
    validateData(confirmed).some((error) => error.includes('confirmedOption is required')),
    validateData(confirmed).join('\n')
  );

  confirmed.decisions[0].confirmedOption = 'confirmed';
  assert.deepEqual(validateData(confirmed), []);

  confirmed.decisions[0].confirmedOption = 'ghost';
  assert.ok(
    validateData(confirmed).some((error) => error.includes('confirmedOption references unknown option ghost')),
    validateData(confirmed).join('\n')
  );
});

test('validator rejects thin glossaries, archives and empty definitions', () => {
  const fixture = clone();
  fixture.terms = fixture.terms.slice(0, 11);
  fixture.terms[0].definition = '   ';
  fixture.archive = fixture.archive.slice(0, 3);

  const errors = validateData(fixture);
  assert.ok(errors.some((error) => error.includes('at least 12 terms')));
  assert.ok(errors.some((error) => error.includes('definition')));
  assert.ok(errors.some((error) => error.includes('at least 4 archive')));
});

test('validator checks demo schema but not demo file existence', () => {
  const badType = clone();
  badType.modules[0].demo = { type: 'video', src: 'assets/demos/main-window.html' };
  assert.ok(validateData(badType).some((error) => error.includes('demo.type')));

  const badSrc = clone();
  badSrc.modules[0].demo = { type: 'live', src: 'assets/demos/main-window.png' };
  assert.ok(validateData(badSrc).some((error) => error.includes('demo.src')));

  const missingEvidence = clone();
  delete missingEvidence.modules[5].evidence;
  assert.ok(validateData(missingEvidence).some((error) => error.includes('evidence')));

  const missingDemoFile = clone();
  missingDemoFile.modules[0].demo.src = 'assets/demos/never-created.html';
  assert.deepEqual(validateData(missingDemoFile), []);
});

test('validator allows empty evidence and requires listed evidence files to exist', () => {
  const emptyEvidence = clone();
  emptyEvidence.modules.forEach((module) => { module.evidence = []; });
  assert.deepEqual(emptyEvidence.modules[0].evidence, []);
  assert.deepEqual(validateData(emptyEvidence), []);

  const missingEvidence = (path) => ({
    label: '尚未采集的截图',
    path,
    version: '26102804',
    date: '2026-10-28'
  });

  const missing = clone();
  missing.modules.forEach((module) => { module.evidence = []; });
  missing.modules[0].evidence = [missingEvidence('assets/evidence/never-created/shot.png')];
  const missingErrors = validateData(missing);
  assert.ok(
    missingErrors.some((error) => error.includes('main-window evidence[0] file not found')),
    missingErrors.join('\n')
  );

  const evidenceRoot = mkdtempSync(join(tmpdir(), 'dashboard-evidence-'));
  try {
    writeFileSync(join(evidenceRoot, 'shot.png'), 'fixture');

    const existing = clone();
    existing.modules.forEach((module) => { module.evidence = []; });
    existing.modules[0].evidence = [missingEvidence('shot.png')];
    assert.deepEqual(validateData(existing, { baseDir: evidenceRoot }), []);

    assert.ok(
      validateData(missing, { baseDir: evidenceRoot }).some((error) =>
        error.includes('file not found')
      )
    );
  } finally {
    rmSync(evidenceRoot, { recursive: true, force: true });
  }
});

import { readFileSync, existsSync } from 'node:fs';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import { dirname, join as joinPath } from 'node:path';

const dashboardRoot = joinPath(dirname(fileURLToPath(import.meta.url)), '..');
const ledgerSandbox = { window: {} };
vm.runInNewContext(readFileSync(joinPath(dashboardRoot, 'assets/ledger-data.js'), 'utf8'), ledgerSandbox);
const ledger = ledgerSandbox.window.DASHBOARD_LEDGER;

test('ledger extraction has V1 entries and valid module mappings', () => {
  assert.equal(ledger.source, 'docs/REQUIREMENTS-LEDGER.md');
  assert.equal(ledger.since, '2026-10-26');
  assert.ok(ledger.entries.length >= 50, `only ${ledger.entries.length} entries`);
  const moduleIds = new Set(data.modules.map((m) => m.id));
  let mapped = 0;
  let unclassified = 0;
  for (const entry of ledger.entries) {
    assert.match(entry.date, /^\d{4}-\d{2}-\d{2}$/);
    assert.ok(entry.text.trim().length > 0);
    assert.ok(Array.isArray(entry.moduleIds));
    for (const id of entry.moduleIds) assert.ok(moduleIds.has(id), `unknown module ${id}`);
    if (entry.moduleIds.length) mapped++;
    else unclassified++;
  }
  assert.ok(mapped > 0, 'no mapped entries');
  assert.ok(unclassified > 0, 'no unclassified entries');
  assert.ok(ledger.entries.some((e) => e.moduleIds.includes('dock')), 'dock mapping missing');
});

const projectSandbox = { window: {} };
vm.runInNewContext(readFileSync(joinPath(dashboardRoot, 'assets/project-data.js'), 'utf8'), projectSandbox);
const project = projectSandbox.window.DASHBOARD_PROJECT;

test('project page data has five non-empty sections', () => {
  assert.ok(project);
  for (const key of ['architecture', 'stack', 'versions', 'features', 'todos']) {
    assert.ok(Array.isArray(project[key]) && project[key].length > 0, `${key} empty`);
  }
  assert.ok(project.architecture.every((item) => item.title && item.body));
  assert.ok(project.versions.every((item) => item.version && item.note));
});

test('archive entries have resolvable local links', () => {
  assert.ok(data.archive.length >= 5, `archive only ${data.archive.length}`);
  for (const entry of data.archive) {
    assert.ok(entry.title && entry.date && entry.source && entry.replacedBy);
    assert.ok(entry.link, `${entry.title} missing link`);
    const resolved = joinPath(dashboardRoot, entry.link);
    assert.ok(existsSync(resolved), `${entry.link} does not resolve to a file`);
  }
});

test('every decision option has a 1:1 preview', () => {
  assert.equal(data.decisions.length, 8);
  for (const decision of data.decisions) {
    assert.equal(decision.options.length, 2, `${decision.id} options`);
    for (const option of decision.options) {
      assert.ok(option.preview, `${decision.id}/${option.id} preview missing`);
      assert.ok(['dock','toolbar','tags','columns','grid','dark','chrome','welcome'].includes(option.preview.kind), option.preview.kind);
      assert.equal(option.preview.frame.length, 2);
      assert.ok(option.preview.frame[0] >= 440 && option.preview.frame[0] <= 600);
    }
  }
});
