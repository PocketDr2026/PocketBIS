#!/usr/bin/env node
// PocketBIS data pipeline (offline, never loaded by the game).
//
//   node tools/pbis-data.js ingest <path to WTF\Account\<ACCOUNT>\SavedVariables\PocketBIS.lua>
//       Copies the client facts that /pbis verify saved into research/evidence/forever.json.
//   node tools/pbis-data.js build [--check]
//       Reads research/curated/*.json and the evidence, evaluates every recommendation with
//       the addon's own Data/Verify.lua, and regenerates Data/GearDatabase.lua,
//       Data/Gear/<CLASS>.lua, Data/VerifyQueue.lua and research/reports/. Only
//       recommendations that pass every check are written to the game database.
//       --check writes nothing and exits 1 if the generated files are out of date.
//   node tools/pbis-data.js apply-ids
//       Writes item IDs that /pbis resolve matched to exactly one client item into
//       research/curated/*.json (with a "client" citation). Ambiguous names are listed.
//   node tools/pbis-data.js report
//       Prints the coverage summary without writing anything.
//   node tools/pbis-data.js import <file.csv|file.json> --provider <key> [--replace] [--dry-run]
//       Merges recommendations chosen by a provider in research/sources.json (PocketBIS, an
//       independent contributor, or a licensed source with a recorded written grant) into
//       research/curated/. Never marks anything verified, never overwrites a curated pick
//       unless --replace is given, and writes nothing if any row or the merged result is invalid.
//
// Options: --root <dir> (project root; default: this repo), --today YYYY-MM-DD.
'use strict';
const fs = require('fs');
const path = require('path');

const fengariPath = require.resolve('fengari', { paths: [path.join(__dirname, '..', 'tests', 'node_modules'), __dirname] });
const { lua, lauxlib, lualib, to_luastring } = require(fengariPath);

const CLASS_ORDER = ['WARRIOR', 'PALADIN', 'HUNTER', 'ROGUE', 'PRIEST', 'SHAMAN', 'MAGE', 'WARLOCK', 'DRUID'];
const DB_SOURCE_KEY = 'pocketbis';

// ------------------------------------------------------------------ args
function parseArgs(argv) {
  const out = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--check') out.check = true;
    else if (a === '--root') out.root = argv[++i];
    else if (a === '--today') out.today = argv[++i];
    else if (a === '--provider') out.provider = argv[++i];
    else if (a === '--replace') out.replace = true;
    else if (a === '--dry-run') out.dryRun = true;
    else out._.push(a);
  }
  return out;
}

// ------------------------------------------------------------------ Lua bridge
function luaString(s) {
  let out = '"';
  for (const ch of String(s)) {
    const c = ch.codePointAt(0);
    if (ch === '\\') out += '\\\\';
    else if (ch === '"') out += '\\"';
    else if (ch === '\n') out += '\\n';
    else if (ch === '\r') out += '\\r';
    else if (c < 32 || c === 127) out += '\\' + String(c).padStart(3, '0');
    else out += ch;
  }
  return out + '"';
}
const LUA_IDENT = /^[A-Za-z_][A-Za-z0-9_]*$/;
const LUA_KEYWORDS = new Set(['and', 'break', 'do', 'else', 'elseif', 'end', 'false', 'for', 'function', 'if', 'in', 'local', 'nil', 'not', 'or', 'repeat', 'return', 'then', 'true', 'until', 'while', 'goto']);

// JS value -> Lua source. Object keys are always strings unless numericKeys is set.
function toLua(v, indent = '', opts = {}) {
  if (v === null || v === undefined) return 'nil';
  if (typeof v === 'boolean') return String(v);
  if (typeof v === 'number') {
    if (!Number.isFinite(v)) throw new Error('cannot serialize non-finite number');
    return String(v);
  }
  if (typeof v === 'string') return luaString(v);
  const inner = indent + '  ';
  const pretty = opts.pretty !== false;
  const nl = pretty ? '\n' : ' ';
  const pad = pretty ? inner : '';
  const childOpts = { ...opts, numericKeys: false };
  if (Array.isArray(v)) {
    if (v.length === 0) return '{}';
    return '{' + nl + v.map((x) => pad + toLua(x, inner, childOpts) + ',').join(nl) + nl + (pretty ? indent : '') + '}';
  }
  const keys = Object.keys(v).filter((k) => v[k] !== undefined && v[k] !== null).sort((a, b) => {
    if (opts.numericKeys) return Number(a) - Number(b);
    return a < b ? -1 : a > b ? 1 : 0;
  });
  if (keys.length === 0) return '{}';
  const parts = keys.map((k) => {
    let key;
    if (opts.numericKeys) key = '[' + Number(k) + ']';
    else if (LUA_IDENT.test(k) && !LUA_KEYWORDS.has(k)) key = k;
    else key = '[' + luaString(k) + ']';
    return pad + key + ' = ' + toLua(v[k], inner, childOpts) + ',';
  });
  return '{' + nl + parts.join(nl) + nl + (pretty ? indent : '') + '}';
}

const LUA_JSON = `
local function enc(v, out)
  local t = type(v)
  if t == "nil" then out[#out + 1] = "null"
  elseif t == "boolean" then out[#out + 1] = tostring(v)
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then out[#out + 1] = "null"
    elseif math.type and math.type(v) == "integer" then out[#out + 1] = string.format("%d", v)
    elseif v == math.floor(v) and math.abs(v) < 2^53 then out[#out + 1] = string.format("%d", math.floor(v))
    else out[#out + 1] = string.format("%.17g", v) end
  elseif t == "string" then
    out[#out + 1] = '"' .. v:gsub('[%c"\\\\]', function(c) return string.format("\\\\u%04x", c:byte()) end) .. '"'
  elseif t == "table" then
    local n, count = #v, 0
    for _ in pairs(v) do count = count + 1 end
    if count == n then
      out[#out + 1] = "["
      for i = 1, n do if i > 1 then out[#out + 1] = "," end enc(v[i], out) end
      out[#out + 1] = "]"
    else
      out[#out + 1] = "{"
      local first = true
      local keys = {}
      for k in pairs(v) do keys[#keys + 1] = k end
      table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
      for _, k in ipairs(keys) do
        local kt = type(k)
        if kt == "string" or kt == "number" then
          if not first then out[#out + 1] = "," end
          first = false
          enc(tostring(k), out); out[#out + 1] = ":"; enc(v[k], out)
        end
      end
      out[#out + 1] = "}"
    end
  else out[#out + 1] = "null" end
end
function json(v) local out = {}; enc(v, out); return table.concat(out) end
`;

class LuaEngine {
  constructor(root, files) {
    this.L = lauxlib.luaL_newstate();
    lualib.luaL_openlibs(this.L);
    this.run(LUA_JSON);
    this.run('ns = {}; ADDON_FILES = {}');
    for (const f of files) {
      this.setGlobal('__SRC', fs.readFileSync(path.join(root, f), 'utf8'));
      this.run(`local chunk = assert(load(__SRC, "@${f}", "t", _G)); chunk("PocketBIS", ns)`);
    }
  }
  setGlobal(name, str) {
    lua.lua_pushstring(this.L, to_luastring(str));
    lua.lua_setglobal(this.L, to_luastring(name));
  }
  run(code) {
    const L = this.L;
    if (lauxlib.luaL_loadstring(L, to_luastring(code)) !== lua.LUA_OK || lua.lua_pcall(L, 0, 1, 0) !== lua.LUA_OK) {
      const msg = lua.lua_tojsstring(L, -1);
      lua.lua_pop(L, 1);
      throw new Error('Lua: ' + msg);
    }
    const out = lua.lua_isstring(L, -1) ? lua.lua_tojsstring(L, -1) : null;
    lua.lua_pop(L, 1);
    return out;
  }
  json(code) { return JSON.parse(this.run(code)); }
}

