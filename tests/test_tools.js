// End-to-end test of tools/pbis-data.js in a temporary copy of the project, with synthetic
// items only (900300+ IDs, "Fixture" names). Usage: node test_tools.js
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const { LuaEngine } = require('../tools/pbis-data.js');

const repo = path.resolve(__dirname, '..');
const tool = path.join(repo, 'tools', 'pbis-data.js');
let passed = 0, failed = 0;
function test(name, fn) {
  try { fn(); passed++; console.log('PASS  test_tools.js: ' + name); } catch (e) { failed++; console.log('FAIL  test_tools.js: ' + name + '\n      ' + e.message); }
}
function assert(cond, msg) { if (!cond) throw new Error(msg); }

function makeRoot() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pbis-tools-'));
  const copy = (rel) => { fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true }); fs.copyFileSync(path.join(repo, rel), path.join(root, rel)); };
  for (const f of ['Core/Init.lua', 'Data/Constants.lua', 'Data/Schema.lua', 'Data/Recommend.lua', 'Data/Verify.lua', 'research/sources.json']) copy(f);
  fs.mkdirSync(path.join(root, 'research', 'curated'), { recursive: true });
  return root;
}
function run(root, ...args) {
  const r = spawnSync(process.execPath, [tool, ...args, '--root', root, '--today', '2026-11-22'], { encoding: 'utf8' });
  return { status: r.status, out: (r.stdout || '') + (r.stderr || '') };
}
const cite = [{ site: 'wowsrc', url: 'https://wowsrc.com/loot/fixture/', checked: '2026-11-20', facts: ['boss'] }];
const item = (name, itemID, extra = {}) => ({ name, itemID, source: { type: 'dungeon', instance: 'Fixture Keep', boss: 'Fixture Boss' }, citations: cite, ...extra });

function curated() {
  return {
    class: 'PRIEST', spec: 'shadow', curator: 'test', method: 'test fixture',
    brackets: {
      '31-35': {
        Horde: {
          Head: { pick: item('Fixture Cowl', 900301), alternatives: [item('Fixture Mail Coif', 900307)], rationale: 'fixture pick' },
          Chest: { pick: item('Fixture Boots Not Robe', 900302) },
          Legs: { pick: item('Fixture Leggings', null) },
          Feet: { pick: item('Fixture Twin', null) },
          MainHand: { pick: item('Fixture Greatstaff', 900305) },
          SecondaryHand: { pick: item('Fixture Orb', 900306) },
          Neck: { pick: item('Fixture Uncited', 900308, { citations: [] }) },
          Back: { none: 'fixture: nothing suitable' },
        },
      },
    },
    inspect: [{ itemID: 900309, name: 'Fixture Quest Ring', bracket: '31-35', faction: 'Horde' },
      { itemID: 900310, name: 'Fixture Curated Name', bracket: '31-35', faction: 'Horde' }],
  };
}

// SavedVariables as /pbis verify + /pbis resolve would leave them (one Horde priest run).
function facts(id, name, equipLoc, minLevel, extraLines = []) {
  const lines = [`{ text = "${name}", r = 1, g = 1, b = 1 }`, ...extraLines].join(', ');
  return `[${id}] = { itemID = ${id}, exists = true, loaded = true, name = "${name}", equipLoc = "${equipLoc}", minLevel = ${minLevel}, itemLevel = 34, quality = 3, tooltip = { ${lines} } },`;
}
const SV = `
PocketBISDB = {
  dbVersion = 1, settings = {}, characters = {},
  evidence = { runs = {
    {
      label = "resolve",
      observer = { class = "PRIEST", classLocal = "Priest", faction = "Horde", level = 33, build = "70959", date = "2026-11-21" },
      formats = { ITEM_MIN_LEVEL = "Requires Level %d", ITEM_CLASSES_ALLOWED = "Classes: %s" },
      resolved = { ["Fixture Leggings"] = { 900303 }, ["Fixture Twin"] = { 900304, 900314 } },
      items = {
        ${facts(900301, 'Fixture Cowl', 'INVTYPE_HEAD', 30)}
        ${facts(900302, 'Fixture Boots Not Robe', 'INVTYPE_FEET', 30)}
        ${facts(900303, 'Fixture Leggings', 'INVTYPE_LEGS', 31)}
        ${facts(900305, 'Fixture Greatstaff', 'INVTYPE_2HWEAPON', 30)}
        ${facts(900306, 'Fixture Orb', 'INVTYPE_HOLDABLE', 30)}
        ${facts(900307, 'Fixture Mail Coif', 'INVTYPE_HEAD', 30, ['{ text = "Mail", r = 1, g = 0.125, b = 0.125 }'])}
        ${facts(900308, 'Fixture Uncited', 'INVTYPE_NECK', 30)}
        ${facts(900310, 'Fixture Client Name', 'INVTYPE_WRIST', 30)}
      },
    },
  } },
}`;

