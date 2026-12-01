// Static review of PocketBIS. Usage: node static_check.js
// - TOC fields, load order, files on disk
// - Lua 5.1 syntax of every addon file (luaparse)
// - every global the addon reads or writes is known and allow-listed
// - forbidden / protected calls and references to other Pocket addons
// - when tests/reference/forever_ref.json exists (built by tools/build_reference.js):
//   every API, event, frame and template used is checked against Forever's
//   generated API docs (DOC), the function capture (CAP) and the UI source templates (SRC).
'use strict';
const fs = require('fs');
const path = require('path');
const luaparse = require('luaparse');

const root = path.resolve(__dirname, '..');
const problems = [];
const notes = [];
const problem = (m) => problems.push(m);

// ------------------------------------------------------------------ TOC
const toc = fs.readFileSync(path.join(root, 'PocketBIS.toc'), 'utf8');
const meta = {};
const tocFiles = [];
for (const raw of toc.split(/\r?\n/)) {
  const line = raw.trim();
  const m = line.match(/^##\s*([^:]+):\s*(.*)$/);
  if (m) meta[m[1].trim()] = m[2].trim();
  else if (line && !line.startsWith('#')) tocFiles.push(line.replace(/\\/g, '/'));
}
if (meta.Interface !== '16001') problem(`TOC Interface is ${meta.Interface}, expected 16001`);
if (meta.Title !== 'PocketBIS') problem('TOC Title must be PocketBIS');
if (!meta.Version) problem('TOC Version missing');
if (!meta.Notes) problem('TOC Notes missing');
if (meta.SavedVariables !== 'PocketBISDB') problem('TOC SavedVariables must be exactly PocketBISDB');
for (const k of Object.keys(meta)) if (/^(Dependencies|RequiredDeps|Dep\d*|OptionalDeps)$/i.test(k)) problem(`TOC declares a dependency (${k}); PocketBIS must be standalone`);
if (tocFiles[0] !== 'Core/Init.lua') problem('Core/Init.lua must load first');
if (tocFiles.slice(-2).join(',') !== 'Core/Events.lua,Core/Commands.lua') problem('Events.lua and Commands.lua must load last');
const seen = new Set();
for (const f of tocFiles) {
  if (seen.has(f)) problem(`TOC lists ${f} twice`);
  seen.add(f);
  if (!fs.existsSync(path.join(root, f))) problem(`TOC file missing on disk: ${f}`);
}
const versionInInit = (fs.readFileSync(path.join(root, 'Core/Init.lua'), 'utf8').match(/ns\.version\s*=\s*"([^"]+)"/) || [])[1];
if (versionInInit !== meta.Version) problem(`ns.version (${versionInInit}) differs from TOC Version (${meta.Version})`);

function walk(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const p = path.join(dir, e.name);
    return e.isDirectory() ? walk(p) : [p];
  });
}
const codeFiles = ['Core', 'Data', 'UI'].flatMap((d) => walk(path.join(root, d))).map((p) => path.relative(root, p).replace(/\\/g, '/'));
for (const f of codeFiles) if (!seen.has(f)) problem(`file in addon folders but not in TOC: ${f}`);

// ------------------------------------------------------------------ allow lists
const LUA_STD = new Set(['_G', 'pairs', 'ipairs', 'type', 'tostring', 'tonumber', 'select', 'pcall', 'error', 'next',
  'setmetatable', 'getmetatable', 'rawget', 'rawset', 'unpack', 'table', 'string', 'math', 'assert']);