function engineFor(root) {
  return new LuaEngine(root, ['Core/Init.lua', 'Data/Constants.lua', 'Data/Schema.lua', 'Data/Recommend.lua', 'Data/Verify.lua']);
}

// ------------------------------------------------------------------ files
const readJSON = (p) => JSON.parse(fs.readFileSync(p, 'utf8'));
function writeFileIfChanged(p, content, changed, check) {
  const old = fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : null;
  if (old === content) return;
  changed.push(p);
  if (!check) {
    fs.mkdirSync(path.dirname(p), { recursive: true });
    fs.writeFileSync(p, content);
  }
}
function evidencePath(root) { return path.join(root, 'research', 'evidence', 'forever.json'); }
function loadEvidence(root) {
  const p = evidencePath(root);
  return fs.existsSync(p) ? readJSON(p) : { formats: {}, observations: {} };
}

// ------------------------------------------------------------------ constants (from the addon itself)
function loadConstants(engine) {
  return engine.json(`
    local C = ns.C
    local out = { classes = {}, brackets = {}, slots = {}, sourceTypes = {}, factions = C.FACTIONS }
    for _, c in ipairs(C.CLASSES) do
      local specs = {}
      for _, s in ipairs(c.specs) do specs[#specs + 1] = s.key end
      out.classes[#out.classes + 1] = { token = c.token, specs = specs }
    end
    for _, b in ipairs(C.BRACKETS) do out.brackets[#out.brackets + 1] = { id = b.id, min = b.min, max = b.max } end
    out.slotLabels = {}
    for _, s in ipairs(C.TRACKED_SLOTS) do out.slots[#out.slots + 1] = s.key; out.slotLabels[s.key] = s.label end
    for k, def in pairs(C.SOURCE_TYPES) do out.sourceTypes[k] = def end
    return json(out)`);
}

// ------------------------------------------------------------------ curated input
const CELL_FIELDS = new Set(['pick', 'alternatives', 'rationale', 'none', 'research']);
const ITEM_FIELDS = new Set(['name', 'itemID', 'source', 'citations', 'notes', 'observed', 'provider']);
const CITATION_FIELDS = new Set(['site', 'url', 'checked', 'facts']);
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

// ------------------------------------------------------------------ providers (who chose a pick)
// Returns null when the provider's picks may be used, or the reason they may not.
function providerProblem(providers, key) {
  const p = providers[key];
  if (!p) return `provider '${key}' is not in research/sources.json providers`;
  if (p.kind === 'own') return null;
  if (p.kind === 'contributor') {
    if (typeof p.license !== 'string' || !p.license.trim()) return `contributor '${key}' has no license`;
    if (!DATE_RE.test(p.agreed || '')) return `contributor '${key}' has no agreed date`;
    return null;
  }
  if (p.kind === 'licensed') {
    const g = p.grant;
    if (!g) return `provider '${key}' has no written permission (grant is empty)`;
    if (g.revoked) return `provider '${key}' revoked permission on ${g.revoked}`;
    for (const f of ['from', 'scope', 'attribution']) if (typeof g[f] !== 'string' || !g[f].trim()) return `provider '${key}' grant.${f} is missing`;
    if (!DATE_RE.test(g.date || '')) return `provider '${key}' grant.date must be YYYY-MM-DD`;
    if (g.redistribute !== true) return `provider '${key}' grant does not allow shipping the data in the addon (redistribute)`;
    return null;
  }
  return `provider '${key}' has unknown kind '${p.kind}'`;
}

// The record written to the game database's `sources` for a provider.
function providerRecord(providers, key, retrieved) {
  const p = providers[key];
  const license = p.kind === 'licensed'
    ? `Used with written permission from ${p.grant.from} (${p.grant.date}): ${p.grant.scope}. ${p.grant.attribution}`
    : p.license;
  const rec = { name: p.name, license, retrieved };
  if (p.url) rec.url = p.url;
  return rec;
}

function readCuratedDocs(root) {
  const dir = path.join(root, 'research', 'curated');
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir).filter((f) => f.endsWith('.json')).sort().map((file) => {
    try { return { file, doc: readJSON(path.join(dir, file)) }; } catch (e) { return { file, error: `invalid JSON: ${e.message}` }; }
  });
}

function loadCurated(root, K, sites, providers) {
  return validateCurated(readCuratedDocs(root), K, sites, providers);
}