function loadGenerated(root) {
  const files = ['Core/Init.lua', 'Data/Constants.lua', 'Data/GearDatabase.lua',
    ...['WARRIOR', 'PALADIN', 'HUNTER', 'ROGUE', 'PRIEST', 'SHAMAN', 'MAGE', 'WARLOCK', 'DRUID'].map((c) => `Data/Gear/${c}.lua`),
    'Data/VerifyQueue.lua', 'Data/Schema.lua', 'Data/Recommend.lua'];
  return new LuaEngine(root, files);
}

const root = makeRoot();
fs.writeFileSync(path.join(root, 'research', 'curated', 'PRIEST.shadow.json'), JSON.stringify(curated(), null, 2));
const svPath = path.join(root, 'PocketBIS.lua');
fs.writeFileSync(svPath, SV);

test('ingest stores observations per item and observer, and resolved names', () => {
  const r = run(root, 'ingest', svPath);
  assert(r.status === 0, r.out);
  const ev = JSON.parse(fs.readFileSync(path.join(root, 'research', 'evidence', 'forever.json'), 'utf8'));
  assert(ev.observations['900301']['PRIEST-Horde'].name === 'Fixture Cowl', 'observation stored');
  assert(ev.observations['900301']['PRIEST-Horde'].observer.date === '2026-11-21', 'observer kept');
  assert(ev.resolved['Fixture Twin'].itemIDs.length === 2, 'resolved names kept');
  assert(ev.formats.ITEM_MIN_LEVEL === 'Requires Level %d', 'formats kept');
});

test('apply-ids fills only names the client matched to exactly one ID', () => {
  const r = run(root, 'apply-ids');
  assert(r.status === 0, r.out);
  assert(/1 applied, 1 ambiguous/.test(r.out), r.out);
  assert(r.out.includes('CHOOSE') && r.out.includes('900304, 900314'), r.out);
  const doc = JSON.parse(fs.readFileSync(path.join(root, 'research', 'curated', 'PRIEST.shadow.json'), 'utf8'));
  const legs = doc.brackets['31-35'].Horde.Legs.pick;
  assert(legs.itemID === 900303, 'legs ID applied');
  assert(legs.citations.some((c) => c.site === 'client'), 'client citation added');
  assert(doc.brackets['31-35'].Horde.Feet.pick.itemID === null, 'ambiguous name left alone');
});

