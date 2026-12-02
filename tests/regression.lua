-- 回归基准：wrap 光标落点 / tex_jump 跨文件跳转 / gf includeexpr / blink omni
-- 输出是「当前行为」的快照；重构后重跑再 diff，行为必须一字不差。
-- 用法：nvim --headless -c "luafile nvim_regression.lua" -c "qa!"

local tmp = vim.fn.stdpath("cache") .. "/nvim_regression"
vim.fn.delete(tmp, "rf")
vim.fn.mkdir(tmp .. "/chapters", "p")

local function w(path, lines)
    vim.fn.writefile(lines, tmp .. "/" .. path)
end

local out = {}
local function emit(s)
    out[#out + 1] = s
end

-- ============================================================ wrap ----
local function wrap_snapshot(name, setup, mode_keys, pattern)
    -- setup: function(bufnr) 放置文本并把光标/选区弄好
    vim.cmd("enew!")
    local buf = vim.api.nvim_get_current_buf()
    setup(buf)
    for _, k in ipairs(mode_keys) do
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(k, true, false, true), "nx", false)
    end
    require("util.wrap").wrap_selection(pattern)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local cur = vim.api.nvim_win_get_cursor(0)
    local line = lines[cur[1]] or ""
    local ch = vim.fn.strcharpart(line:sub(cur[2] + 1), 0, 1)
    emit(string.format("wrap %-16s mode=%-3s buffer=[%s] cursor={%d,%d} 光标下=[%s] 之后模式=%s",
        name, mode_keys[#mode_keys] or "n", table.concat(lines, " | "), cur[1], cur[2], ch, vim.fn.mode()))
end

local PAT = "\\boldsymbol"

wrap_snapshot("1 v 左→右", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "alpha beta gamma" })
    vim.fn.cursor(1, 7)
end, { "v3l" }, PAT)

wrap_snapshot("2 v 右→左", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "alpha beta gamma" })
    vim.fn.cursor(1, 10)
end, { "v3h" }, PAT)

wrap_snapshot("3 V 两行光标首行", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "alpha", "beta" })
    vim.fn.cursor(2, 3)
end, { "V", "k" }, PAT)

wrap_snapshot("4 C-v 块", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abcd", "wxyz" })
    vim.fn.cursor(1, 2)
end, { "<C-v>", "j", "l" }, PAT)

wrap_snapshot("5 n 单字符", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "alpha beta gamma" })
    vim.fn.cursor(1, 9)
end, {}, PAT)

wrap_snapshot("6 v 跨行", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "xay", "bb" })
    vim.fn.cursor(1, 2)
end, { "vj" }, PAT)

wrap_snapshot("7 v 多字节", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "状态 x = 重力 场" })
    vim.fn.cursor(1, 1)
    vim.fn.search("重")
end, { "vl" }, PAT)

wrap_snapshot("8 n 多字节", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "状态 x = 重力 场" })
    vim.fn.cursor(1, 1)
    vim.fn.search("重")
end, {}, PAT)

wrap_snapshot("9 v 块到行尾 C-v $", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "abc", "de", "fghi" })
    vim.fn.cursor(1, 2)
end, { "<C-v>", "j", "$" }, PAT)

wrap_snapshot("10 v 空行混选 V", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "", "three" })
    vim.fn.cursor(1, 1)
end, { "Vjj" }, PAT)

wrap_snapshot("11 v 单字符选区", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "hello world" })
    vim.fn.cursor(1, 7)
end, { "v" }, PAT)

wrap_snapshot("12 v 跨行含制表", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a\tbc", "d\te" })
    vim.fn.cursor(1, 1)
    vim.fn.search("bc")
    vim.fn.cursor(1, 3)
end, { "vj" }, PAT)