function validateCurated(docs, K, sites, providers) {
  const errors = [];
  const rows = []; // one per item (pick or alternative)
  const cells = []; // one per curated class/spec/faction/bracket/slot
  const inspect = []; // queued for fact collection only
  const classByToken = Object.fromEntries(K.classes.map((c) => [c.token, c]));
  const bracketById = Object.fromEntries(K.brackets.map((b) => [b.id, b]));
  const slotSet = new Set(K.slots);
  const seenCells = new Set();
  for (const { file, doc, error } of docs) {
    if (error) { errors.push(`${file}: ${error}`); continue; }
    const err = (p, m) => errors.push(`${file}: ${p}: ${m}`);
    const cls = classByToken[doc.class];
    if (!cls) { err('class', `unknown class ${doc.class}`); continue; }
    if (!cls.specs.includes(doc.spec)) { err('spec', `unknown spec ${doc.spec} for ${doc.class}`); continue; }
    if (typeof doc.curator !== 'string' || !doc.curator.trim()) err('curator', 'required');
    // Items to collect client facts for (stats, level, slot) before anyone decides on them.
    // They go into the verify queue but are never recommended.
    for (const [i, it] of (doc.inspect || []).entries()) {
      if (!(Number.isInteger(it.itemID) && it.itemID > 0) || typeof it.name !== 'string') { err(`inspect[${i}]`, 'needs itemID and name'); continue; }
      inspect.push({ class: doc.class, spec: doc.spec, faction: it.faction || 'Both', bracket: bracketById[it.bracket] || K.brackets[0], slot: it.slot || 'inspect', role: 'inspect', item: it, file });
    }
    for (const [bid, factions] of Object.entries(doc.brackets || {})) {
      const bracket = bracketById[bid];
      if (!bracket) { err(bid, 'unknown bracket'); continue; }
      for (const [faction, slots] of Object.entries(factions)) {
        if (!['Alliance', 'Horde', 'Both'].includes(faction)) { err(`${bid}.${faction}`, 'faction must be Alliance, Horde or Both'); continue; }
        for (const [slot, cell] of Object.entries(slots)) {
          const p = `${bid}.${faction}.${slot}`;
          if (!slotSet.has(slot)) { err(p, 'unknown or untracked slot'); continue; }
          for (const k of Object.keys(cell)) if (!CELL_FIELDS.has(k)) err(p, `unknown field ${k}`);
          if (cell.pick && cell.none) err(p, 'a cell has either a pick or a "none" reason, not both');
          if (!cell.pick && !cell.none) err(p, 'needs a pick or a "none" reason');
          const facs = faction === 'Both' ? ['Alliance', 'Horde'] : [faction];
          for (const f of facs) {
            const key = `${doc.class}.${doc.spec}.${f}.${bid}.${slot}`;
            if (seenCells.has(key)) err(p, `cell defined twice (${key}; check Both vs ${f})`);
            seenCells.add(key);
          }
          const base = { class: doc.class, spec: doc.spec, faction, bracket, slot, file };
          const cellRec = { ...base, rationale: cell.rationale || null, none: cell.none || null, research: cell.research || [], items: [] };
          cells.push(cellRec);
          const items = [];
          if (cell.pick) items.push(['pick', cell.pick]);
          (cell.alternatives || []).forEach((a, i) => items.push([`alt${i + 1}`, a]));
          for (const [role, item] of items) {
            const ip = `${p}.${role}`;
            if (typeof item !== 'object' || !item) { err(ip, 'must be an object'); continue; }
            for (const k of Object.keys(item)) if (!ITEM_FIELDS.has(k)) err(ip, `unknown field ${k}`);
            if (typeof item.name !== 'string' || !item.name.trim()) err(ip, 'name required');
            if (item.itemID !== null && item.itemID !== undefined && !(Number.isInteger(item.itemID) && item.itemID > 0)) err(ip, 'itemID must be a positive integer or null');
            if (item.source !== undefined && (typeof item.source !== 'object' || !K.sourceTypes[item.source.type])) err(ip, 'source.type must be one of ' + Object.keys(K.sourceTypes).join(', '));
            const providerKey = item.provider || DB_SOURCE_KEY;
            const why = providerProblem(providers, providerKey);
            if (why) err(ip, why);
            // A licensed provider's own pages may be cited only on the items it provided under its grant.
            const grantedSite = !why && providers[providerKey].kind === 'licensed' ? providers[providerKey].site : null;
            for (const [ci, c] of (item.citations || []).entries()) {
              const cp = `${ip}.citations[${ci}]`;
              for (const k of Object.keys(c)) if (!CITATION_FIELDS.has(k)) err(cp, `unknown field ${k}`);
              const site = sites[c.site];
              if (!site) err(cp, `site '${c.site}' is not in research/sources.json`);
              else if (site.use !== 'cite' && c.site !== grantedSite) err(cp, `site '${c.site}' may not be cited (${site.use}): ${site.terms}`);
              if (typeof c.url !== 'string' || !/^https?:\/\//.test(c.url)) err(cp, 'url required');
              if (!DATE_RE.test(c.checked || '')) err(cp, 'checked must be YYYY-MM-DD');
            }
            const row = { ...base, role, item, cell: cellRec };
            rows.push(row);
            cellRec.items.push(row);
          }
        }
      }
    }
  }
  return { rows, cells, inspect, errors };
}

// ------------------------------------------------------------------ evaluation
function observationsFor(evidence, itemID) {
  const byObserver = evidence.observations[String(itemID)] || {};
  return Object.values(byObserver);
}

function evaluateRows(engine, rows, evidence) {
  if (rows.length === 0) return [];
  const input = rows.map((r) => ({
    candidate: {
      class: r.class, faction: r.faction, bracket: r.bracket, slot: r.slot,
      itemID: r.item.itemID || null, name: r.item.name, source: r.item.source || null, citations: r.item.citations || [],
    },
    observations: r.item.itemID ? observationsFor(evidence, r.item.itemID) : [],
  }));
  engine.setGlobal('__INPUT', toLua({ rows: input, formats: evidence.formats || {} }, '', { pretty: false }));
  return engine.json(`
    local input = assert(load("return " .. __INPUT))()
    local out = {}
    for i, r in ipairs(input.rows) do out[i] = ns.Verify.Evaluate(r.candidate, r.observations or {}, input.formats) end
    return json(out)`);
}

function latestDate(evidence, itemID) {
  let best = null;
  for (const o of observationsFor(evidence, itemID)) {
    const d = (o.observer && o.observer.date) || o.ingested;
    if (d && (!best || d > best)) best = d;
  }
  return best;
}

function equipLocOf(evidence, itemID) {
  for (const o of observationsFor(evidence, itemID)) if (o.loaded && o.equipLoc) return o.equipLoc;
  return null;
}

// Cross-slot rules: a two-hand main hand leaves no off hand; one ring/trinket cannot be worn twice
// unless the client says it is not unique (PocketBIS cannot read uniqueness yet, so it warns).
function applySetRules(cells, evidence) {
  const groups = new Map();
  for (const c of cells) {
    const k = `${c.class}.${c.spec}.${c.faction}.${c.bracket.id}`;
    if (!groups.has(k)) groups.set(k, {});
    groups.get(k)[c.slot] = c;
  }
  for (const g of groups.values()) {
    const main = g.MainHand && g.MainHand.items.find((r) => r.role === 'pick');
    const off = g.SecondaryHand && g.SecondaryHand.items.find((r) => r.role === 'pick');
    if (main && off && main.item.itemID && equipLocOf(evidence, main.item.itemID) === 'INVTYPE_2HWEAPON') {
      off.result.checks.push({ id: 'set', result: 'fail', detail: 'main-hand pick is a two-hand weapon' });
      off.result.status = 'failed';
    }
    for (const [a, b] of [['Finger0', 'Finger1'], ['Trinket0', 'Trinket1']]) {
      const ra = g[a] && g[a].items.find((r) => r.role === 'pick');
      const rb = g[b] && g[b].items.find((r) => r.role === 'pick');
      if (ra && rb && ra.item.itemID && ra.item.itemID === rb.item.itemID) {
        rb.result.checks.push({ id: 'set', result: 'warn', detail: `same item as ${a}; wearing two needs a non-unique item` });
      }
    }
  }
}

function cellStatus(cell) {
  if (cell.none) return 'none';
  const pick = cell.items.find((r) => r.role === 'pick');
  if (!pick) return 'missing';
  if (!pick.item.itemID) return 'needs-id';
  return pick.result.status; // verified | failed | pending
}

// ------------------------------------------------------------------ generation
function dbItem(row, evidence, opts) {
  const e = { itemID: row.item.itemID, name: row.item.name, source: row.item.source };
  const provider = row.item.provider || DB_SOURCE_KEY;
  if (!opts.alt) {
    e.sourceRef = provider;
    e.verified = latestDate(evidence, row.item.itemID);
    if (row.cell.rationale) e.note = row.cell.rationale;
  } else if (provider !== DB_SOURCE_KEY) {
    e.sourceRef = provider; // credit a third-party alternative too
  }
  return e;
}

// For each provider with entries in the database: the date its data was last confirmed
// (client verification for PocketBIS's own picks; newest citation check for the others).
function noteProvider(used, row, verifiedDate) {
  const key = row.item.provider || DB_SOURCE_KEY;
  let d = key === DB_SOURCE_KEY ? verifiedDate : null;
  if (key !== DB_SOURCE_KEY) for (const c of row.item.citations || []) if (c.site !== 'client' && (!d || c.checked > d)) d = c.checked;
  d ||= verifiedDate;
  if (d && (!used[key] || d > used[key])) used[key] = d;
}

function buildDatabase(cells, evidence, today) {
  const entries = {};
  const used = {};
  let count = 0;
  for (const cell of cells) {
    if (cellStatus(cell) !== 'verified') continue;
    const pick = cell.items.find((r) => r.role === 'pick');
    const e = dbItem(pick, evidence, {});
    if (!e.verified) continue; // no date means no proof of when it was checked
    const altRows = cell.items.filter((r) => r.role !== 'pick' && r.result.status === 'verified');
    const alts = altRows.map((r) => dbItem(r, evidence, { alt: true }));
    if (alts.length) e.alternatives = alts;
    noteProvider(used, pick, e.verified);
    for (const r of altRows) if ((r.item.provider || DB_SOURCE_KEY) !== DB_SOURCE_KEY) noteProvider(used, r, latestDate(evidence, r.item.itemID));
    const t = (((entries[cell.class] ||= {})[cell.spec] ||= {})[cell.faction] ||= {});
    (t[cell.bracket.id] ||= {})[cell.slot] = e;
    count++;
  }
  return { entries, count, providers: used };
}

function header(title) {
  return `-- GENERATED by tools/pbis-data.js build. Do not edit by hand.\n-- ${title}\nlocal _, ns = ...\n\n`;
}

function renderFiles(root, db, queue, sources, dataVersion) {
  const files = {};
  const gearDb = {
    schemaVersion: 1,
    dataVersion,
    sources,
    entries: {},
  };
  files['Data/GearDatabase.lua'] = header('Gear database header: versions and the source record every entry cites.\n' +
    '-- Entries live in Data\\Gear\\<CLASS>.lua; only recommendations that passed every check in\n' +
    '-- Data\\Verify.lua on client facts are written. Validated by Data\\Schema.lua at load.') +
    'ns.GearDatabase = ' + toLua(gearDb) + '\n';
  for (const c of CLASS_ORDER) {
    files[`Data/Gear/${c}.lua`] = header(`Verified ${c} recommendations (sources and rationale: research/curated/).`) +
      `ns.GearDatabase.entries.${c} = ` + toLua(db.entries[c] || {}) + '\n';
  }
  files['Data/VerifyQueue.lua'] = header('Item IDs /pbis verify checks on the client, with where each one is recommended.') +
    'ns.VerifyQueue = {\n  generated = ' + luaString(queue.generated) + ',\n  items = ' + toLua(queue.items, '  ', { numericKeys: true }) +
    ',\n  -- Curated names with no item ID yet; /pbis resolve looks for them on the client.\n  wanted = ' + toLua(queue.wanted, '  ') + ',\n}\n';
  return files;
}

function buildQueue(rows, dataVersion) {
  const items = {};
  const wanted = {};
  for (const r of rows) {
    if (!r.item.itemID) { wanted[r.item.name] = true; continue; }
    const e = (items[r.item.itemID] ||= { name: r.item.name, uses: [] });
    const use = { class: r.class, spec: r.spec, faction: r.faction, bracket: r.bracket.id, slot: r.slot, role: r.role };
    if (r.item.source && r.item.source.faction) use.sourceFaction = r.item.source.faction;
    e.uses.push(use);
  }
  return { generated: dataVersion, items, wanted };
}

// ------------------------------------------------------------------ reports
function coverage(K, cells) {
  const byKey = new Map();
  for (const c of cells) {
    const facs = c.faction === 'Both' ? ['Alliance', 'Horde'] : [c.faction];
    for (const f of facs) byKey.set(`${c.class}.${c.spec}.${f}.${c.bracket.id}.${c.slot}`, cellStatus(c));
  }
  const blank = () => ({ verified: 0, failed: 0, pending: 0, 'needs-id': 0, none: 0, missing: 0 });
  const totals = blank();
  const perSpec = [];
  // The same counts along each dimension the project tracks: class, spec, faction, bracket, slot.
  const dims = { class: new Map(), spec: new Map(), faction: new Map(), bracket: new Map(), slot: new Map() };
  const bump = (dim, key, st) => { if (!dims[dim].has(key)) dims[dim].set(key, blank()); dims[dim].get(key)[st]++; };
  // Research gaps: for each class/spec/faction, the brackets with no research at all, and the
  // unresearched slots of brackets that were started.
  const gaps = [];
  for (const cls of K.classes) {
    for (const spec of cls.specs) {
      for (const f of K.factions) {
        const t = blank();
        const g = { class: cls.token, spec, faction: f, unresearchedBrackets: [], missingSlots: {} };
        for (const b of K.brackets) {
          const missing = [];
          for (const s of K.slots) {
            const st = byKey.get(`${cls.token}.${spec}.${f}.${b.id}.${s}`) || 'missing';
            t[st]++;
            bump('class', cls.token, st); bump('spec', `${cls.token}.${spec}`, st); bump('faction', f, st);
            bump('bracket', b.id, st); bump('slot', s, st);
            if (st === 'missing') missing.push(s);
          }
          if (missing.length === K.slots.length) g.unresearchedBrackets.push(b.id);
          else if (missing.length) g.missingSlots[b.id] = missing;
        }
        for (const k of Object.keys(t)) totals[k] += t[k];
        perSpec.push({ class: cls.token, spec, faction: f, ...t });
        gaps.push(g);
      }
    }
  }
  const total = Object.values(totals).reduce((a, b) => a + b, 0);
  const by = {};
  for (const [dim, m] of Object.entries(dims)) by[dim] = [...m].map(([key, t]) => ({ key, ...t, total: Object.values(t).reduce((a, b) => a + b, 0) }));
  return { totals, total, perSpec, by, gaps };
}

// Item verification, separate from recommendation verification: what the client says about
// each distinct curated item (pick, alternative or inspect), wherever it is recommended.
//   needs-id       no client item ID yet (/pbis verify all resolves the name)
//   not-observed   has an ID; no client has reported it yet
//   not-on-client  the client says the ID does not exist
//   not-loaded     exists, but item data never loaded
//   name-mismatch  the client's name differs from the curated name
//   observed       the client reported the item under the curated name
const ITEM_STATUSES = ['observed', 'name-mismatch', 'not-loaded', 'not-on-client', 'not-observed', 'needs-id'];
function itemVerification(rows, evidence) {
  const items = new Map();
  for (const r of rows) {
    const id = r.item.itemID || null;
    const key = id ? `id:${id}` : `name:${r.item.name}`;
    if (!items.has(key)) items.set(key, { itemID: id, name: r.item.name, uses: { pick: 0, alt: 0, inspect: 0 }, cells: [] });
    const e = items.get(key);
    const role = r.role === 'pick' ? 'pick' : r.role === 'inspect' ? 'inspect' : 'alt';
    e.uses[role]++;
    e.cells.push(`${r.class}.${r.spec}.${r.faction}.${r.bracket.id || r.bracket}.${r.slot}`);
  }
  const counts = Object.fromEntries(ITEM_STATUSES.map((s) => [s, 0]));
  const list = [];
  for (const e of items.values()) {
    const obs = e.itemID ? observationsFor(evidence, e.itemID) : [];
    const loaded = obs.filter((o) => o.loaded);
    if (!e.itemID) e.status = 'needs-id';
    else if (obs.length === 0) e.status = 'not-observed';
    else if (loaded.length === 0) e.status = obs.some((o) => o.exists === false) ? 'not-on-client' : 'not-loaded';
    else if (!loaded.some((o) => o.name === e.name)) e.status = 'name-mismatch';
    else e.status = 'observed';
    e.observers = obs.map((o) => `${o.observer.class}-${o.observer.faction}`).sort();
    const f = loaded[0];
    if (f) {
      e.client = { name: f.name, equipLoc: f.equipLoc, itemLevel: f.itemLevel, minLevel: f.minLevel, quality: f.quality, stats: f.stats || {} };
      // Forever has reported minLevel 0 with no "Requires Level" tooltip line; flag it so a
      // level pass on such an item is not mistaken for a confirmed requirement.
      const levelLine = (f.tooltip || []).some((l) => /level/i.test(l.text || '') && /\d/.test(l.text || ''));
      e.client.levelReported = !(f.minLevel === 0 && !levelLine);
    }
    if (!e.itemID && evidence.resolved && evidence.resolved[e.name]) e.resolvedIDs = evidence.resolved[e.name].itemIDs;
    counts[e.status]++;
    list.push(e);
  }
  list.sort((a, b) => ITEM_STATUSES.indexOf(a.status) - ITEM_STATUSES.indexOf(b.status) || a.name.localeCompare(b.name));
  return { counts, total: list.length, list };
}

function statText(stats) {
  return Object.entries(stats || {}).sort().map(([k, v]) => `${k.replace(/^ITEM_MOD_|_SHORT$|_NAME$/g, '').toLowerCase()} ${v}`).join(', ');
}

function renderReport(K, cov, cells, buildInfo) {
  const L = [];
  L.push('# PocketBIS data status', '');
  L.push(`Generated by \`tools/pbis-data.js build\` on ${buildInfo.today}. Data version \`${buildInfo.dataVersion}\`.`);
  L.push(`Client evidence: ${buildInfo.observationCount} observation(s) of ${buildInfo.itemCount} item(s).`, '');
  L.push('Status of every class/spec/faction/bracket/slot cell:', '');
  L.push('| status | cells | meaning |', '|---|---:|---|');
  const meaning = {
    verified: 'pick passed every check; written to the game database',
    failed: 'a check failed; not shown in game',
    pending: 'has an item ID; client or source checks not complete',
    'needs-id': 'curated pick without a client item ID yet',
    none: 'researched: nothing is recommended on purpose',
    missing: 'not researched yet',
  };
  for (const [k, v] of Object.entries(cov.totals)) L.push(`| ${k} | ${v} | ${meaning[k]} |`);
  L.push(`| **total** | **${cov.total}** | |`, '');

  // Two different questions: is the ITEM real on the client (item verification), and is the
  // RECOMMENDATION for a cell proven (every check, including source citations and set rules)?
  const iv = buildInfo.items;
  if (iv) {
    const q = buildInfo.queue || {};
    L.push('## Item verification (client facts, independent of any recommendation)', '');
    L.push(`${iv.total} distinct curated item(s). Queue: ${q.ids || 0} item ID(s) for \`/pbis verify\`, ${q.wanted || 0} name(s) without an ID for \`/pbis verify all\`.`, '');
    L.push('| item status | items | meaning |', '|---|---:|---|');
    const im = {
      observed: 'the client reported the item under the curated name',
      'name-mismatch': 'the client calls this ID something else',
      'not-loaded': 'exists on the client, item data never loaded',
      'not-on-client': 'the client says this ID does not exist',
      'not-observed': 'has an item ID, not reported by any client yet',
      'needs-id': 'no item ID yet; `/pbis verify all` resolves the name in game',
    };
    for (const s of ITEM_STATUSES) L.push(`| ${s} | ${iv.counts[s]} | ${im[s]} |`);
    L.push('');
    const seen = iv.list.filter((e) => e.client);
    if (seen.length) {
      L.push('| item ID | name | status | uses (pick/alt/inspect) | observers | slot | item level | req. level | client stats |', '|---:|---|---|---|---|---|---:|---:|---|');
      for (const e of seen) {
        const c = e.client;
        L.push(`| ${e.itemID} | ${e.name} | ${e.status} | ${e.uses.pick}/${e.uses.alt}/${e.uses.inspect} | ${e.observers.join(', ')} | ${c.equipLoc} | ${c.itemLevel} | ${c.levelReported ? c.minLevel : c.minLevel + ' (not shown in tooltip)'} | ${statText(c.stats)} |`);
      }
      L.push('');
      const unreported = seen.filter((e) => !e.client.levelReported).length;
      if (unreported) {
        L.push(`Note: ${unreported} observed item(s) report required level 0 with no "Requires Level" tooltip line. ` +
          'The level check passes them; confirm on Forever whether these items truly have no level requirement.', '');
      }
    }
    L.push('## Recommendation verification by dimension', '');
    L.push('A recommendation is verified only when its item passed every client check **and** its source is cited and the set rules hold.', '');
    const dimTitle = { class: 'Class', spec: 'Specialization', faction: 'Faction', bracket: 'Level bracket', slot: 'Equipment slot' };
    for (const [dim, title] of Object.entries(dimTitle)) {
      L.push(`### By ${title.toLowerCase()}`, '', `| ${title.toLowerCase()} | verified | failed | pending | needs-id | none | missing | researched |`, '|---|---:|---:|---:|---:|---:|---:|---:|');
      for (const r of cov.by[dim]) {
        const researched = r.total - r.missing;
        L.push(`| ${r.key} | ${r.verified} | ${r.failed} | ${r.pending} | ${r['needs-id']} | ${r.none} | ${r.missing} | ${researched} of ${r.total} (${(100 * researched / r.total).toFixed(1)}%) |`);
      }
      L.push('');
    }
  }
  const started = cov.perSpec.filter((p) => p.missing < K.brackets.length * K.slots.length);
  if (started.length) {
    L.push('## Specs with research', '', '| class | spec | faction | verified | failed | pending | needs-id | none | missing |', '|---|---|---|---:|---:|---:|---:|---:|---:|');
    for (const p of started) L.push(`| ${p.class} | ${p.spec} | ${p.faction} | ${p.verified} | ${p.failed} | ${p.pending} | ${p['needs-id']} | ${p.none} | ${p.missing} |`);
    L.push('');
  }
  const groups = new Map();
  for (const c of cells) {
    const k = `${c.class} ${c.spec}, ${c.faction}, levels ${c.bracket.id}`;
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k).push(c);
  }
  const research = [];
  for (const [title, list] of groups) {
    L.push(`## ${title}`, '', '| slot | status | pick | item ID | open checks |', '|---|---|---|---|---|');
    list.sort((a, b) => K.slots.indexOf(a.slot) - K.slots.indexOf(b.slot));
    for (const c of list) {
      const st = cellStatus(c);
      const pick = c.items.find((r) => r.role === 'pick');
      let open = pick ? pick.result.checks.filter((x) => x.result !== 'pass').map((x) => `${x.id}: ${x.detail}`).join('; ') : '';
      if (pick && !pick.item.itemID) {
        const r = (buildInfo.resolved || {})[pick.item.name];
        open = r ? `client IDs for this name: ${r.itemIDs.join(', ')} (run apply-ids or choose)` : 'item ID: run /pbis resolve in game';
      }
      L.push(`| ${c.slot} | ${st} | ${pick ? pick.item.name : '(none: ' + c.none + ')'} | ${pick && pick.item.itemID ? pick.item.itemID : '?'} | ${open.replace(/\|/g, '/')} |`);
      for (const r of c.items.filter((x) => x.role !== 'pick')) {
        const o = r.result.checks.filter((x) => x.result !== 'pass').map((x) => x.id).join(', ');
        L.push(`| ↳ ${r.role} | ${r.result.status} | ${r.item.name} | ${r.item.itemID || '?'} | ${o} |`);
      }
      for (const q of c.research) research.push(`- **${title}, ${c.slot}:** ${q}`);
    }
    L.push('');
  }
  if (research.length) L.push('## Open research questions', '', ...research, '');
  if (cov.gaps) {
    L.push('## Research gaps', '', 'Unfilled cells need original research (cited, permitted sites only) before anything can be verified. ' +
      'Nothing here is filled in automatically.', '');
    L.push('| class | spec | faction | brackets researched | unfilled slots in researched brackets | brackets with no research |', '|---|---|---|---:|---|---|');
    for (const g of cov.gaps) {
      const started = K.brackets.length - g.unresearchedBrackets.length;
      const partial = Object.entries(g.missingSlots).map(([b, s]) => `${b}: ${s.join(', ')}`).join('; ') || '-';
      const none = g.unresearchedBrackets.length === K.brackets.length ? 'all' : (g.unresearchedBrackets.join(', ') || '-');
      L.push(`| ${g.class} | ${g.spec} | ${g.faction} | ${started} of ${K.brackets.length} | ${partial} | ${none} |`);
    }
    L.push('');
  }
  return L.join('\n');
}

