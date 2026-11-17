-- 机器画像：同一份配置经 git 在多台机器共用，机器差异集中在这里判定。
--
-- coding = 这台机器是否用来写代码 → 决定 LSP / DAP / 格式化 / 构建运行 /
-- 代码片段运行这类插件是否加载。补全（blink.cmp + LuaSnip + buffer/path/词典）
-- 与 coding 无关，任何机器都开。
--
-- 覆盖方式：环境变量 NVIM_CODING=0 关、NVIM_CODING=1 开；
-- 未设置时按 OS 判定（Windows 本机只做写作/阅读，不写代码）。

local M = {}

M.windows = vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1

local flag = os.getenv("NVIM_CODING")
if flag ~= nil and flag ~= "" then
    M.coding = not (flag == "0" or flag == "false" or flag == "off")
else
    M.coding = not M.windows
end

return M

