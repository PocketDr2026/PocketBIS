// Mutation check: each mutation breaks the addon on purpose; the test suite must fail.
// Files are restored after every mutation (also on error). Usage: node mutate.js
'use strict';
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const root = path.resolve(__dirname, '..');
const mutations = [
  ['Data/Schema.lua', 'return type(v) == "number" and v > 0', 'return type(v) == "number" and v >= 0', 'accept item ID 0'],
  ['Data/Recommend.lua', 'rec = dig(base, "Both", bracketID, slotKey)', 'rec = nil', 'drop Both-faction fallback'],
  ['Data/Recommend.lua', 'if not Recommend.valid then return { status = "invalid-db" } end', '', 'show unvalidated data'],
  ['UI/CharacterHook.lua', 'if ns.Call("IsAltKeyDown") then ns.UI.Select(key) end', 'ns.UI.Select(key)', 'pin on every click'],
  ['UI/CharacterHook.lua', 'if host:IsVisible() then onWindowShown() end', 'if host:IsShown() then onWindowShown() end', 'IsShown instead of IsVisible'],
  ['Data/Player.lua', 'if manual then', 'if false then', 'ignore manual spec'],
  ['Core/Init.lua', 'if isSecret(out[i]) then out[i] = nil end', '', 'pass secret values through'],
  ['Data/Constants.lua', '{ id = "56-59", min = 56, max = 59 },', '{ id = "56-59", min = 57, max = 59 },', 'bracket gap'],
  ['UI/Panel.lua', 'f.bis.sub:SetText(result.status == "missing" and', 'f.bis.sub:SetText(false and', 'hide the missing-data label'],
  ['Core/Events.lua', 'if ns.CharacterHook.waitingForCombat then ns.CharacterHook.TryInstall() end', '', 'never retry hooks after combat'],
  // M2 verification pipeline
  ['Data/Verify.lua', 'elseif minLevel > b.max then', 'elseif false then', 'accept items above the bracket level'],
  ['Data/Verify.lua', 'if f.name == candidate.name then', 'if true then', 'ignore a client name mismatch'],
  ['Data/Verify.lua', 'if c.result == "pending" then status = "pending" end', '', 'verify with checks still pending'],
  ['Data/Verify.lua', 'if line.kind ~= "level" and line.kind ~= "reputation" and line.kind ~= "races" then bad = line.text; break end', '', 'ignore unmet class requirements'],
  ['Data/Collector.lua', 'if ns.InCombat() then run.paused = "combat"; schedule(run, 1); return end', '', 'collect during combat'],
  // Verification run termination (the stuck "run in progress" fix)
  ['Data/Collector.lua', 'if run.collectTicks > Collector.MAX_COLLECT_TICKS then return "timeout" end', '', 'no overall collect budget'],
  ['Data/Collector.lua', 'if run.scanTicks > Collector.MAX_SCAN_TICKS then', 'if false then', 'no resolve scan budget'],
  ['Data/Collector.lua', 'if active ~= run or run.outcome then return end', 'if not active or active.outcome then return end\n  run = active', 'leftover timer drives the next run'],
  ['Data/Collector.lua', 'if not ns.Safe(Collector.Kind(run) .. " step", function() result = advance(run) end) then', 'if not pcall(function() result = advance(run) end) and error("step failed") then', 'unprotected step'],
  ['Data/Collector.lua', 'local collected, saved = finalize(run, "stopped", "stopped by the user", false)', 'run.stopped = true; local collected, saved = 0, false', 'stop waits for the timer chain'],
  ['Data/Collector.lua', 'p.stalled = p.idle ~= nil and p.idle > Collector.STALL_SECONDS', 'p.stalled = false', 'never detect a stalled run'],
  // Coverage expansion
  ['Data/Collector.lua', 'for _, id in ipairs(seedIDs or {}) do', 'for _, id in ipairs({}) do', 'verify all skips the queued IDs'],
  ['Data/Collector.lua', 'if not run.queued[id] then -- already queued', 'if true then -- already queued', 'verify all checks an item twice'],
  ['Data/Verify.lua', 'elseif minLevel == 0 and not req.minLevelText then', 'elseif false then', 'silently pass an unreported level'],
  ['tools/pbis-data.js', "else if (!loaded.some((o) => o.name === e.name)) e.status = 'name-mismatch';", '', 'item status ignores the client name'],
  ['tools/pbis-data.js', "bump('bracket', b.id, st); bump('slot', s, st);", "bump('bracket', b.id, st);", 'drop the slot dimension'],
  ['tools/pbis-data.js', "if (cellStatus(cell) !== 'verified') continue;", '', 'write unverified recommendations'],
  ['tools/pbis-data.js', "else if (site.use !== 'cite' && c.site !== grantedSite)", 'else if (false)', 'accept citations of forbidden sites'],
  ['tools/pbis-data.js', 'if (r.itemIDs.length !== 1)', 'if (false)', 'apply ambiguous client IDs'],
  // Hybrid import and licensing
  ['tools/pbis-data.js', "if (!g) return `provider '${key}' has no written permission", "if (false) return `provider '${key}' has no written permission", 'import a licensed provider without a grant'],
  ['tools/pbis-data.js', 'if (g.revoked) return', 'if (false) return', 'ignore a revoked grant'],
  ['tools/pbis-data.js', 'if (g.redistribute !== true) return', 'if (false) return', 'ship data without redistribution rights'],
  ['tools/pbis-data.js', "const grantedSite = !why && providers[providerKey].kind === 'licensed' ? providers[providerKey].site : null;", "const grantedSite = 'timesaver';", 'let any item cite a licensed site'],
  ['tools/pbis-data.js', "} else if (p.role === 'pick' && replace) {", "} else if (p.role === 'pick') {", 'import overwrites curated picks'],
  ['tools/pbis-data.js', "if (errors.length) { console.error('import rejected (nothing written)", "if (false) { console.error('import rejected (nothing written)", 'import invalid rows'],
  ['tools/pbis-data.js', 'e.sourceRef = provider;\n    e.verified', 'e.sourceRef = DB_SOURCE_KEY;\n    e.verified', 'drop provider credit'],
];
let survived = 0;
for (const [file, from, to, label] of mutations) {
  const p = path.join(root, file);
  const orig = fs.readFileSync(p, 'utf8');
  if (!orig.includes(from)) { console.log(`SKIP (pattern missing) ${label}`); survived++; continue; }
  try {
    fs.writeFileSync(p, orig.replace(from, to));
    const r = spawnSync(process.execPath, [path.join(__dirname, 'run.js')], { encoding: 'utf8' });
    const t = r.status === 0 ? spawnSync(process.execPath, [path.join(__dirname, 'test_tools.js')], { encoding: 'utf8' }) : r;
    if (r.status === 0 && t.status === 0) { survived++; console.log(`SURVIVED  ${label}`); } else console.log(`killed    ${label}`);
  } finally {
    fs.writeFileSync(p, orig);
  }
}
console.log(survived ? `${survived} mutation(s) survived` : `all ${mutations.length} mutations killed`);
process.exit(survived ? 1 : 0);