// ------------------------------------------------------------------ commands
function cmdIngest(root, file, today) {
  if (!file) throw new Error('usage: ingest <path to SavedVariables/PocketBIS.lua>');
  const engine = new LuaEngine(root, []);
  engine.setGlobal('__SV', fs.readFileSync(file, 'utf8'));
  const ev = engine.json(`
    local env = {}
    local chunk = assert(load(__SV, "=PocketBIS.lua", "t", env))
    chunk()
    local db = env.PocketBISDB
    return json(type(db) == "table" and type(db.evidence) == "table" and db.evidence or { runs = {} })`);
  const store = loadEvidence(root);
  let added = 0, runs = 0;
  for (const run of ev.runs || []) {
    if (!run || !run.observer || !run.items) continue;
    runs++;
    const o = run.observer;
    if (!o.class || !o.faction) continue;
    const key = `${o.class}-${o.faction}`;
    if (run.formats && Object.keys(run.formats).length) store.formats = run.formats;
    for (const [name, ids] of Object.entries(run.resolved || {})) {
      store.resolved ||= {};
      store.resolved[name] = { itemIDs: [...new Set(ids)].sort((a, b) => a - b), build: o.build || null, date: o.date || today };
    }
    for (const [id, facts] of Object.entries(run.items)) {
      if (!/^\d+$/.test(id)) continue;
      const slot = (store.observations[id] ||= {});
      const prev = slot[key];
      const date = o.date || today;
      if (prev && (prev.observer.date || prev.ingested) > date) continue;
      if (prev && prev.loaded && !facts.loaded) continue; // never replace real data with a failed load
      slot[key] = { ...facts, itemID: Number(id), observer: o, ingested: today };
      added++;
    }
  }
  fs.mkdirSync(path.dirname(evidencePath(root)), { recursive: true });
  fs.writeFileSync(evidencePath(root), JSON.stringify(store, null, 1) + '\n');
  console.log(`ingest: ${runs} run(s), ${added} observation(s) stored in ${path.relative(root, evidencePath(root))}`);
}

