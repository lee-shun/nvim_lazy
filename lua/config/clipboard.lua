-- 剪切板策略（判定顺序见下）：
--   1) 外部 X/Wayland 工具“真的可用”（跑一次无害读取，timeout 2s 防卡）→ xclip / xsel / wl-clipboard
--   2) 在 tmux 里 → tmux 缓冲区（nvim 内置实现对 ≥3.2 用 load-buffer -w，会转发 OSC52 给外层终端）
--   3) 纯 ssh（无 tmux）→ OSC52 copy-only（不起外部进程，永远不会有 xclip 报错）
--   4) 都不行 → &clipboard 保持空，只用内部寄存器
-- ⚠️ 关键：第 4 步绝不能留 unnamed/unnamedplus。nvim 内置 provider 的判定是
--   `!empty($DISPLAY) && executable('xclip')`（runtime/autoload/provider/clipboard.vim），
--   只看 DISPLAY 非空、不测可达性。tmux 里 DISPLAY 常是失效的 ssh X11 转发值
--   （如 localhost:10.0），此时一旦启用 clipboard，yy 就会报
--   "clipboard: error invoking xclip: Error: Can't open display: ..."。
-- 可用环境变量覆盖：NVIM_CLIPBOARD=xclip|xsel|wl-clipboard(=wl-copy)|tmux|osc52|none

local M = {}

--- 最近一次 yank 的内容。OSC52 的 paste 桩要用它（见 setup 里的注释）
local last_yank = nil