// Client globals the addon may use, each with its evidence. Verified below when the reference exists.
const API = JSON.parse(fs.readFileSync(path.join(__dirname, 'api_usage.json'), 'utf8'));
const ADDON_GLOBALS_WRITTEN = new Set(['PocketBIS', 'PocketBISDB', 'SLASH_POCKETBIS1', 'SLASH_POCKETBIS2', 'SlashCmdList']);
const FORBIDDEN = {
  PickupInventoryItem: 'picks up items (protected interaction)', UseInventoryItem: 'protected', EquipItemByName: 'protected',
  AutoEquipCursorItem: 'moves items', CastSpellByName: 'protected', RunMacroText: 'protected', SetBinding: 'changes bindings',
  SetOverrideBinding: 'changes bindings', SecureHandlerWrapScript: 'secure code', RegisterStateDriver: 'secure code',
  print: 'use ns.Print (chat output only on command)', getglobal: 'legacy', setglobal: 'legacy', setfenv: 'unsafe',
  loadstring: 'unsafe', SendChatMessage: 'chat spam', hooksecurefunc: 'not needed; HookScript is used',
};
const OTHER_ADDONS = ['PocketGear', 'PocketBags', 'PocketProfessions', 'PocketGather', 'PocketMeter', 'PocketAuras', 'PocketFDT', 'PocketArmory'];

const usedGlobals = new Map(); // name -> files
const apiStrings = new Set();  // "C_Item.GetItemInfo" etc.
const events = new Set();
const templates = new Set();
const frameNames = new Set();

function note(map, key, file) {
  if (!map.has(key)) map.set(key, new Set());
  map.get(key).add(file);
}

function visit(node, fn) {
  if (!node || typeof node !== 'object') return;
  fn(node);
  for (const k of Object.keys(node)) {
    const v = node[k];
    if (Array.isArray(v)) v.forEach((c) => visit(c, fn));
    else if (v && typeof v === 'object' && v.type) visit(v, fn);
  }
}
const strVal = (n) => (n && n.type === 'StringLiteral' ? (n.value != null ? n.value : n.raw.slice(1, -1)) : null);

for (const f of tocFiles) {
  const src = fs.readFileSync(path.join(root, f), 'utf8');
  let ast;
  try {
    ast = luaparse.parse(src, { luaVersion: '5.1', scope: true, comments: false, locations: true });
  } catch (e) {
    problem(`${f}: Lua 5.1 syntax error: ${e.message}`);
    continue;
  }
  for (const other of OTHER_ADDONS) if (src.includes(other)) problem(`${f}: references another Pocket addon (${other})`);
  visit(ast, (n) => {
    if (n.type === 'Identifier' && n.isLocal === false) note(usedGlobals, n.name, f);
    // _G.Name / _G["Name"]
    if (n.type === 'MemberExpression' && n.base.type === 'Identifier' && n.base.name === '_G') note(usedGlobals, n.identifier.name, f);
    if (n.type === 'IndexExpression' && n.base.type === 'Identifier' && n.base.name === '_G' && strVal(n.index)) note(usedGlobals, strVal(n.index), f);
    if (n.type === 'CallExpression' || n.type === 'StringCallExpression') {
      const callee = n.base;
      const args = n.arguments || (n.argument ? [n.argument] : []);
      const name = callee.type === 'MemberExpression' ? callee.base.name + '.' + callee.identifier.name : callee.name;
      if (['ns.Call', 'ns.HasAPI', 'ns.Resolve'].includes(name) && strVal(args[0])) apiStrings.add(strVal(args[0]));
      if (name === 'register' && strVal(args[0])) events.add(strVal(args[0]));
      if (name === 'CreateFrame' && strVal(args[3])) templates.add(strVal(args[3]));
      if (name === 'CreateFrame' && args[0] && !strVal(args[0])) problem(`${f}: CreateFrame frame type must be a literal`);
      if (callee.type === 'MemberExpression' && callee.identifier.name === 'RegisterEvent') { /* via register() only */ }
    }
    if (n.type === 'TableKey' || n.type === 'TableKeyString') {
      const key = n.type === 'TableKeyString' ? n.key.name : strVal(n.key);
      if (key === 'frame' && strVal(n.value)) frameNames.add(strVal(n.value));
    }
  });
  // REQUIRED_APIS list in Commands.lua
  if (f === 'Core/Commands.lua') {
    for (const block of src.matchAll(/(?:REQUIRED|VERIFY)_APIS\s*=\s*\{([\s\S]*?)\}/g)) {
      for (const m of block[1].matchAll(/"([A-Za-z0-9_.]+)"/g)) apiStrings.add(m[1]);
    }
  }
  for (const [name, why] of Object.entries(FORBIDDEN)) {
    const re = new RegExp(`(^|[^A-Za-z0-9_.:"])${name}\\s*\\(`, 'm');
    const noComments = src.replace(/--.*$/gm, '');
    if (re.test(noComments) || noComments.includes(`"${name}"`)) problem(`${f}: uses ${name} (${why})`);
  }
}