function cmdBuild(root, { check, today, reportOnly }) {
  const engine = engineFor(root);
  const K = loadConstants(engine);
  const sitesDoc = readJSON(path.join(root, 'research', 'sources.json'));
  const providers = sitesDoc.providers || {};
  const { rows, cells, inspect, errors } = loadCurated(root, K, sitesDoc.sites, providers);
  if (errors.length) {
    console.error('curated data has errors (nothing written):\n  ' + errors.join('\n  '));
    return 1;
  }
  const evidence = loadEvidence(root);
  const results = evaluateRows(engine, rows, evidence);
  rows.forEach((r, i) => { r.result = results[i]; });
  applySetRules(cells, evidence);

  const db = buildDatabase(cells, evidence, today);
  // Versions derive from the newest verification date, so rebuilding on another day changes nothing.
  let newest = null;
  for (const cls of Object.values(db.entries)) for (const sp of Object.values(cls)) for (const fa of Object.values(sp))
    for (const br of Object.values(fa)) for (const e of Object.values(br)) if (!newest || e.verified > newest) newest = e.verified;
  const dataVersion = db.count > 0 ? `${newest.replace(/-/g, '.')}-${db.count}` : '2026.11.19-empty';
  const sources = {};
  for (const [key, retrieved] of Object.entries(db.providers)) sources[key] = providerRecord(providers, key, retrieved);
  const fullDb = { schemaVersion: 1, dataVersion, sources, entries: db.entries };
  engine.setGlobal('__DB', toLua(fullDb, '', { pretty: false }));
  const [valid, schemaErrors] = engine.json(`
    local db = assert(load("return " .. __DB))()
    local ok, errs = ns.Schema.Validate(db)
    return json({ ok, errs })`);
  if (!valid) {
    console.error('generated database failed Data/Schema.lua validation (nothing written):\n  ' + schemaErrors.join('\n  '));
    return 1;
  }
  const cov = coverage(K, cells);
  const observationCount = Object.values(evidence.observations).reduce((a, o) => a + Object.keys(o).length, 0);
  const summary = `coverage: ${cov.totals.verified} verified, ${cov.totals.failed} failed, ${cov.totals.pending} pending, ` +
    `${cov.totals['needs-id']} need an item ID, ${cov.totals.none} intentionally empty, ${cov.totals.missing} not researched (of ${cov.total})`;
  if (reportOnly) { console.log(summary); return 0; }

  const queue = buildQueue([...rows, ...inspect], dataVersion);
  const queueSize = { ids: Object.keys(queue.items).length, wanted: Object.keys(queue.wanted).length };
  const items = itemVerification([...rows, ...inspect], evidence);
  const files = renderFiles(root, db, queue, sources, dataVersion);
  const report = renderReport(K, cov, cells, { today, dataVersion, observationCount, itemCount: Object.keys(evidence.observations).length,
    resolved: evidence.resolved, items, queue: queueSize });
  const status = {
    dataVersion, generated: today, totals: cov.totals, total: cov.total, perSpec: cov.perSpec,
    coverageBy: cov.by, researchGaps: cov.gaps, queue: queueSize,
    items: { counts: items.counts, total: items.total, list: items.list },
    cells: cells.map((c) => ({
      class: c.class, spec: c.spec, faction: c.faction, bracket: c.bracket.id, slot: c.slot, status: cellStatus(c),
      items: c.items.map((r) => ({ role: r.role, name: r.item.name, itemID: r.item.itemID || null, provider: r.item.provider || DB_SOURCE_KEY, status: r.result.status, checks: r.result.checks })),
    })),
  };
  const changed = [];
  for (const [rel, content] of Object.entries(files)) writeFileIfChanged(path.join(root, rel), content, changed, check);
  // Reports carry no date-dependent content in --check mode comparisons except the header line.
  writeFileIfChanged(path.join(root, 'research', 'reports', 'STATUS.md'), report + '\n', changed, check);
  writeFileIfChanged(path.join(root, 'research', 'reports', 'status.json'), JSON.stringify(status, null, 1) + '\n', changed, check);
  console.log(summary);
  console.log(`items: ${items.total} distinct curated item(s): ` + ITEM_STATUSES.map((s) => `${items.counts[s]} ${s}`).join(', '));
  console.log(`database: ${db.count} verified recommendation(s), data version ${dataVersion}; queue: ${queueSize.ids} item ID(s) + ${queueSize.wanted} name(s) to resolve`);
  if (check) {
    const stale = changed.filter((p) => !p.includes(path.join('research', 'reports')));
    if (stale.length) { console.error('out of date: ' + stale.map((p) => path.relative(root, p)).join(', ')); return 1; }
    console.log('check: generated game files are up to date');
  } else {
    console.log(changed.length ? 'wrote: ' + changed.map((p) => path.relative(root, p)).join(', ') : 'no changes');
  }
  return 0;
}