test('build writes only fully verified recommendations, and they validate in the addon', () => {
  const r = run(root, 'build');
  assert(r.status === 0, r.out);
  assert(r.out.includes('3 verified'), r.out);
  const engine = loadGenerated(root);
  const out = engine.json(`
    local db = ns.GearDatabase
    local ok, errs = ns.Schema.Validate(db)
    ns.Recommend.ActivateDatabase(db)
    local function st(slot) return ns.Recommend.Lookup(db, "PRIEST", "shadow", "Horde", "31-35", slot) end
    local head = st("Head")
    return json({ ok = ok, errs = errs, head = head.status, headID = head.rec and head.rec.itemID,
      headAlts = head.rec and head.rec.alternatives and #head.rec.alternatives or 0, legs = st("Legs").status,
      chest = st("Chest").status, off = st("SecondaryHand").status, main = st("MainHand").status, neck = st("Neck").status,
      feet = st("Feet").status, verified = head.rec and head.rec.verified, dataVersion = db.dataVersion,
      queue9 = ns.VerifyQueue.items[900309] ~= nil, wantedTwin = ns.VerifyQueue.wanted["Fixture Twin"] == true })`);
  assert(out.ok, 'schema: ' + JSON.stringify(out.errs));
  assert(out.head === 'ok' && out.headID === 900301, 'head verified: ' + JSON.stringify(out));
  assert(out.headAlts === 0, 'failed alternative (mail for a priest) is not written');
  assert(out.legs === 'ok', 'client-resolved legs verified');
  assert(out.chest === 'missing', 'wrong-slot pick is not written');
  assert(out.main === 'ok', 'two-hand main hand is verified: ' + out.main);
  assert(out.off === 'missing', 'off hand conflicting with a two-hand pick is not written');
  assert(out.neck === 'missing', 'uncited source is not written');
  assert(out.feet === 'missing', 'ambiguous name is not written');
  assert(out.verified === '2026-11-21', 'verified date is the client observation date, not the build date');
  assert(out.dataVersion === '2026.11.21-3', out.dataVersion);
  assert(out.queue9 && out.wantedTwin, 'queue has inspect IDs and wanted names');
});

test('report shows failure reasons and set conflicts', () => {
  const md = fs.readFileSync(path.join(root, 'research', 'reports', 'STATUS.md'), 'utf8');
  assert(md.includes('| Chest | failed |') && md.includes('INVTYPE_FEET cannot go in Chest'), 'slot failure explained');
  assert(md.includes('main-hand pick is a two-hand weapon'), 'set conflict explained');
  assert(md.includes('client IDs for this name: 900304, 900314'), 'ambiguity explained');
  const st = JSON.parse(fs.readFileSync(path.join(root, 'research', 'reports', 'status.json'), 'utf8'));
  assert(st.totals.verified === 3 && st.totals.none === 1, JSON.stringify(st.totals));
  assert(st.total === 11934, 'full matrix counted');
});

test('report separates item verification from recommendation verification', () => {
  const st = JSON.parse(fs.readFileSync(path.join(root, 'research', 'reports', 'status.json'), 'utf8'));
  const byName = Object.fromEntries(st.items.list.map((e) => [e.name, e]));
  assert(byName['Fixture Cowl'].status === 'observed' && byName['Fixture Cowl'].uses.pick === 1, 'pick item observed');
  assert(byName['Fixture Mail Coif'].status === 'observed', 'an item can be observed while its recommendation fails');
  assert(byName['Fixture Twin'].status === 'needs-id' && byName['Fixture Twin'].resolvedIDs.length === 2, 'ambiguous name still needs an ID');
  assert(byName['Fixture Quest Ring'].status === 'not-observed' && byName['Fixture Quest Ring'].uses.inspect === 1, 'inspect item not observed yet');
  assert(byName['Fixture Cowl'].client.equipLoc === 'INVTYPE_HEAD', 'client facts carried');
  assert(byName['Fixture Curated Name'].status === 'name-mismatch' && byName['Fixture Curated Name'].client.name === 'Fixture Client Name', 'client name differs');
  assert(st.queue.ids >= 1 && typeof st.queue.wanted === 'number', 'queue size reported');
  const md = fs.readFileSync(path.join(root, 'research', 'reports', 'STATUS.md'), 'utf8');
  assert(md.includes('## Item verification') && md.includes('## Recommendation verification by dimension'), 'both sections present');
});

test('coverage is reported by class, specialization, faction, bracket and slot', () => {
  const st = JSON.parse(fs.readFileSync(path.join(root, 'research', 'reports', 'status.json'), 'utf8'));
  const expect = { class: 9, spec: 27, faction: 2, bracket: 13, slot: 17 };
  for (const [dim, n] of Object.entries(expect)) {
    const rows = st.coverageBy[dim];
    assert(rows.length === n, `${dim}: ${rows.length} rows, expected ${n}`);
    const sum = rows.reduce((a, r) => a + r.total, 0);
    assert(sum === 11934, `${dim} totals add up to the full matrix (${sum})`);
    const verified = rows.reduce((a, r) => a + r.verified, 0);
    assert(verified === st.totals.verified, `${dim} verified counts agree`);
  }
  const head = st.coverageBy.slot.find((r) => r.key === 'Head');
  assert(head.verified === 1, 'head verified once (Priest shadow Horde 31-35)');
  const md = fs.readFileSync(path.join(root, 'research', 'reports', 'STATUS.md'), 'utf8');
  for (const t of ['### By class', '### By specialization', '### By faction', '### By level bracket', '### By equipment slot']) assert(md.includes(t), 'missing ' + t);
});

