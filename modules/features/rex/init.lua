-- General keybinds

rex.bind("cmd+shift+t", "client.tab.rename")
rex.bind("cmd+r", "client.config.reload")
rex.bind("cmd+shift+r", "session.rename")

-- The open tasks of every repo, in a tab of their own. The one that this is pressed in comes first

rex.plugin{ name = "board", module = "board.block", settings = { roots = { "~/Code" } } }
rex.action{
  name = "tasks",
  title = "Show Tasks",
  run = function()
    local process = rex.block.call("com.superlogical.terminal", "process", {}) or {} -- nothing when it is no terminal
    local _, err = rex.session.new_window{
      window_label = "Tasks",
      layout = rex.layout.block{ flavor = "local.board.pane", options = { dir = (process.foreground or {}).cwd } },
    }
    if err then error(err, 0) end
  end,
}
rex.bind("cmd+shift+b", "tasks")