// Writes client-resolved item IDs into the curated files: only when the client matched the
// name to exactly one item ID. Ambiguous names are listed for a person to decide.
function cmdApplyIds(root) {
  const store = loadEvidence(root);
  const resolved = store.resolved || {};
  const sites = readJSON(path.join(root, 'research', 'sources.json')).sites;
  const dir = path.join(root, 'research', 'curated');
  const applied = [], ambiguous = [], notFound = [];
  for (const file of fs.readdirSync(dir).filter((f) => f.endsWith('.json')).sort()) {
    const p = path.join(dir, file);
    const doc = readJSON(p);
    let changed = false;
    const visit = (item, where) => {
      if (!item || item.itemID) return;
      const r = resolved[item.name];
      if (!r) { notFound.push(`${where}: ${item.name}`); return; }
      if (r.itemIDs.length !== 1) { ambiguous.push(`${where}: ${item.name} -> ${r.itemIDs.join(', ')}`); return; }
      item.itemID = r.itemIDs[0];
      (item.citations ||= []).push({ site: 'client', url: sites.client.url, checked: r.date, facts: [`item ID matched by exact name with /pbis resolve on client build ${r.build}`] });
      applied.push(`${where}: ${item.name} = ${item.itemID}`);
      changed = true;
    };
    for (const [bid, factions] of Object.entries(doc.brackets || {})) {
      for (const [fac, slots] of Object.entries(factions)) {
        for (const [slot, cell] of Object.entries(slots)) {
          const where = `${file} ${bid} ${fac} ${slot}`;
          visit(cell.pick, where);
          (cell.alternatives || []).forEach((a, i) => visit(a, `${where} alt${i + 1}`));
        }
      }
    }
    if (changed) fs.writeFileSync(p, JSON.stringify(doc, null, 2) + '\n');
  }
  console.log(`apply-ids: ${applied.length} applied, ${ambiguous.length} ambiguous (several client IDs), ${notFound.length} not resolved yet`);
  for (const l of applied) console.log('  set   ' + l);
  for (const l of ambiguous) console.log('  CHOOSE ' + l);
  return 0;
}

