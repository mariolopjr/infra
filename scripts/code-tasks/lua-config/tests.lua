local config = dofile("config.lua")
local merge, dump, none = config.merge, config.dump, config.none
local ran, failed = 0, 0

local function test(name, body)
  ran = ran + 1
  local ok, err = pcall(body)
  if not ok then failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end

local function is(got, want)
  if got ~= want then error(("got:\n%s\nwanted:\n%s"):format(tostring(got), tostring(want)), 2) end
end

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then
    return (a == b and math.type(a) == math.type(b)) or (a ~= a and b ~= b)
  end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function error_of(v)
  local ok, err = pcall(dump, v)
  if ok then error("should have failed", 2) end
  return (tostring(err):gsub("^[^ ]+:%d+: ", ""))
end

test("merge", function()
  local base = { a = 1, list = { 1, 2, 3 }, deep = { x = { y = 1, z = 2 }, w = false } }
  local over = { a = none, list = { 9 }, deep = { x = { y = none, n = { none_here = none, k = 1 } }, w = true }, new = { gone = none } }
  local out = merge(base, over)
  assert(same(out, { list = { 9 }, deep = { x = { z = 2, n = { k = 1 } }, w = true }, new = {} }), dump(out))
  assert(same(base, { a = 1, list = { 1, 2, 3 }, deep = { x = { y = 1, z = 2 }, w = false } }), "base changed")
  assert(over.a == none and over.deep.x.y == none, "override changed")
  out.list[1] = 0; out.deep.x.z = 0
  assert(over.list[1] == 9 and base.deep.x.z == 2, "tables are shared")
end)

test("merge kinds", function()
  assert(same(merge({ a = { 1, 2 } }, { a = { x = 1 } }), { a = { x = 1 } }))
  assert(same(merge({ a = { x = 1 } }, { a = { 1, 2 } }), { a = { 1, 2 } }))
  assert(same(merge({ a = { x = 1 } }, { a = {} }), { a = { x = 1 } }))
  assert(same(merge({ a = 1 }, { a = { x = none } }), { a = {} }))
  assert(same(merge({ a = { x = 1 } }, { a = false }), { a = false }))
  local base = { keep = { 1, { 2 } } }
  local out = merge(base, {})
  out.keep[2][1] = 5
  is(base.keep[2][1], 2)
end)

test("dump plain", function()
  is(dump({}), "{}"); is(dump(nil), "nil"); is(dump(true), "true")
  is(dump(3), "3"); is(dump(3.0), "3.0"); is(dump(0.1), "0.1"); is(dump(1e100), "1e+100")
  is(dump(1 / 3), "0.3333333333333333"); is(dump(1 / 0), "1e999"); is(dump(-1 / 0), "-1e999"); is(dump(0 / 0), "(0/0)")
  is(dump('a"b\\\n\t\0011\r'), [["a\"b\\\n\t\0011\013"]])
  is(dump({ 1, "a", true, 2.5 }), '{ 1, "a", true, 2.5 }')
end)

test("dump layout", function()
  is(dump({ name = "x", ["end"] = 1, ["on save"] = { 1, 2 }, [10] = "ten", [2] = "two", [true] = 1, [false] = 0, sub = { { 1 }, {}, { k = {} } } }), [[
{
  [2] = "two",
  [10] = "ten",
  ["end"] = 1,
  name = "x",
  ["on save"] = { 1, 2 },
  sub = {
    { 1 },
    {},
    {
      k = {},
    },
  },
  [false] = 0,
  [true] = 1,
}]])
  is(dump({ 1, 2, x = 3 }), "{\n  [1] = 1,\n  [2] = 2,\n  x = 3,\n}")
end)

test("dump reads back", function()
  local values = { math.mininteger, math.maxinteger, 2 ^ 53, -0.1, 5e-324, 1.7976931348623157e308, "é\0009", "\r\n\127",
    { [1.5] = 1, [-1] = 2, a_1 = { [""] = {} }, ["1a"] = "goto", ["goto"] = 0 / 0 } }
  for i, v in ipairs(values) do
    local back = assert(load("return " .. dump(v)))()
    assert(same(v, back), "value " .. i .. ": " .. dump(v))
  end
end)

test("dump errors", function()
  local t = { keys = { list = { 1, {} } } }
  t.keys.list[2].parent = t.keys
  is(error_of(t), "cycle at keys.list[2].parent")
  is(error_of({ keys = { ["on save"] = print } }), 'cannot dump function at keys["on save"]')
  is(error_of(print), "cannot dump function at value")
  local shared = { 1 }
  is(dump({ a = shared, b = shared }), "{\n  a = { 1 },\n  b = { 1 },\n}")
end)

print(("%d of %d tests failed"):format(failed, ran))
if failed > 0 then os.exit(1) end