test('research gaps list unresearched brackets and unfilled slots, and invent nothing', () => {
  const st = JSON.parse(fs.readFileSync(path.join(root, 'research', 'reports', 'status.json'), 'utf8'));
  assert(st.researchGaps.length === 54, 'one row per class/spec/faction');
  const sh = st.researchGaps.find((g) => g.class === 'PRIEST' && g.spec === 'shadow' && g.faction === 'Horde');
  assert(sh.unresearchedBrackets.length === 12 && !sh.unresearchedBrackets.includes('31-35'), 'only 31-35 researched');
  assert(sh.missingSlots['31-35'].includes('Shoulder') && !sh.missingSlots['31-35'].includes('Head'), 'unfilled slots of the started bracket');
  const war = st.researchGaps.find((g) => g.class === 'WARRIOR' && g.spec === 'arms' && g.faction === 'Alliance');
  assert(war.unresearchedBrackets.length === 13, 'unstarted spec has every bracket open');
  const md = fs.readFileSync(path.join(root, 'research', 'reports', 'STATUS.md'), 'utf8');
  assert(md.includes('## Research gaps'), 'gaps section');
  assert(st.totals.missing + st.totals.verified + st.totals.failed + st.totals.pending + st.totals['needs-id'] + st.totals.none === 11934, 'gap totals consistent');
});

test('build --check passes when up to date and fails when curated data changed', () => {
  let r = run(root, 'build', '--check');
  assert(r.status === 0, r.out);
  const p = path.join(root, 'research', 'curated', 'PRIEST.shadow.json');
  const doc = JSON.parse(fs.readFileSync(p, 'utf8'));
  doc.brackets['31-35'].Horde.Head.rationale = 'changed';
  fs.writeFileSync(p, JSON.stringify(doc));
  r = run(root, 'build', '--check');
  assert(r.status === 1 && r.out.includes('out of date'), r.out);
  run(root, 'build');
});

test('citations of sites without permission are rejected and nothing is written', () => {
  const p = path.join(root, 'research', 'curated', 'PRIEST.shadow.json');
  const before = fs.readFileSync(path.join(root, 'Data', 'Gear', 'PRIEST.lua'), 'utf8');
  const doc = JSON.parse(fs.readFileSync(p, 'utf8'));
  doc.brackets['31-35'].Horde.Head.pick.citations.push({ site: 'timesaver', url: 'https://timesaver.gg/x', checked: '2026-11-20' });
  fs.writeFileSync(p, JSON.stringify(doc));
  const r = run(root, 'build');
  assert(r.status === 1 && r.out.includes("site 'timesaver' may not be cited"), r.out);
  assert(fs.readFileSync(path.join(root, 'Data', 'Gear', 'PRIEST.lua'), 'utf8') === before, 'game data untouched');
});

test('malformed curated data is rejected', () => {
  const p = path.join(root, 'research', 'curated', 'PRIEST.shadow.json');
  const doc = curated();
  doc.brackets['31-35'].Horde.Head.pick.itemID = 12.5;
  doc.brackets['31-35'].Horde.Wrist = { pick: item('X', 1), none: 'both' };
  doc.brackets['31-35'].Both = { Head: { pick: item('Dup', 2) } };
  doc.brackets['99-99'] = {};
  fs.writeFileSync(p, JSON.stringify(doc));
  const r = run(root, 'build');
  assert(r.status === 1, r.out);
  for (const m of ['itemID must be a positive integer', 'either a pick or a "none"', 'cell defined twice', 'unknown bracket']) assert(r.out.includes(m), 'missing error: ' + m + '\n' + r.out);
});

