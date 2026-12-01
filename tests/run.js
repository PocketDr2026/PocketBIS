// Runs the PocketBIS offline tests in a Lua VM (fengari, Lua 5.3; addon syntax is
// separately held to Lua 5.1 by static_check.js). Usage: node run.js [filter]
'use strict';
const fs = require('fs');
const path = require('path');
const { lua, lauxlib, lualib, to_luastring } = require('fengari');

const root = path.resolve(__dirname, '..');
const toc = fs.readFileSync(path.join(root, 'PocketBIS.toc'), 'utf8');
const tocFiles = toc.split(/\r?\n/).map((l) => l.trim()).filter((l) => l && !l.startsWith('#')).map((l) => l.replace(/\\/g, '/'));
const testFiles = fs.readdirSync(__dirname).filter((f) => /^test_.*\.lua$/.test(f)).sort();
const libFiles = ['lib/mock.lua', 'lib/harness.lua', 'fixtures/gear_fixture.lua'];

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

function setStringTable(name, entries) {
  lua.lua_newtable(L);
  for (const [k, v] of entries) {
    lua.lua_pushstring(L, to_luastring(v));
    lua.lua_setfield(L, -2, to_luastring(k));
  }
  lua.lua_setglobal(L, to_luastring(name));
}
function setList(name, list) {
  lua.lua_newtable(L);
  list.forEach((v, i) => { lua.lua_pushstring(L, to_luastring(v)); lua.lua_rawseti(L, -2, i + 1); });
  lua.lua_setglobal(L, to_luastring(name));
}

const files = [];
for (const f of tocFiles) files.push([f, fs.readFileSync(path.join(root, f), 'utf8')]);
for (const f of [...libFiles, ...testFiles]) files.push([f, fs.readFileSync(path.join(__dirname, f), 'utf8')]);
setStringTable('FILES', files);
setList('TOC_FILES', tocFiles);
setList('TEST_FILES', testFiles);
lua.lua_pushstring(L, to_luastring(process.argv[2] || ''));
lua.lua_setglobal(L, to_luastring('TEST_FILTER'));

const boot = `
  local function run(name)
    local chunk, err = load(FILES[name], "@" .. name, "t", _G)
    if not chunk then error(err) end
    return chunk()
  end
  run("lib/mock.lua")
  run("lib/harness.lua")
  run("fixtures/gear_fixture.lua")
  return Harness.RunAll()
`;
if (lauxlib.luaL_loadstring(L, to_luastring(boot)) !== lua.LUA_OK || lua.lua_pcall(L, 0, 1, 0) !== lua.LUA_OK) {
  console.error('harness error: ' + lua.lua_tojsstring(L, -1));
  process.exit(2);
}
const failed = lua.lua_tointeger(L, -1);
process.exit(failed > 0 ? 1 : 0);
