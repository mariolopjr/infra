-- General keybinds

rex.bind("cmd+shift+t", "client.tab.rename")
rex.bind("cmd+r", "client.config.reload")
rex.bind("cmd+shift+r", "session.rename")

-- The open tasks of every repo, in a tab of their own

rex.plugin{ name = "board", module = "board.block", settings = { roots = { "~/Code" } } }
rex.action{
  name = "tasks",
  title = "Show Tasks",
  run = function()
    local _, err = rex.session.new_window{
      window_label = "Tasks",
      layout = rex.layout.block{ flavor = "local.board.pane" },
    }
    if err then error(err, 0) end
  end,
}
rex.bind("cmd+shift+b", "tasks")