test('the real project data builds and is up to date', () => {
  const r = spawnSync(process.execPath, [tool, 'build', '--check'], { encoding: 'utf8' });
  assert(r.status === 0, r.stdout + r.stderr);
});

fs.rmSync(root, { recursive: true, force: true });

// ------------------------------------------------------------------ import (hybrid sources)
const iroot = makeRoot();
const ipath = (...p) => path.join(iroot, ...p);
const readCur = () => JSON.parse(fs.readFileSync(ipath('research', 'curated', 'PRIEST.shadow.json'), 'utf8'));
const setProviders = (fn) => {
  const p = ipath('research', 'sources.json');
  const doc = JSON.parse(fs.readFileSync(p, 'utf8'));
  fn(doc.providers);
  fs.writeFileSync(p, JSON.stringify(doc, null, 2));
};
setProviders((pv) => {
  pv.fixturecurator = { kind: 'contributor', name: 'Fixture Curator', license: 'CC BY 4.0 (fixture)', agreed: '2026-11-21', method: 'fixture method' };
});
fs.writeFileSync(ipath('research', 'curated', 'PRIEST.shadow.json'), JSON.stringify({
  class: 'PRIEST', spec: 'shadow', curator: 'test', method: 'test fixture',
  brackets: { '31-35': { Horde: { Head: { pick: item('Fixture Cowl', null), rationale: 'ours' }, Back: { none: 'fixture: nothing suitable' } } } },
}, null, 2));
const CSV_HEAD = 'class,spec,faction,bracket,slot,role,name,itemID,sourceType,instance,boss,questName,sourceFaction,site,url,checked,facts,rationale,reason\n';
const goodCSV = CSV_HEAD +
  'Priest,Shadow,horde,31-35,Head,pick,Fixture Hood,,dungeon,Fixture Keep,Fixture Boss,,,wowsrc,https://wowsrc.com/loot/fixture/,2026-11-21,boss,,\n' +
  'PRIEST,shadow,Horde,31-35,Ring 1,pick,"Fixture ""Quoted"", Band",,quest,,,Fixture Quest,Horde,wowforevertalents,https://wowforevertalents.com/q/1,2026-11-21,quest;reward,their reason,\n' +
  'PRIEST,shadow,Horde,31-35,Ring 1,alt,Fixture Spare Band,,,,,,,,,,,,\r\n' +
  'PRIEST,shadow,Horde,31-35,Off Hand,none,,,,,,,,,,,,,staff is two-hand\n' +
  'PRIEST,shadow,Horde,31-35,Back,pick,Fixture Cape,,,,,,,,,,,,\n';
const csvPath = ipath('fixture-import.csv');
fs.writeFileSync(csvPath, goodCSV);
const curatedBefore = fs.readFileSync(ipath('research', 'curated', 'PRIEST.shadow.json'), 'utf8');

test('import refuses a licensed provider without written permission, and writes nothing', () => {
  const r = run(iroot, 'import', csvPath, '--provider', 'timesaver');
  assert(r.status === 1 && r.out.includes('no written permission'), r.out);
  assert(fs.readFileSync(ipath('research', 'curated', 'PRIEST.shadow.json'), 'utf8') === curatedBefore, 'curated untouched');
  assert(!fs.existsSync(ipath('research', 'imports', 'log.json')), 'no import logged');
  const u = run(iroot, 'import', csvPath, '--provider', 'nobody');
  assert(u.status === 1 && u.out.includes("provider 'nobody' is not in"), u.out);
});

