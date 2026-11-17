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

-- 让 nvim 内部跑的 git（lazy 装/更新插件）也走本机代理。
-- 只在 Windows 上试，且只有代理端口真的在监听才设环境变量，连不上就什么都不做。
-- 关：NVIM_PROXY=""　换地址：NVIM_PROXY=http://127.0.0.1:1080
function M.apply_git_proxy()
    if not M.windows then
        return
    end
    local spec = os.getenv("NVIM_PROXY")
    if spec == "" then
        return
    end
    local url = spec or "http://127.0.0.1:8890"
    local host, port = url:match("^%a+://([^:/]+):(%d+)")
    if not host then
        return
    end

    local tcp = vim.uv.new_tcp()
    local probed = false
    tcp:connect(host, tonumber(port), function(err)
        probed = err == nil
    end)
    -- 最多等 200ms；端口没开时不会拖慢启动多少
    vim.wait(200, function()
        return probed
    end)
    tcp:close()

    if probed then
        vim.env.HTTP_PROXY, vim.env.HTTPS_PROXY = url, url
        vim.env.http_proxy, vim.env.https_proxy = url, url
        -- 局域网直连不走代理：avante / llama.vim 这些 LAN 服务不能被代理掉
        vim.env.NO_PROXY = "127.0.0.1,localhost,192.168.0.0/16,10.0.0.0/8"
        vim.env.no_proxy = vim.env.NO_PROXY
    end
end

return M

