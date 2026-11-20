-- 输入法自动切换：Normal / 命令行 → 英文，Insert → 恢复该 buffer 上次的输入法。
-- 只在 Windows 开（machine.windows）：Linux 那台的输入法方案另配，这里不加载。
--
-- 本机输入法是微信输入法。它是按 TSF 文本服务注册的（Get-WinUserLanguageList 里
-- 0804:{86598FB9-66A2-463E-B9C2-AEB906D477AD}），不是自己另挂一套钩子；
-- im-switch 在 Windows 上走 TIS 的 `ime on/off`，切的是“输入法开/关”而不是
-- 指定某个输入法，所以跟输入法品牌无关，也不需要 language id / TIP GUID。
local machine = require("config.machine")

return {
    "drop-stones/im-switch.nvim",
    enabled = machine.windows,
    event = { "InsertEnter", "CmdlineEnter" },
    -- lazy 不会自动执行插件自带的 build/init.lua，这里显式挂上：
    -- 安装/更新时下载 im-switch CLI（release v0.2.0）。下载用 vim.system 跑 curl，
    -- 吃 shell 层的 http(s)_proxy —— 配置里不绑代理（见 machine.lua 的约定）。
    build = function()
        require("im-switch.build").setup()
    end,
    opts = {
        -- restore：按 buffer 记输入法状态。写作场景里“这个 buffer 写中文、
        -- 那个写英文路径”互不干扰；fixed 是无脑切英文，不用。
        mode = "restore",
    },
}
