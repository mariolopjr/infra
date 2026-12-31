local M = {}

-- Put this in an override to remove a key.
M.none = setmetatable({}, { __tostring = function() return "none" end })

-- A list is a table with entries 1 to n and nothing else. An empty table is a map.

-- Returns `base` with `override` laid over it. Maps merge at every depth. Anything else, lists included,
-- is replaced. A key set to `none` is removed, and `none` never shows up in the result, at any depth.
-- Neither argument is changed, and the result shares no tables with them.
function M.merge(base, override)
end

-- Returns Lua source for a value, such that load("return " .. dump(v))() gives back an equal value.
--   Lists of plain values fit on one line: { 1, "a", true }
--   Other tables take one entry per line, two spaces of indent per level, a comma after every entry.
--   Empty table: {}
--   Keys: list entries have none; names are bare (unless they are Lua keywords), others in brackets.
--   Order: number keys ascending, then strings by byte order, then false, then true.
--   Strings: double quotes. Newline is \n, tab \t, quote \", backslash \\, other control bytes \ddd (3 digits).
--   Integers stay integers and floats stay floats, with the fewest digits (from 15 up) that read back the same.
--   Infinity is 1e999 or -1e999, and not-a-number is (0/0).
-- A table inside itself, or a function, userdata or thread, is an error whose message has the path to it,
-- like: cycle at keys.list[2].parent
--       cannot dump function at keys["on save"]
-- The top value itself is called "value": cannot dump function at value
function M.dump(value)
end

return M