-- ======================================================= tex_jump ----
w("main.tex", {
    [[\documentclass{ctexart}]],
    [[\input{chapters/ch1.tex}]],
    [[\begin{document}]],
    [[see \ref{eq:x}, \ref{sec:a}, \cite{doe2020}, \foo and \begin{myenv}.]],
    [[\end{document}]],
})
w("chapters/ch1.tex", {
    [[\newcommand{\foo}{cross-file command}]],
    [[\newenvironment{myenv}{begin}{end}]],
    [[\begin{equation}\label{eq:x}]],
    [[E=mc^2]],
    [[\end{equation}]],
    [[\section{A}\label{sec:a}]],
})
w("chapters/ch2.tex", {
    [[\section{A again}\label{sec:a}]],
})
w("refs.bib", {
    [[@article{doe2020,]],
    [[  title = {A Title},]],
    [[}]],
})
w("same.tex", {
    [[\documentclass{ctexart}]],
    [[\begin{document}]],
    [[use \bar and \ref{eq:y} here]],
    [[\end{document}]],
    [[\newcommand{\bar}{defined later}]],
    [[\begin{equation}\label{eq:y}]],
})
w("cite2.tex", {
    [[\documentclass{ctexart}]],
    [[\begin{document}]],
    [[\bibitem{oldkey} 手写的 bibliography]],
    [[\cite{oldkey}]],
    [[\end{document}]],
})
w("nohit.tex", {
    [[\documentclass{ctexart}]],
    [[\begin{document}]],
    [[\ref{missing:key}]],
    [[\end{document}]],
})

local function jump_snapshot(name, file, lnum, pat, use_gd)
    vim.cmd("edit! " .. tmp .. "/" .. file)
    vim.cmd("doautocmd FileType tex")
    vim.fn.cursor(lnum, 1)
    local found = pat and vim.fn.search(pat, "c") or 0
    local t = require("util.tex_jump").debug_target()
    local before = string.format("%s:%d 词=%s 目标=%s/%s", file, vim.fn.line("."), vim.fn.expand("<cword>"),
        tostring(t.cmd), tostring(t.seg))
    local handled
    if use_gd then
        -- 走 lang/tex.lua 注册的 gd 映射（:normal 不带 ! 才会走用户映射）
        vim.cmd("normal gd")
        handled = "keymap"
    else
        handled = tostring(require("util.tex_jump").goto_definition())
    end
    local qf = vim.fn.getqflist({ size = 0 }).size
    emit(string.format("jump %-24s %-26s handled=%-6s -> %s:%d [%s] qf=%d",
        name, before, handled, vim.fn.expand("%:t"), vim.fn.line("."),
        vim.fn.strpart(vim.fn.getline("."), 0, 34), qf))
end

io.write("")
jump_snapshot("label key", "main.tex", 4, "eq:x")
jump_snapshot("label 光标在 ref 上", "main.tex", 4, "\\\\ref")
jump_snapshot("label 多个命中", "main.tex", 4, "ref{sec:a}")
jump_snapshot("bib key", "main.tex", 4, "doe2020")
jump_snapshot("命令", "main.tex", 4, "foo")
jump_snapshot("环境", "main.tex", 4, "myenv")
jump_snapshot("命令定义在后", "same.tex", 3, "bar")
jump_snapshot("label 在后", "same.tex", 3, "eq:y")
jump_snapshot("input 走 gf", "main.tex", 2, "chapters")
jump_snapshot("bibitem 手写", "cite2.tex", 3, "oldkey")
jump_snapshot("找不到目标", "nohit.tex", 3, "missing:key")
jump_snapshot("gd 映射端到端", "main.tex", 4, "eq:x", true)

-- ============================================================= gf ----
w("gf_main.tex", {
    [[\documentclass{ctexart}]],
    [[% \input{sub/a.tex}   注释掉的 include]],
    [[{a/b} 裸的组]],
    [[\begin{document}]],
    [[hi]],
    [[\end{document}]],
})
w("gf_normal.tex", {
    [[\documentclass{ctexart}]],
    [[\input{sub/a.tex}]],
    [[\begin{document}]],
    [[hi]],
    [[\end{document}]],
})
vim.fn.mkdir(tmp .. "/sub", "p")
w("sub/a.tex", { [[hello]] })