local function clipboard_tool_ok(args)
    if vim.fn.executable(args[1]) == 0 then
        return false
    end
    local cmd = {}
    if vim.fn.executable("timeout") == 1 then
        cmd[1] = "timeout"
        cmd[2] = "2"
    end
    for i = 1, #args do
        cmd[#cmd + 1] = args[i]
    end
    local sys = vim.fn.system
    local ok = pcall(sys, cmd)
    return ok and vim.v.shell_error == 0
end

--- 判定当前该用哪个后端。返回工具名（也存进 M.tool 供 :Clipboard 查）
local function detect()
    -- 强制指定剪切板后端（跨机器/远程场景用），非法值按自动判定处理
    local clip_force = vim.env.NVIM_CLIPBOARD
    local force_alias = { ["wl-copy"] = "wl-clipboard" } -- 两种写法都收，避免静默回落自动判定
    local force_ok = {}
    for _, v in ipairs({ "xclip", "xsel", "wl-clipboard", "wl-copy", "tmux", "osc52", "none" }) do
        force_ok[v] = true
    end
    if not force_ok[clip_force or ""] then
        clip_force = nil
    end

    if clip_force then
        return force_alias[clip_force] or clip_force
    elseif clipboard_tool_ok({ "xclip", "-selection", "clipboard", "-o" }) then
        return "xclip"
    elseif clipboard_tool_ok({ "xsel", "--primary", "--output" }) then
        return "xsel"
    elseif clipboard_tool_ok({ "wl-paste" }) then
        return "wl-clipboard"
    elseif vim.env.TMUX and clipboard_tool_ok({ "tmux", "list-buffers" }) then
        return "tmux"
    elseif vim.env.TMUX or vim.env.SSH_TTY then
        -- 没有任何可用外部工具，但在 tmux/ssh 会话里：OSC52 送到“你正在操作的那台机器”
        return "osc52"
    end
    return "none"
end

--- OSC52 只用 copy，绝不 paste（远程 ssh 卡顿的根因就在这）
---
--- nvim 内置 osc52 的 paste（runtime/lua/vim/ui/clipboard/osc52.lua）会先发查询
--- `ESC]52;c;?ESC\` 然后 vim.wait(1000)，没回应就打印
--- "Waiting for OSC 52 response from the terminal. Press Ctrl-C to interrupt..."
--- 再等 9000ms —— 也就是每次读 `+`/`*` 都要冻结 ~10s。
--- 而主流终端里 OSC52 的“读”基本没人实现：
---   · Windows Terminal：只实现写入（copy），读被明确拒绝 microsoft/terminal#9479（2021 至今未实现）
---   · Tabby：只实现写入，且 >1KB 的 base64 还会丢（Eugeny/tabby#10925）
---   · conhost/conpty：OSC52 由 conhost 自己吞掉，根本不转发
--- 更麻烦的是触发点比想象的多：'clipboard' 含 unnamedplus 时 **连 `p` 都会调 paste**
--- （headless 实测：2yy→1 次 copy；2yy+p→copy+paste；:reg→+ 和 * 各两次；getreg('+')→paste）。
--- which-key / yanky 这类读寄存器的插件会把每次 yank 都变成 10s 冻结。
---
--- 所以 paste 一律不查询，直接回最近一次 yank 的内容。返回值必须是“行列表”，
--- 且正好等于 provider 缓存里的 lines，这样 clipboard.vim 会命中缓存并还原 regtype，
--- `p`/`P` 行为完全正常（neovim#28611 里验证过的做法）。
--- 从 Windows 粘进来请用终端原生粘贴 Ctrl+Shift+V（bracketed paste，nvim 认得）。
local function setup_osc52()
    local osc52 = require("vim.ui.clipboard.osc52")

    local function local_paste()
        if not last_yank then
            local text = vim.fn.getreg("0") -- 上次 yank 寄存器，不会回调 provider（实测安全）
            if text == "" then
                return {}
            end
            return vim.split(text, "\n", { plain = true })
        end
        return last_yank
    end

    vim.api.nvim_create_autocmd("TextYankPost", {
        desc = "记下最近一次 yank 内容，供 OSC52 copy-only 的 paste 桩使用",
        callback = function(ev)
            last_yank = ev.regcontents
        end,
    })

    vim.g.clipboard = {
        name = "OSC 52 (copy-only)",
        copy = {
            ["+"] = osc52.copy("+"),
            ["*"] = osc52.copy("*"),
        },
        paste = {
            ["+"] = local_paste,
            ["*"] = local_paste,
        },
        cache_enabled = 0,
    }
    vim.opt.clipboard:prepend("unnamedplus")
end

function M.setup()
    local tool = detect()
    M.tool = tool

    if tool == "xclip" then
        vim.g.clipboard = {
            name = "xclip",
            copy = {
                ["+"] = "xclip -selection clipboard",
                ["*"] = "xclip -selection primary",
            },
            paste = {
                ["+"] = "xclip -selection clipboard -o",
                ["*"] = "xclip -selection primary -o",
            },
            cache_enabled = 1,
        }
        vim.opt.clipboard:prepend("unnamedplus")
    elseif tool == "xsel" then
        vim.g.clipboard = {
            name = "xsel",
            copy = {
                ["+"] = "xsel --clipboard --input",
                ["*"] = "xsel --primary --input",
            },
            paste = {
                ["+"] = "xsel --clipboard --output",
                ["*"] = "xsel --primary --output",
            },
            cache_enabled = 1,
        }
        vim.opt.clipboard:prepend("unnamedplus")
    elseif tool == "wl-clipboard" then
        vim.g.clipboard = {
            name = "wl-clipboard",
            copy = {
                ["+"] = "wl-copy",
                ["*"] = "wl-copy --type text/plain",
            },
            paste = {
                ["+"] = "wl-paste",
                ["*"] = "wl-paste --type text/plain",
            },
            cache_enabled = 1,
        }
        vim.opt.clipboard:prepend("unnamedplus")
    elseif tool == "tmux" then
        -- 字符串形式：用 nvim 内置的 tmux 实现（copy: tmux load-buffer -w -；paste: tmux save-buffer -）
        -- 好处：paste 是本地命令，无 OSC52 查询延迟；copy 会顺带转发 OSC52 给外层终端
        vim.g.clipboard = "tmux"
        vim.opt.clipboard:prepend("unnamedplus")
    elseif tool == "osc52" then
        setup_osc52()
    else
        -- 没有可用的外部剪切板：&clipboard 必须留空。
        -- 留 unnamed/unnamedplus 会让内置 provider 自己挑工具（见上面注释），失效 DISPLAY 下必报错。
    end
end

vim.api.nvim_create_user_command("Clipboard", function()
    local provider = vim.fn["provider#clipboard#Executable"]()
    local lines = {
        "判定后端: " .. tostring(M.tool or "(未 setup)"),
        "provider: " .. (provider ~= "" and provider or "(无)"),
        "&clipboard: '" .. vim.o.clipboard .. "'",
        "$DISPLAY=" .. (vim.env.DISPLAY or ""),
        "$TMUX=" .. (vim.env.TMUX or ""),
        "$SSH_TTY=" .. (vim.env.SSH_TTY or ""),
        "$NVIM_CLIPBOARD=" .. (vim.env.NVIM_CLIPBOARD or ""),
    }
    if M.tool == "osc52" then
        lines[#lines + 1] = "OSC52 只 copy；从本地粘进来用终端 Ctrl+Shift+V"
    end
    vim.api.nvim_echo({ { table.concat(lines, "\n") } }, false, {})
end, { desc = "查看剪切板后端与判定结果" })

return M
