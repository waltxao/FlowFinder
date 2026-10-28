import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const DEFAULT_DATA_URL = new URL('../assets/data.js', import.meta.url);
const DASHBOARD_ROOT = fileURLToPath(new URL('..', import.meta.url));

const DESIGN_STATUSES = ['locked', 'pending', 'archived'];
const IMPL_STATUSES = ['not_started', 'in_progress', 'implemented', 'accepted'];
const GROUPS = ['window', 'tools', 'system'];
const DEMO_TYPES = ['live', 'static'];
const DECISION_STATUSES = ['pending', 'confirmed', 'deferred', 'rejected'];
const DATE_PATTERN = /^\d{4}-\d{2}-\d{2}$/;
const MODULE_ID_PATTERN = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;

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

const TOKEN_DOCK_KEYS = [
  'pillSingle',
  'pillDual',
  'card132Single',
  'card132Dual',
  'card240Single',
  'card240Dual',
  'preview132',
  'preview240'
];

const ROW_HEIGHT_LEVELS = ['compact', 'standard', 'relaxed'];

function hasOwn(object, key) {
  return Object.prototype.hasOwnProperty.call(object, key);
}

function isRecord(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function isNonEmptyString(value) {
  return typeof value === 'string' && value.trim().length > 0;
}

function isPositiveNumber(value) {
  return typeof value === 'number' && Number.isFinite(value) && value > 0;
}

function isStringArray(value, { allowEmpty = true } = {}) {
  if (!Array.isArray(value)) return false;
  if (!allowEmpty && value.length === 0) return false;
  return value.every(isNonEmptyString);
}

/**
 * Evaluate assets/data.js with a fake `window` object so the same file can be
 * consumed by the browser and by Node without a DOM or a bundler.
 */
export function loadData(dataUrl = DEFAULT_DATA_URL) {
  const source = readFileSync(dataUrl, 'utf8');
  const window = {};
  const evaluate = new Function(
    'window',
    `${source}\n;return window.DASHBOARD_DATA;`
  );
  const data = evaluate(window);

  if (!data) {
    throw new Error('assets/data.js did not assign window.DASHBOARD_DATA');
  }
  return data;
}

/**
 * Validate the dashboard data contract. Returns a list of human-readable
 * errors; an empty array means the data is valid.
 *
 * Evidence entries must point at files that exist on disk (resolved against
 * the dashboard root unless `baseDir` is given); an empty evidence array is
 * allowed. Demo files are intentionally NOT checked on disk: this task
 * defines the schema before the live demos and frames are captured.
 */
export function validateData(data, { baseDir = DASHBOARD_ROOT } = {}) {
  const errors = [];

  if (!isRecord(data)) {
    return ['data must be an object'];
  }

  validateMeta(data.meta, errors);
  validateTokens(data.tokens, errors);

  const moduleIds = new Set();
  const moduleOrders = new Set();
  const modules = Array.isArray(data.modules) ? data.modules : [];

  if (!Array.isArray(data.modules)) {
    errors.push('modules must be an array');
  } else {
    if (data.modules.length !== 16) {
      errors.push(`modules must contain exactly 16 modules (got ${data.modules.length})`);
    }

    data.modules.forEach((module, index) => {
      const label = isRecord(module) && isNonEmptyString(module.id)
        ? module.id
        : `modules[${index}]`;

      if (!isRecord(module)) {
        errors.push(`${label} must be an object`);
        return;
      }

      for (const field of MODULE_FIELDS) {
        if (!hasOwn(module, field)) errors.push(`${label} missing field ${field}`);
      }

      if (!isNonEmptyString(module.id)) {
        errors.push(`${label} id must be a non-empty string`);
      } else {
        if (moduleIds.has(module.id)) errors.push(`duplicate module id ${module.id}`);
        moduleIds.add(module.id);
        if (!MODULE_ID_PATTERN.test(module.id)) {
          errors.push(`${label} id must be kebab-case`);
        }
      }

      if (!Number.isInteger(module.order)) {
        errors.push(`${label} order must be an integer`);
      } else {
        if (moduleOrders.has(module.order)) errors.push(`duplicate module order ${module.order}`);
        moduleOrders.add(module.order);
        if (module.order < 1 || module.order > 16) {
          errors.push(`${label} order must be between 1 and 16`);
        }
      }

      if (!isNonEmptyString(module.title)) errors.push(`${label} title must be a non-empty string`);
      if (!isNonEmptyString(module.nav)) errors.push(`${label} nav must be a non-empty string`);
      if (!isNonEmptyString(module.responsibility)) {
        errors.push(`${label} responsibility must be a non-empty string`);
      }

      if (!GROUPS.includes(module.group)) {
        errors.push(`${label} has invalid group "${module.group}"`);
      }
      if (!DESIGN_STATUSES.includes(module.designStatus)) {
        errors.push(`${label} has invalid designStatus "${module.designStatus}"`);
      }
      if (!IMPL_STATUSES.includes(module.implStatus)) {
        errors.push(`${label} has invalid implStatus "${module.implStatus}"`);
      }

      if (!isStringArray(module.batches, { allowEmpty: false })) {
        errors.push(`${label} batches must be a non-empty string array`);
      }

      if (!isStringArray(module.sourceMocks)) {
        errors.push(`${label} sourceMocks must be a string array`);
      }

      if (hasOwn(module, 'sourceNote') && !isNonEmptyString(module.sourceNote)) {
        errors.push(`${label} sourceNote must be a non-empty string when present`);
      }

      validateDemo(label, module.demo, errors);

      if (!isStringArray(module.mustMatch, { allowEmpty: false })) {
        errors.push(`${label} mustMatch must be a non-empty string array`);
      }
      if (!isStringArray(module.interactions, { allowEmpty: false })) {
        errors.push(`${label} interactions must be a non-empty string array`);
      }
      if (!isStringArray(module.states, { allowEmpty: false })) {
        errors.push(`${label} states must be a non-empty string array`);
      }
      if (!isStringArray(module.gaps)) {
        errors.push(`${label} gaps must be a string array`);
      }
      if (!isStringArray(module.ledgerTags, { allowEmpty: false })) {
        errors.push(`${label} ledgerTags must be a non-empty string array`);
      }

      if (!Array.isArray(module.codeMap) || module.codeMap.length === 0) {
        errors.push(`${label} codeMap must be a non-empty array`);
      } else {
        module.codeMap.forEach((entry, entryIndex) => {
          if (!isRecord(entry) || !isNonEmptyString(entry.path) || !isNonEmptyString(entry.symbol)) {
            errors.push(`${label} codeMap[${entryIndex}] must contain path and symbol`);
          }
        });
      }

      if (!Array.isArray(module.evidence)) {
        errors.push(`${label} evidence must be an array`);
      } else {
        module.evidence.forEach((entry, entryIndex) => {
          if (
            !isRecord(entry) ||
            !isNonEmptyString(entry.label) ||
            !isNonEmptyString(entry.path) ||
            !isNonEmptyString(entry.version) ||
            !isNonEmptyString(entry.date)
          ) {
            errors.push(`${label} evidence[${entryIndex}] must contain label, path, version and date`);
            return;
          }
          if (!existsSync(resolve(baseDir, entry.path))) {
            errors.push(`${label} evidence[${entryIndex}] file not found: ${entry.path}`);
          }
        });
      }

      validateAcceptance(label, module.acceptance, errors);
    });
  }

  const batchIds = new Set();
  if (!Array.isArray(data.batches)) {
    errors.push('batches must be an array');
  } else {
    if (data.batches.length !== 7) {
      errors.push(`batches must contain exactly 7 batches (got ${data.batches.length})`);
    }

    data.batches.forEach((batch, index) => {
      const label = isRecord(batch) && isNonEmptyString(batch.id)
        ? `batch ${batch.id}`
        : `batches[${index}]`;

      if (!isRecord(batch)) {
        errors.push(`${label} must be an object`);
        return;
      }

      if (!isNonEmptyString(batch.id)) {
        errors.push(`${label} id must be a non-empty string`);
      } else {
        if (batchIds.has(batch.id)) errors.push(`duplicate batch id ${batch.id}`);
        batchIds.add(batch.id);
      }

      if (!isNonEmptyString(batch.title)) errors.push(`${label} title must be a non-empty string`);
      if (!IMPL_STATUSES.includes(batch.status)) {
        errors.push(`${label} has invalid status "${batch.status}"`);
      }
      if (!isNonEmptyString(batch.acceptance)) {
        errors.push(`${label} acceptance must be a non-empty string`);
      }
      if (!isStringArray(batch.moduleIds)) {
        errors.push(`${label} moduleIds must be a string array`);
      } else {
        for (const moduleId of batch.moduleIds) {
          if (!moduleIds.has(moduleId)) {
            errors.push(`${label} references unknown module ${moduleId}`);
          }
        }
      }
    });

    // Catch drift in the other direction too: a batch must list every module
    // whose batches array contains it, otherwise the batch page counts lie.
    for (const batch of data.batches) {
      if (!isRecord(batch) || !isNonEmptyString(batch.id) || !isStringArray(batch.moduleIds)) continue;
      for (const moduleId of batch.moduleIds) {
        const module = modules.find((candidate) => isRecord(candidate) && candidate.id === moduleId);
        if (!module || !Array.isArray(module.batches)) continue;
        if (!module.batches.includes(batch.id)) {
          errors.push(`batch ${batch.id} lists ${moduleId} but the module batches omit it`);
        }
      }
    }
  }

  for (const module of modules) {
    if (!isRecord(module) || !Array.isArray(module.batches)) continue;
    for (const batchId of module.batches) {
      if (!batchIds.has(batchId)) {
        errors.push(`${module.id} references unknown batch ${batchId}`);
      }
    }
  }

  if (!Array.isArray(data.decisions)) {
    errors.push('decisions must be an array');
  } else {
    if (data.decisions.length < 8) {
      errors.push(`decisions must contain at least 8 decisions (got ${data.decisions.length})`);
    }

    const decisionIds = new Set();
    data.decisions.forEach((decision, index) => {
      const label = isRecord(decision) && isNonEmptyString(decision.id)
        ? `decision ${decision.id}`
        : `decisions[${index}]`;

      if (!isRecord(decision)) {
        errors.push(`${label} must be an object`);
        return;
      }

      if (!isNonEmptyString(decision.id)) {
        errors.push(`${label} id must be a non-empty string`);
      } else {
        if (decisionIds.has(decision.id)) errors.push(`duplicate decision id ${decision.id}`);
        decisionIds.add(decision.id);
      }

      if (!isNonEmptyString(decision.title)) errors.push(`${label} title must be a non-empty string`);
      if (!isNonEmptyString(decision.question)) {
        errors.push(`${label} question must be a non-empty string`);
      }
      if (!isNonEmptyString(decision.source)) errors.push(`${label} source must be a non-empty string`);
      if (!DECISION_STATUSES.includes(decision.status)) {
        errors.push(`${label} has invalid status "${decision.status}"`);
      }
      if (!isNonEmptyString(decision.moduleId)) {
        errors.push(`${label} moduleId must be a non-empty string`);
      } else if (!moduleIds.has(decision.moduleId)) {
        errors.push(`${label} references unknown module ${decision.moduleId}`);
      }

      if (!Array.isArray(decision.options) || decision.options.length !== 2) {
        errors.push(`${label} must contain exactly 2 options`);
      } else {
        const optionIds = new Set();
        decision.options.forEach((option, optionIndex) => {
          if (
            !isRecord(option) ||
            !isNonEmptyString(option.id) ||
            !isNonEmptyString(option.label) ||
            !isNonEmptyString(option.values) ||
            !isNonEmptyString(option.description)
          ) {
            errors.push(`${label} options[${optionIndex}] must contain id, label, values and description`);
            return;
          }
          if (optionIds.has(option.id)) errors.push(`${label} duplicate option id ${option.id}`);
          optionIds.add(option.id);
        });

        // A confirmed decision is read-only in the dashboard; it must name the
        // option that was confirmed so the card can show the confirmed choice.
        if (decision.status === 'confirmed') {
          if (!isNonEmptyString(decision.confirmedOption)) {
            errors.push(`${label} confirmedOption is required when status is confirmed`);
          } else if (!optionIds.has(decision.confirmedOption)) {
            errors.push(`${label} confirmedOption references unknown option ${decision.confirmedOption}`);
          }
        } else if (hasOwn(decision, 'confirmedOption') && !isNonEmptyString(decision.confirmedOption)) {
          errors.push(`${label} confirmedOption must be a non-empty string when present`);
        }
      }
    });
  }

  if (!Array.isArray(data.terms)) {
    errors.push('terms must be an array');
  } else {
    if (data.terms.length < 12) {
      errors.push(`terms must contain at least 12 terms (got ${data.terms.length})`);
    }

    const terms = new Set();
    data.terms.forEach((entry, index) => {
      const label = isRecord(entry) && isNonEmptyString(entry.term)
        ? `term ${entry.term}`
        : `terms[${index}]`;

      if (!isRecord(entry) || !isNonEmptyString(entry.term) || !isNonEmptyString(entry.definition)) {
        errors.push(`${label} must contain a non-empty term and definition`);
        return;
      }
      if (terms.has(entry.term)) errors.push(`duplicate term ${entry.term}`);
      terms.add(entry.term);
    });
  }

  if (!Array.isArray(data.archive)) {
    errors.push('archive must be an array');
  } else {
    if (data.archive.length < 4) {
      errors.push(`archive must contain at least 4 archive entries (got ${data.archive.length})`);
    }

    data.archive.forEach((entry, index) => {
      const label = isRecord(entry) && isNonEmptyString(entry.title)
        ? `archive ${entry.title}`
        : `archive[${index}]`;

      if (
        !isRecord(entry) ||
        !isNonEmptyString(entry.title) ||
        !isNonEmptyString(entry.date) ||
        !isNonEmptyString(entry.source) ||
        !isNonEmptyString(entry.replacedBy) ||
        !isNonEmptyString(entry.link)
      ) {
        errors.push(`${label} must contain title, date, source, replacedBy and link`);
        return;
      }
      if (!DATE_PATTERN.test(entry.date)) {
        errors.push(`${label} date must use YYYY-MM-DD`);
      }
    });
  }

  return errors;
}

function validateMeta(meta, errors) {
  if (!isRecord(meta)) {
    errors.push('meta must be an object');
    return;
  }

  for (const field of ['version', 'updatedAt', 'lastSyncedCommit', 'desktopVersion']) {
    if (!isNonEmptyString(meta[field])) errors.push(`meta.${field} must be a non-empty string`);
  }
  if (isNonEmptyString(meta.updatedAt) && !DATE_PATTERN.test(meta.updatedAt)) {
    errors.push('meta.updatedAt must use YYYY-MM-DD');
  }
  if (isNonEmptyString(meta.lastSyncedCommit) && !/^[0-9a-f]{7,40}$/.test(meta.lastSyncedCommit)) {
    errors.push('meta.lastSyncedCommit must be a short or full git hash');
  }
  if (!isStringArray(meta.sourceDocs, { allowEmpty: false })) {
    errors.push('meta.sourceDocs must be a non-empty string array');
  }
}

function validateTokens(tokens, errors) {
  if (!isRecord(tokens)) {
    errors.push('tokens must be an object');
    return;
  }

  if (!isRecord(tokens.rowHeight)) {
    errors.push('tokens.rowHeight must be an object');
  } else {
    for (const level of ROW_HEIGHT_LEVELS) {
      const pair = tokens.rowHeight[level];
      if (!Array.isArray(pair) || pair.length !== 2 || !pair.every(isPositiveNumber)) {
        errors.push(`tokens.rowHeight.${level} must contain two positive numbers`);
      }
    }
  }

  if (!isRecord(tokens.dock)) {
    errors.push('tokens.dock must be an object');
  } else {
    for (const key of TOKEN_DOCK_KEYS) {
      if (!isPositiveNumber(tokens.dock[key])) errors.push(`tokens.dock.${key} must be a positive number`);
    }
  }

  if (!isRecord(tokens.radius)) {
    errors.push('tokens.radius must be an object');
  } else {
    for (const key of ['panel', 'pill', 'tag']) {
      if (!isPositiveNumber(tokens.radius[key])) errors.push(`tokens.radius.${key} must be a positive number`);
    }
  }

  if (!isRecord(tokens.motion)) {
    errors.push('tokens.motion must be an object');
  } else {
    for (const key of ['standard', 'reduce', 'hero']) {
      if (!isPositiveNumber(tokens.motion[key])) errors.push(`tokens.motion.${key} must be a positive number`);
    }
  }

  if (!isRecord(tokens.glass)) {
    errors.push('tokens.glass must be an object');
  } else {
    for (const key of ['card', 'sidebar']) {
      if (!isNonEmptyString(tokens.glass[key])) errors.push(`tokens.glass.${key} must be a non-empty string`);
    }
  }
}

function validateDemo(label, demo, errors) {
  if (!isRecord(demo)) {
    errors.push(`${label} demo must be an object`);
    return;
  }
  if (!DEMO_TYPES.includes(demo.type)) {
    errors.push(`${label} has invalid demo.type "${demo.type}"`);
    return;
  }
  if (demo.type === 'live' && (!isNonEmptyString(demo.src) || !demo.src.endsWith('.html'))) {
    errors.push(`${label} demo.src must be a non-empty .html path for live demos`);
  }
  if (hasOwn(demo, 'frame')) {
    if (
      !Array.isArray(demo.frame) ||
      demo.frame.length !== 2 ||
      !demo.frame.every(isPositiveNumber)
    ) {
      errors.push(`${label} demo.frame must contain two positive numbers`);
    }
  }
}

function validateAcceptance(label, acceptance, errors) {
  if (!isRecord(acceptance)) {
    errors.push(`${label} acceptance must be an object`);
    return;
  }
  if (!isNonEmptyString(acceptance.tests)) {
    errors.push(`${label} acceptance.tests must be a non-empty string`);
  }
  if (!Number.isInteger(acceptance.screenshots) || acceptance.screenshots < 0) {
    errors.push(`${label} acceptance.screenshots must be a non-negative integer`);
  }
  if (typeof acceptance.docs !== 'boolean') {
    errors.push(`${label} acceptance.docs must be a boolean`);
  }
  if (!isNonEmptyString(acceptance.desktopVersion)) {
    errors.push(`${label} acceptance.desktopVersion must be a non-empty string`);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const data = loadData();
    const errors = validateData(data);
    if (errors.length > 0) {
      console.error(`data.js validation failed with ${errors.length} error(s):`);
      for (const error of errors) console.error(`- ${error}`);
      process.exitCode = 1;
    } else {
      console.log(
        `data.js OK: ${data.modules.length} modules, ${data.batches.length} batches, ` +
          `${data.decisions.length} decisions, ${data.terms.length} terms, ${data.archive.length} archive entries`
      );
    }
  } catch (error) {
    console.error(error);
    process.exitCode = 1;
  }
}
