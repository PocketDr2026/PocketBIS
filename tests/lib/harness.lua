-- Tiny test harness.
Harness = { tests = {} }

function test(name, fn)
  table.insert(Harness.tests, { name = Harness.currentFile .. ": " .. name, fn = fn })
end

local function fail(msg, level) error(msg, (level or 1) + 2) end

function ok(v, msg) if not v then fail("expected truthy: " .. (msg or "")) end end
function no(v, msg) if v then fail("expected falsy: " .. (msg or "") .. " (got " .. tostring(v) .. ")") end end
function eq(a, b, msg)
  if a ~= b then fail(string.format("expected %s, got %s %s", tostring(b), tostring(a), msg or "")) end
end
function contains(s, sub, msg)
  if type(s) ~= "string" or not s:find(sub, 1, true) then
    fail(string.format("expected %q to contain %q %s", tostring(s), sub, msg or ""))
  end
end
function anyContains(list, sub, msg)
  for _, s in ipairs(list) do if type(s) == "string" and s:find(sub, 1, true) then return end end
  fail(string.format("no entry contains %q (%d entries) %s", sub, #list, msg or ""))
end
function throws(fn, msg) if pcall(fn) then fail("expected an error " .. (msg or "")) end end

function Harness.RunAll()
  for _, file in ipairs(TEST_FILES) do
    Harness.currentFile = file
    local chunk, err = load(FILES[file], "@" .. file, "t", _G)
    if not chunk then error(err) end
    chunk()
  end
  local passed, failed = 0, 0
  for _, t in ipairs(Harness.tests) do
    if TEST_FILTER == "" or t.name:find(TEST_FILTER, 1, true) then
      local good, err = pcall(t.fn)
      if good then
        passed = passed + 1
        print("PASS  " .. t.name)
      else
        failed = failed + 1
        print("FAIL  " .. t.name .. "\n      " .. tostring(err))
      end
    end
  end
  print(string.format("\n%d passed, %d failed", passed, failed))
  return failed
end