// ------------------------------------------------------------------ import
// RFC 4180 CSV: quoted fields, doubled quotes, commas and newlines inside quotes, BOM, CRLF.
function parseCSV(text) {
  text = text.replace(/^﻿/, '');
  const rows = [];
  let row = [], field = '', q = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (q) {
      if (ch === '"' && text[i + 1] === '"') { field += '"'; i++; }
      else if (ch === '"') q = false;
      else field += ch;
    } else if (ch === '"' && field === '') q = true;
    else if (ch === ',') { row.push(field); field = ''; }
    else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && text[i + 1] === '\n') i++;
      row.push(field); field = '';
      if (row.some((f) => f.trim() !== '')) rows.push(row);
      row = [];
    } else field += ch;
  }
  if (q) throw new Error('CSV: unterminated quoted field');
  row.push(field);
  if (row.some((f) => f.trim() !== '')) rows.push(row);
  if (!rows.length) return [];
  const head = rows[0].map((h) => h.trim());
  return rows.slice(1).map((r) => Object.fromEntries(head.map((h, i) => [h, (r[i] || '').trim()])));
}

function readImportRows(file) {
  const text = fs.readFileSync(file, 'utf8');
  if (/\.json$/i.test(file)) {
    const j = JSON.parse(text);
    const rows = Array.isArray(j) ? j : j.rows;
    if (!Array.isArray(rows)) throw new Error('JSON import must be an array of rows or { "rows": [...] }');
    return rows.map((r) => Object.fromEntries(Object.entries(r).map(([k, v]) => [k, v === null || v === undefined ? '' : String(v).trim()])));
  }
  return parseCSV(text);
}

const IMPORT_COLUMNS = new Set(['class', 'spec', 'faction', 'bracket', 'slot', 'role', 'name', 'itemID', 'sourceType',
  'instance', 'boss', 'zone', 'dropRate', 'questName', 'questID', 'sourceFaction', 'npc', 'npcID', 'cost',
  'profession', 'skill', 'recipeItemID', 'description', 'site', 'url', 'checked', 'facts', 'observed', 'notes', 'rationale', 'reason']);
const norm = (s) => String(s || '').toLowerCase().replace(/[^a-z0-9]/g, '');

// One import row -> { key: {class, spec, faction, bracket, slot}, role, item | reason, rationale }, or errors.
function importRow(raw, n, K, provider, providerKey) {
  const errs = [];
  const e = (m) => errs.push(`row ${n}: ${m}`);
  const r = {};
  for (const [k, v] of Object.entries(raw)) {
    const col = [...IMPORT_COLUMNS].find((c) => norm(c) === norm(k));
    if (!col) { e(`unknown column '${k}'`); continue; }
    r[col] = v;
  }
  const cls = K.classes.find((c) => norm(c.token) === norm(r.class));
  if (!cls) e(`unknown class '${r.class || ''}'`);
  const spec = cls && cls.specs.find((s) => s === norm(r.spec));
  if (cls && !spec) e(`unknown spec '${r.spec || ''}' for ${cls.token}`);
  const faction = { alliance: 'Alliance', horde: 'Horde', both: 'Both' }[norm(r.faction)];
  if (!faction) e(`faction must be Alliance, Horde or Both, not '${r.faction || ''}'`);
  const m = /^(\d+)(?:\s*-\s*(\d+))?$/.exec(r.bracket || '');
  const bracket = m && K.brackets.find((b) => b.min === Number(m[1]) && b.max === Number(m[2] || m[1]));
  if (!bracket) e(`unknown bracket '${r.bracket || ''}' (use ${K.brackets.map((b) => b.id).join(', ')})`);
  const slot = K.slots.find((s) => norm(s) === norm(r.slot) || norm(K.slotLabels[s]) === norm(r.slot));
  if (!slot) e(`unknown or untracked slot '${r.slot || ''}'`);
  const role = norm(r.role || 'pick');
  if (!['pick', 'alt', 'alternative', 'none'].includes(role)) e(`role must be pick, alt or none, not '${r.role}'`);
  const key = { class: cls && cls.token, spec, faction, bracket: bracket && bracket.id, slot };
  if (role === 'none') {
    if (!r.reason) e('role none needs a reason');
    return { errs, key, role, reason: r.reason, rationale: r.rationale };
  }
  if (!r.name) e('name required');
  let itemID = null;
  if (r.itemID) {
    if (/^\d+$/.test(r.itemID) && Number(r.itemID) > 0) itemID = Number(r.itemID);
    else e(`itemID must be a positive whole number or empty, not '${r.itemID}'`);
  }
  const item = { name: r.name, itemID };
  if (r.sourceType) {
    const def = K.sourceTypes[r.sourceType.toLowerCase()];
    if (!def) e(`sourceType must be one of ${Object.keys(K.sourceTypes).join(', ')}`);
    else {
      const src = { type: r.sourceType.toLowerCase() };
      const allowed = [...(def.required || []), ...(def.optional || [])];
      const fieldOf = (f) => (f === 'faction' ? 'sourceFaction' : f);
      for (const f of allowed) {
        const v = r[fieldOf(f)];
        if (!v) continue;
        if (['questID', 'npcID', 'skill', 'recipeItemID'].includes(f)) {
          if (!/^\d+$/.test(v)) { e(`${f} must be a whole number`); continue; }
          src[f] = Number(v);
        } else if (f === 'dropRate') {
          if (!Number.isFinite(Number(v))) { e('dropRate must be a number'); continue; }
          src[f] = Number(v);
        } else if (f === 'faction') {
          const fv = { alliance: 'Alliance', horde: 'Horde' }[norm(v)];
          if (!fv) { e('sourceFaction must be Alliance or Horde'); continue; }
          src[f] = fv;
        } else src[f] = v;
      }
      for (const f of def.required || []) if (!src[f]) e(`${fieldOf(f)} required for sourceType ${src.type}`);
      for (const c of IMPORT_COLUMNS) {
        const asField = c === 'sourceFaction' ? 'faction' : c;
        if (r[c] && ['instance', 'boss', 'zone', 'dropRate', 'questName', 'questID', 'sourceFaction', 'npc', 'npcID', 'cost', 'profession', 'skill', 'recipeItemID', 'description'].includes(c) && !allowed.includes(asField)) {
          e(`${c} does not apply to sourceType ${src.type}`);
        }
      }
      item.source = src;
    }
  }
  if (r.url || r.checked) {
    const site = r.site || provider.site;
    if (!site) e('site required (which site in research/sources.json the url belongs to)');
    const c = { site, url: r.url, checked: r.checked };
    if (r.facts) c.facts = r.facts.split(';').map((s) => s.trim()).filter(Boolean);
    item.citations = [c];
  }
  if (r.observed) item.observed = r.observed;
  if (r.notes) item.notes = r.notes;
  if (providerKey !== DB_SOURCE_KEY) item.provider = providerKey;
  return { errs, key, role: role === 'pick' ? 'pick' : 'alt', item, rationale: r.rationale };
}