for (const [name, files] of usedGlobals) {
  if (LUA_STD.has(name) || ADDON_GLOBALS_WRITTEN.has(name)) continue;
  if (API.globals[name]) continue;
  if (frameNames.has(name)) continue;
  problem(`unlisted global '${name}' used in ${[...files].join(', ')} (add it to api_usage.json with evidence)`);
}
for (const s of apiStrings) {
  if (!API.globals[s] && !API.namespaced[s]) problem(`API '${s}' called via ns.Call but not listed in api_usage.json`);
}

// ------------------------------------------------------------------ reference cross-check
const refPath = process.env.FOREVER_REF || path.join(__dirname, 'reference', 'forever_ref.json');
let verified = 0;
if (fs.existsSync(refPath)) {
  const ref = JSON.parse(fs.readFileSync(refPath, 'utf8'));
  const capF = new Set(ref.captureFunctions);
  const capFrames = new Set(Array.isArray(ref.captureFrames) ? ref.captureFrames : Object.keys(ref.captureFrames));
  const capNS = ref.captureNamespaces;
  const docF = new Set(ref.docFunctions);
  const docE = new Set(ref.docEvents);
  const tpl = new Set(ref.templates);
  const inCapNS = (p) => { const [a, b] = p.split('.'); return capNS[a] && (Array.isArray(capNS[a]) ? capNS[a].includes(b) : b in capNS[a]); };
  for (const [name, info] of Object.entries(API.globals)) {
    const kind = info.kind;
    let ok;
    if (kind === 'function') ok = capF.has(name) || docF.has(name);
    else if (kind === 'frame') ok = capFrames.has(name);
    else if (kind === 'namespace') ok = !!capNS[name];
    else ok = true; // tables/constants documented in api_usage.json evidence (e.g. SlashCmdList)
    if (!ok) problem(`reference: global ${name} (${kind}) not found in Forever capture/docs`);
    else verified++;
  }
  for (const name of Object.keys(API.namespaced)) {
    if (docF.has(name) || inCapNS(name)) verified++;
    else problem(`reference: ${name} not in Forever docs or capture`);
  }
  for (const e of events) { if (docE.has(e)) verified++; else problem(`reference: event ${e} not in Forever docs`); }
  for (const t of templates) { if (tpl.has(t)) verified++; else problem(`reference: template ${t} not in Forever UI source`); }
  for (const fr of frameNames) { if (capFrames.has(fr)) verified++; else notes.push(`frame ${fr} not in build-69893 capture (resolved at runtime; reported by /pbis status)`); }
  notes.push(`reference: UI source ${ref.uiVersion}, capture build ${ref.capture && ref.capture.build}; ${verified} names verified`);
} else {
  notes.push('reference not found: API names were checked against api_usage.json only (run tools/build_reference.js)');
}

const out = [];
out.push(`files: ${tocFiles.length}, globals: ${usedGlobals.size}, ns.Call APIs: ${apiStrings.size}, events: ${events.size}, templates: ${templates.size}, slot frames: ${frameNames.size}`);
notes.forEach((n) => out.push('note: ' + n));
problems.forEach((p) => out.push('PROBLEM: ' + p));
out.push(problems.length ? `STATIC CHECK FAILED (${problems.length})` : 'STATIC CHECK PASSED');
console.log(out.join('\n'));
fs.mkdirSync(path.join(__dirname, 'results'), { recursive: true });
fs.writeFileSync(path.join(__dirname, 'results', 'static_check.log'), out.join('\n') + '\n');
process.exit(problems.length ? 1 : 0);