test('import rejects the whole file when any row is invalid, naming the rows', () => {
  const bad = CSV_HEAD +
    'PRIEST,shadow,Horde,31-35,Elbow,pick,X,,,,,,,,,,,,\n' +
    'PRIEST,shadow,Horde,31-35,Head,pick,Y,12a,,,,,,,,,,,\n' +
    'PRIEST,shadow,Horde,31-35,Neck,pick,Z,,quest,,Some Boss,,,,,,,,\n' +
    'PRIEST,shadow,Horde,31-35,Legs,pick,Fine Legs,,,,,,,,,,,,\n';
  const p = ipath('bad.csv');
  fs.writeFileSync(p, bad);
  const r = run(iroot, 'import', p, '--provider', 'fixturecurator');
  assert(r.status === 1, r.out);
  for (const m of ["row 2: unknown or untracked slot 'Elbow'", "row 3: itemID must be a positive whole number", 'row 4: questName required', 'row 4: boss does not apply to sourceType quest']) assert(r.out.includes(m), 'missing: ' + m + '\n' + r.out);
  assert(fs.readFileSync(ipath('research', 'curated', 'PRIEST.shadow.json'), 'utf8') === curatedBefore, 'curated untouched');
});

test('import --dry-run reports without writing', () => {
  const r = run(iroot, 'import', csvPath, '--provider', 'fixturecurator', '--dry-run');
  assert(r.status === 0 && r.out.includes('dry run'), r.out);
  assert(fs.readFileSync(ipath('research', 'curated', 'PRIEST.shadow.json'), 'utf8') === curatedBefore, 'curated untouched');
});

test('import merges without overwriting curated picks, records the provider, and verifies nothing', () => {
  const r = run(iroot, 'import', csvPath, '--provider', 'fixturecurator');
  assert(r.status === 0, r.out);
  assert(r.out.includes('file picks Fixture Hood, the curated pick is Fixture Cowl (kept; added as an alternative)'), r.out);
  assert(r.out.includes('curated file says nothing should be recommended'), 'none cell protected: ' + r.out);
  const h = readCur().brackets['31-35'].Horde;
  assert(h.Head.pick.name === 'Fixture Cowl' && h.Head.alternatives[0].name === 'Fixture Hood', 'existing pick kept');
  assert(h.Head.alternatives[0].provider === 'fixturecurator', 'provider recorded');
  assert(h.Finger0.pick.name === 'Fixture "Quoted", Band', 'CSV quoting: ' + h.Finger0.pick.name);
  assert(h.Finger0.pick.source.type === 'quest' && h.Finger0.pick.source.faction === 'Horde', 'quest source with faction');
  assert(h.Finger0.pick.citations[0].facts.length === 2 && h.Finger0.rationale === 'their reason', 'facts and rationale');
  assert(h.Finger0.alternatives[0].name === 'Fixture Spare Band', 'alternative via CRLF row');
  assert(h.SecondaryHand.none === 'staff is two-hand', 'none row');
  assert(h.Back.none && !h.Back.pick, 'none cell untouched');
  assert(!JSON.stringify(readCur()).includes('verified'), 'nothing marked verified');
  const log = JSON.parse(fs.readFileSync(ipath('research', 'imports', 'log.json'), 'utf8'));
  assert(log.length === 1 && /^[0-9a-f]{64}$/.test(log[0].sha256) && log[0].provider === 'fixturecurator', 'import logged with hash');
  const b = run(iroot, 'build');
  assert(b.status === 0 && b.out.includes('0 verified'), b.out);
  const q = loadGenerated(iroot).json('return json({ w = ns.VerifyQueue.wanted["Fixture Hood"] == true })');
  assert(q.w, 'imported names without IDs are queued for /pbis resolve');
  const again = run(iroot, 'import', csvPath, '--provider', 'fixturecurator');
  assert(again.out.includes('0 pick(s), 0 alternative(s)'), 'importing the same file twice adds nothing: ' + again.out);
});

test('import --replace swaps the pick and keeps the old one as an alternative', () => {
  const p = ipath('replace.csv');
  fs.writeFileSync(p, CSV_HEAD + 'PRIEST,shadow,Horde,31-35,Head,pick,Fixture Hood,,,,,,,,,,,,\n');
  const r = run(iroot, 'import', p, '--provider', 'fixturecurator', '--replace');
  assert(r.status === 0 && r.out.includes('promoted to pick'), r.out);
  const head = readCur().brackets['31-35'].Horde.Head;
  assert(head.pick.name === 'Fixture Hood' && head.alternatives[0].name === 'Fixture Cowl', JSON.stringify(head));
});