function cmdImport(root, file, { provider: providerKey, replace, dryRun, today }) {
  if (!file || !providerKey) throw new Error('usage: import <file.csv|file.json> --provider <key> [--replace] [--dry-run]');
  const engine = engineFor(root);
  const K = loadConstants(engine);
  const sitesDoc = readJSON(path.join(root, 'research', 'sources.json'));
  const providers = sitesDoc.providers || {};
  const why = providerProblem(providers, providerKey);
  if (why) { console.error(`import refused: ${why}. Nothing was read or written.`); return 1; }
  const provider = providers[providerKey];
  const raw = readImportRows(file);

  const errors = [];
  const parsed = raw.map((r, i) => importRow(r, i + 2, K, provider, providerKey)); // row 1 is the header
  for (const p of parsed) errors.push(...p.errs);
  if (errors.length) { console.error('import rejected (nothing written):\n  ' + errors.join('\n  ')); return 1; }

  const docs = readCuratedDocs(root);
  const byFile = new Map(docs.map((d) => [d.file, d]));
  const touched = new Set();
  const log = { picks: 0, alternatives: 0, none: 0, ids: 0, citations: 0, unchanged: 0, conflicts: [] };
  const sameName = (a, b) => a && b && a.name === b.name;
  const mergeInto = (existing, item, where) => {
    if (item.itemID && existing.itemID && item.itemID !== existing.itemID) {
      log.conflicts.push(`${where}: ${item.name}: item ID ${item.itemID} here, ${existing.itemID} in the curated file (kept; check on the client)`);
      return false;
    }
    let changed = false;
    if (item.itemID && !existing.itemID) { existing.itemID = item.itemID; log.ids++; changed = true; }
    for (const c of item.citations || []) {
      existing.citations ||= [];
      if (!existing.citations.some((x) => x.url === c.url)) { existing.citations.push(c); log.citations++; changed = true; }
    }
    if (!existing.source && item.source) { existing.source = item.source; changed = true; }
    return changed;
  };

  for (const p of parsed) {
    const k = p.key;
    const fname = `${k.class}.${k.spec}.json`;
    let d = byFile.get(fname);
    if (!d) {
      if (!provider.method) { console.error(`import refused: provider '${providerKey}' needs a method in research/sources.json to start ${fname}`); return 1; }
      d = { file: fname, doc: { class: k.class, spec: k.spec, curator: provider.name, updated: today, method: provider.method, brackets: {} } };
      docs.push(d); byFile.set(fname, d);
    }
    if (d.error) { console.error(`import refused: ${fname}: ${d.error}`); return 1; }
    const slots = (((d.doc.brackets ||= {})[k.bracket] ||= {})[k.faction] ||= {});
    const cell = slots[k.slot];
    const where = `${k.class} ${k.spec} ${k.faction} ${k.bracket} ${k.slot}`;
    let changed = false;
    if (p.role === 'none') {
      if (!cell) { slots[k.slot] = { none: p.reason }; log.none++; changed = true; }
      else if (cell.none) log.unchanged++;
      else if (replace) { slots[k.slot] = { none: p.reason, research: cell.research }; log.none++; changed = true; log.conflicts.push(`${where}: replaced pick ${cell.pick.name} with "none" (--replace)`); }
      else log.conflicts.push(`${where}: file says nothing should be recommended, curated pick ${cell.pick.name} kept`);
    } else if (!cell) {
      if (p.role === 'pick') { slots[k.slot] = { pick: p.item }; log.picks++; }
      else { slots[k.slot] = { pick: p.item }; log.picks++; log.conflicts.push(`${where}: alternative ${p.item.name} became the pick (no pick yet)`); }
      changed = true;
    } else if (cell.none) {
      if (replace && p.role === 'pick') { slots[k.slot] = { pick: p.item, research: cell.research }; log.picks++; changed = true; log.conflicts.push(`${where}: replaced "none" with ${p.item.name} (--replace)`); }
      else log.conflicts.push(`${where}: curated file says nothing should be recommended (${cell.none}); ${p.item.name} not added`);
    } else {
      const all = [cell.pick, ...(cell.alternatives || [])];
      const existing = all.find((x) => sameName(x, p.item));
      if (existing) {
        changed = mergeInto(existing, p.item, where);
        if (!changed) log.unchanged++;
        if (p.role === 'pick' && existing !== cell.pick) {
          if (replace) {
            cell.alternatives = [cell.pick, ...cell.alternatives.filter((x) => x !== existing)];
            cell.pick = existing; changed = true;
            log.conflicts.push(`${where}: ${existing.name} promoted to pick (--replace)`);
          } else log.conflicts.push(`${where}: file picks ${existing.name}, the curated pick is ${cell.pick.name} (kept; use --replace to swap)`);
        }
      } else if (p.role === 'pick' && replace) {
        cell.alternatives = [cell.pick, ...(cell.alternatives || [])];
        cell.pick = p.item; log.picks++; changed = true;
        log.conflicts.push(`${where}: ${p.item.name} replaced ${cell.alternatives[0].name} as pick; the old pick is now an alternative (--replace)`);
      } else {
        (cell.alternatives ||= []).push(p.item); log.alternatives++; changed = true;
        if (p.role === 'pick') log.conflicts.push(`${where}: file picks ${p.item.name}, the curated pick is ${cell.pick.name} (kept; added as an alternative)`);
      }
    }
    const c = slots[k.slot];
    if (p.rationale && c && !c.rationale && !c.none) { c.rationale = p.rationale; changed = true; }
    if (changed) { touched.add(fname); d.doc.updated = today; }
  }

  // The merged data must pass the same checks as build before anything is written.
  const check = validateCurated(docs, K, sitesDoc.sites, providers);
  if (check.errors.length) { console.error('import rejected: merged data fails validation (nothing written):\n  ' + check.errors.join('\n  ')); return 1; }

  const summary = `import: ${raw.length} row(s) from ${path.basename(file)} as '${providerKey}': ${log.picks} pick(s), ${log.alternatives} alternative(s), ` +
    `${log.none} "none", ${log.ids} item ID(s) filled, ${log.citations} citation(s) added, ${log.unchanged} unchanged, ${log.conflicts.length} conflict(s)`;
  console.log(summary + (dryRun ? ' [dry run: nothing written]' : ''));
  for (const c of log.conflicts) console.log('  CONFLICT ' + c);
  if (dryRun) return 0;
  const dir = path.join(root, 'research', 'curated');
  for (const fname of touched) fs.writeFileSync(path.join(dir, fname), JSON.stringify(byFile.get(fname).doc, null, 2) + '\n');
  // Provenance: what was imported, by whom, and a hash of the file (not its contents).
  const logPath = path.join(root, 'research', 'imports', 'log.json');
  const entries = fs.existsSync(logPath) ? readJSON(logPath) : [];
  entries.push({
    date: today, provider: providerKey, file: path.basename(file),
    sha256: require('crypto').createHash('sha256').update(fs.readFileSync(file)).digest('hex'),
    rows: raw.length, picks: log.picks, alternatives: log.alternatives, none: log.none, ids: log.ids,
    citations: log.citations, conflicts: log.conflicts, files: [...touched].sort(),
  });
  fs.mkdirSync(path.dirname(logPath), { recursive: true });
  fs.writeFileSync(logPath, JSON.stringify(entries, null, 1) + '\n');
  console.log(touched.size ? `wrote: ${[...touched].sort().map((f) => 'research/curated/' + f).join(', ')}; next: node tools/pbis-data.js build` : 'no changes');
  return 0;
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const root = path.resolve(args.root || path.join(__dirname, '..'));
  const today = args.today || new Date().toISOString().slice(0, 10);
  if (!DATE_RE.test(today)) throw new Error('--today must be YYYY-MM-DD');
  const [cmd, arg] = args._;
  if (cmd === 'ingest') { cmdIngest(root, arg, today); return 0; }
  if (cmd === 'build') return cmdBuild(root, { check: args.check, today });
  if (cmd === 'report') return cmdBuild(root, { check: true, today, reportOnly: true });
  if (cmd === 'apply-ids') return cmdApplyIds(root);
  if (cmd === 'import') return cmdImport(root, arg, { provider: args.provider, replace: args.replace, dryRun: args.dryRun, today });
  console.error('usage: node tools/pbis-data.js import <file.csv|json> --provider <key> [--replace] [--dry-run] | ingest <SavedVariables/PocketBIS.lua> | apply-ids | build [--check] | report');
  return 2;
}

if (require.main === module) {
  try { process.exit(main()); } catch (e) { console.error(e.message); process.exit(1); }
}
module.exports = { toLua, LuaEngine, main };
