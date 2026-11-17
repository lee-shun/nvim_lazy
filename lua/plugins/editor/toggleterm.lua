-- toggleterm 两个机器相关/路径相关的点：
-- 1) Windows 上 nvim 默认 shell 是 cmd.exe，终端里要 PowerShell 就在 toggleterm 自己的
--    shell 配置上换（这个 pin 没有 term_cmd，只认 config.shell）；不动 vim.o.shell，
--    system() / :! 的行为保持原样。
-- 2) autochdir = true：F12 的终端是常驻的，neo-tree 的 bind_to_cwd/follow_current_file
--    改了 cwd 之后，旧终端会留在老路径上。开着它每次 open 都会 cd 到当前 cwd，
--    跟 neotree 看到的当前路径保持一致。
-- 见 lua/config/machine.lua。
local machine = require("config.machine")

return {
    "akinsho/toggleterm.nvim",
    keys = {
        { "<F12>", "<cmd>ToggleTerm<cr>", desc = "💻 Toggle Terminal" },
    },
    opts = {
        direction = "float",
        -- nil 时 toggleterm 回退到 vim.o.shell（Linux 行为不变）
        shell = machine.windows and "powershell.exe" or nil,
        autochdir = true,
    },
}