test('licensed import works only under a grant, is credited in game, and stops building when revoked', () => {
  setProviders((pv) => {
    pv.timesaver.grant = { date: '2026-11-22', from: 'Fixture Licensor', scope: 'fixture scope', redistribute: true, attribution: 'Data courtesy of Fixture.' };
  });
  const jp = ipath('licensed.json');
  fs.writeFileSync(jp, JSON.stringify({ rows: [{ class: 'PRIEST', spec: 'shadow', faction: 'Horde', bracket: '31-35', slot: 'Chest', name: 'Fixture Licensed Robe', itemID: 900401,
    sourceType: 'dungeon', instance: 'Fixture Keep', boss: 'Fixture Boss', url: 'https://timesaver.gg/fixture', checked: '2026-11-22' }] }));
  const r = run(iroot, 'import', jp, '--provider', 'timesaver');
  assert(r.status === 0, r.out);
  const chest = readCur().brackets['31-35'].Horde.Chest.pick;
  assert(chest.provider === 'timesaver' && chest.citations[0].site === 'timesaver', 'licensed citation recorded: ' + JSON.stringify(chest));
  const sv = ipath('lic.lua');
  fs.writeFileSync(sv, `PocketBISDB = { evidence = { runs = { { observer = { class = "PRIEST", classLocal = "Priest", faction = "Horde", level = 33, build = "70959", date = "2026-11-22" },
    formats = { ITEM_MIN_LEVEL = "Requires Level %d" }, items = { ${facts(900401, 'Fixture Licensed Robe', 'INVTYPE_ROBE', 31)} } } } } }`);
  assert(run(iroot, 'ingest', sv).status === 0, 'ingest');
  const b = run(iroot, 'build');
  assert(b.status === 0 && b.out.includes('1 verified'), b.out);
  const out = loadGenerated(iroot).json(`
    local db = ns.GearDatabase
    local ok, errs = ns.Schema.Validate(db)
    ns.Recommend.ActivateDatabase(db)
    local res = ns.Recommend.Lookup(db, "PRIEST", "shadow", "Horde", "31-35", "Chest")
    return json({ ok = ok, ref = res.rec and res.rec.sourceRef, name = res.sourceInfo and res.sourceInfo.name, lic = db.sources.timesaver and db.sources.timesaver.license, own = db.sources.pocketbis ~= nil })`);
  assert(out.ok && out.ref === 'timesaver' && out.name === 'TimeSaver', JSON.stringify(out));
  assert(out.lic.includes('written permission from Fixture Licensor') && out.lic.includes('Data courtesy of Fixture.'), out.lic);
  assert(!out.own, 'no source record for providers without entries');
  // The grant does not let PocketBIS's own picks cite the licensed site.
  const doc = readCur();
  doc.brackets['31-35'].Horde.Head.pick.citations = [{ site: 'timesaver', url: 'https://timesaver.gg/x', checked: '2026-11-22' }];
  fs.writeFileSync(ipath('research', 'curated', 'PRIEST.shadow.json'), JSON.stringify(doc, null, 2));
  const own = run(iroot, 'build');
  assert(own.status === 1 && own.out.includes("site 'timesaver' may not be cited"), own.out);
  delete doc.brackets['31-35'].Horde.Head.pick.citations;
  fs.writeFileSync(ipath('research', 'curated', 'PRIEST.shadow.json'), JSON.stringify(doc, null, 2));
  for (const [label, grant] of [['revoked', { revoked: '2026-11-23' }], ['redistribute', { redistribute: false }]]) {
    setProviders((pv) => { pv.timesaver.grant = { ...pv.timesaver.grant, revoked: undefined, redistribute: true, ...grant }; });
    const before = fs.readFileSync(ipath('Data', 'Gear', 'PRIEST.lua'), 'utf8');
    const x = run(iroot, 'build');
    assert(x.status === 1 && x.out.includes(label), label + ': ' + x.out);
    assert(fs.readFileSync(ipath('Data', 'Gear', 'PRIEST.lua'), 'utf8') === before, 'game data untouched');
  }
});

fs.rmSync(iroot, { recursive: true, force: true });
console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