local function gf_snapshot(name, file, lnum, col)
    vim.cmd("edit! " .. tmp .. "/" .. file)
    vim.cmd("doautocmd FileType tex")
    vim.fn.cursor(lnum, col)
    local err = vim.api.nvim_buf_get_changed and "" or ""
    vim.cmd("silent! normal! gf")
    emit(string.format("gf   %-24s -> %s:%d includeexpr=%s", name, vim.fn.expand("%:t"), vim.fn.line("."),
        vim.bo.includeexpr))
end

gf_snapshot("注释掉的 input", "gf_main.tex", 2, 14)
gf_snapshot("裸的 {a/b}", "gf_main.tex", 3, 1)
gf_snapshot("正常 input", "gf_normal.tex", 2, 9)

-- ========================================================= blink ----
local function blink_snapshot()
    local ok, cfg = pcall(function()
        return require("blink.cmp.config")
    end)
    if not ok then
        emit("blink 无法加载 blink.cmp 配置: " .. tostring(cfg))
        return
    end
    local pf = cfg.sources.per_filetype.tex or {}
    local has_omni = false
    for _, v in ipairs(pf) do
        if v == "omni" then
            has_omni = true
        end
    end
    local prov = cfg.sources.providers.omni
    emit(string.format("blink per_filetype.tex 含 omni=%s provider=%s score=%s max=%s inherit=%s",
        tostring(has_omni), tostring(prov and prov.module), tostring(prov and prov.score_offset),
        tostring(prov and prov.max_items), tostring(pf.inherit_defaults)))

    vim.cmd("edit! " .. tmp .. "/blinkcase.tex")
    vim.cmd("doautocmd FileType tex")
    local src = require("blink.cmp.sources.complete_func").new("omni", {
        opts = { complete_func = function() return vim.bo.omnifunc end },
    })
    for _, linecase in ipairs({
        { [[\beg]], 5 },
        { [[\usepackage{amsm]], 16 },
        { [[\begin{doc]], 11 },
    }) do
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { linecase[1] })
        vim.fn.cursor(1, linecase[2])
        local got
        src:get_completions({ line = linecase[1], cursor = { 1, linecase[2] - 1 } }, function(resp)
            got = resp
        end)
        local items = got and got.items or {}
        local labels = {}
        for i = 1, math.min(3, #items) do
            labels[i] = items[i].label
        end
        emit(string.format("blink [%-18s] 候选=%d 例=%s", linecase[1], #items, table.concat(labels, ",")))
    end
end
blink_snapshot()

-- 结果写文件（避开 :cfirst 等 echo 往 stdout 里插字）
local outfile = vim.env.NVIM_REG_OUT or (vim.fn.stdpath("cache") .. "/nvim_regression_out.txt")
local fh = io.open(outfile, "w")
fh:write(table.concat(out, "\n"), "\n")
fh:close()
io.stdout:write("snapshot -> " .. outfile .. " (" .. #out .. " 条)\n")

-- 跟 tests/expected.txt 对账（文件里 `--` 开头的是注释，不参与比对）
local ok_read, raw = pcall(vim.fn.readfile, vim.fn.stdpath("config") .. "/tests/expected.txt")
if not ok_read then
	io.stdout:write("对账：没找到 tests/expected.txt（先拿快照生成一份）\n")
	return
end
local exp = {}
for _, l in ipairs(raw) do
	if not l:match("^%-%-") then
		exp[#exp + 1] = l
	end
end
local bad = 0
for i = 1, math.max(#exp, #out) do
	if exp[i] ~= out[i] then
		bad = bad + 1
		io.stdout:write("MISMATCH #" .. i .. "\n  期望: " .. tostring(exp[i]) .. "\n  现在: " .. tostring(out[i]) .. "\n")
	end
end
io.stdout:write(string.format("对账: %d/%d 一致 %s\n", #out - bad, #out, bad == 0 and "✅" or "❌"))
