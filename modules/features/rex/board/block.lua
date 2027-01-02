-- The open tasks of every repo under `roots`, read from `tasks`. Shows, never changes.
-- The repo that holds the option `dir` comes first
local TASKS = "@tasks@"
local style = rex.tui.style
local bold, dim = style{ bold = true }, style{ dim = true }
local green, yellow = style{ fg = "green" }, style{ fg = "yellow" }

-- Per repo one line: folder, all tasks, ids that can start
local READ = [[
for root in "$@"; do for dir in "$root"/*/; do
  [ -d "$dir.tasks" ] && cd "$dir" || continue
  printf '%s\t%s\t%s\n' "${dir%/}" "$("$0" list --json --all | tr -d '\n\t')" "$("$0" list --json --ready | tr -d '\n\t')"
done; done]]

local function holds(repo_dir, dir) return (dir .. "/"):sub(1, #repo_dir + 1) == repo_dir .. "/" end
local function over(task) return task.status == "completed" or task.status == "scrapped" end

local function repo(line, rows)
  local dir, all, ready = line:match("^(.-)\t(.-)\t(.*)$")
  local ok, tasks = pcall(rex.json.decode, all or "")
  if not ok then
    rows[#rows + 1] = { repo = dir or line, title = "its tasks can't be read" }
    return
  end
  local by_id, starts, has_children = {}, {}, {}
  for _, task in ipairs(tasks) do
    by_id[task.id] = task
    if task.parent then has_children[task.parent] = true end
  end
  for _, task in ipairs(rex.json.decode(ready)) do starts[task.id] = true end
  local groups, order = {}, {}
  for _, task in ipairs(tasks) do
    local top, steps = task, 0
    while top.type ~= "milestone" and by_id[top.parent] and steps < 20 do top, steps = by_id[top.parent], steps + 1 end
    local key = top.type == "milestone" and top.id or ""
    if not groups[key] then
      groups[key] = { milestone = key ~= "" and top, done = 0, total = 0, waiting = 0, tasks = {} }
      order[#order + 1] = key
    end
    local group = groups[key]
    if not has_children[task.id] and task.type ~= "milestone" and task.type ~= "epic" and task.status ~= "scrapped" and task.status ~= "draft" then
      group.total = group.total + 1
      if over(task) then group.done = group.done + 1
      elseif task.status == "in-progress" then table.insert(group.tasks, 1, task)
      elseif starts[task.id] then group.tasks[#group.tasks + 1] = task
      else group.waiting = group.waiting + 1 end
    end
  end
  for _, key in ipairs(order) do
    local group = groups[key]
    local shown = group.total > group.done
    if group.milestone then shown = not over(group.milestone) and (shown or group.milestone.status ~= "draft") end
    if shown then
      local head = group.milestone or {}
      rows[#rows + 1] = {
        repo = dir, id = head.id, title = head.title or "other tasks", waiting = group.waiting,
        count = not group.milestone and tostring(group.total - group.done)
          or group.total == 0 and "no tasks yet" or group.done .. "/" .. group.total,
      }
      for _, task in ipairs(group.tasks) do
        rows[#rows + 1] = { dir = dir, id = task.id, title = task.title, runs = task.status == "in-progress" }
      end
    end
  end
end

local function load(self)
  local command = { "/bin/sh", "-c", READ, TASKS }
  for _, root in ipairs(rex.settings.roots) do command[#command + 1] = (root:gsub("^~", os.getenv("HOME"))) end
  local out, why = rex.exec(command, { timeout = 5 })
  local rows = {}
  if out then
    local here = (self.options or {}).dir or ""
    for _, first in ipairs{ true, false } do
      for line in out.stdout:gmatch("[^\n]+") do
        if holds(line:match("^[^\t]*"), here) == first then repo(line, rows) end
      end
    end
  end
  self.cache.problem = not out and tostring(why) or #rows == 0 and "No open tasks" or nil
  self.cache.rows = rows
  self:redraw()
end

-- A restored block is drawn without `create`, so both start the timer
local function start(self)
  if self.cache.started then return end
  self.cache.started = true
  self:after(0, load)
  self:every(5, load)
end

local function selected(self) return (self.cache.rows or {})[self.cache.at or 1] end
local function move(self, by)
  self.cache.at = math.max(1, math.min(#(self.cache.rows or {}), (self.cache.at or 1) + by))
end
local function open(self)
  local row = selected(self)
  if not row or not row.id then return end
  local out, why = rex.exec({ TASKS, "show", row.id }, { timeout = 5, cwd = row.dir or row.repo })
  self.cache.view = rex.tui.text_view{ text = out and out.stdout or tostring(why), wrap = true }
end
local function close(self) self.cache.view = nil end

-- The right column is as wide as its text, the left one gets the rest. A narrow pane, as on a phone, shows no ids
local function right(row, width)
  if row.repo then return (row.count or "") .. ((row.waiting or 0) > 0 and " +" .. row.waiting or "") end
  return width >= 60 and row.id or ""
end
local function left(row)
  if row.repo then return { bold(row.repo:match("[^/]+$")), "  ", row.title } end
  return { "  ", row.runs and yellow("▶ ") or green("○ "), row.title }
end

rex.block_type{
  name = "local.board.pane",
  title = "Tasks",
  description = "The open tasks of every repo",
  create = start,
  draw = function(self, frame)
    start(self)
    local body, foot = frame:cut_bottom(1)
    if self.cache.view then
      body:text_view(self.cache.view)
      foot:hints{ { key = "esc", label = "back" } }
      return
    end
    if not self.cache.rows or self.cache.problem then
      body:print(2, 1, dim(self.cache.problem or "Reading the tasks"))
      return
    end
    move(self, 0)
    local wide = 0
    for _, row in ipairs(self.cache.rows) do wide = math.max(wide, rex.text.width(right(row, body.width))) end
    self.cache.list = body:list{
      items = self.cache.rows, selected = self.cache.at, last = self.cache.list,
      columns = { { width = body.width - wide - 1 }, { width = wide, align = "right" } },
      row = function(row) return { left(row), dim(right(row, body.width)) } end,
    }
    foot:hints{ { key = "j/k", label = "move" }, { key = "enter", label = "show" } }
  end,
  key = function(self, event)
    local key = event.key
    if self.cache.view then
      if key == "esc" or key == "q" then close(self) else self.cache.view:key(event) end
    elseif key == "j" or key == "down" then move(self, 1)
    elseif key == "k" or key == "up" then move(self, -1)
    elseif key == "enter" then open(self) end
  end,
  on = {
    mouse = function(self, event)
      if event.kind == "wheel" then
        if self.cache.view then self.cache.view:scroll(event.dy or 0) else move(self, event.dy or 0) end
      elseif event.kind == "press" and not self.cache.view and self.cache.list then
        local at = self.cache.list:at(event.x, event.y)
        if at and at == self.cache.at then open(self) elseif at then self.cache.at = at end
      end
    end,
  },
}
