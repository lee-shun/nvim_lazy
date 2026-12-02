-- LaTeX 跨文件 "go to definition"（没有语言服务器时用；gd 的接线见 lang/tex.lua）。
-- 目标三类：
--   1) \ref/\eqref/\autoref/\cref/\pageref/... 的 label   → 找 \label{key}
--   2) \cite 系的 bib key                                 → 找 .bib 条目 / \bibitem
--   3) 命令名与环境名（光标在 \foo 或 \begin{myenv} 上）   → 找 \newcommand/\def/\newenvironment
-- 搜索优先用 rg（本机 ripgrep 在 PATH）；没有 rg 时退回 vimtex 的工程解析
-- （vimtex#parser#tex 的 detailed 结果 = {file, line, text} 三元组）。

local M = {}

-- include 族：这类直接借用 gf（'includeexpr' 已在 lang/tex.lua 接管）
local INCLUDE_CMDS = {
	input = true,
	include = true,
	includeonly = true,
	subfile = true,
	subimport = true,
	import = true,
	InputIfFileExists = true,
}

---rg（Rust regex）的元字符转义。不能用 vim.pesc：它转义的 \% 在 rg 里是非法转义。
---@param s string
---@return string
local function re_esc(s)
	return (s:gsub("[%-%.^$|?%*+%(%)%[%]{}\\]", "\\%0"))
end

---紧接在 { 之前的命令名（允许中间有空格或 [选项]）
---@param s string
---@return string?
local function cmd_before(s)
	s = s:gsub("%s+$", "")
	s = s:gsub("%[%b[]%s*$", "") -- 尾部可能的 [选项]
	return s:match([=[\([a-zA-Z@]+)$]=])
end

---参数里的逗号列表（\ref{a,b}）取光标所在那段
---@param content string
---@param off number content 内的 0-based 偏移
---@return string
local function segment(content, off)
	local start = 1
	local i = 1
	while i <= #content do
		if content:byte(i) == 44 then -- ','
			if off < i - 1 then
				break
			end
			start = i + 1
		end
		i = i + 1
	end
	local seg = content:sub(start, (i > #content) and #content or (i - 1))
	return (seg:match("^%s*(.-)%s*$"))
end

---光标所在的 [a-zA-Z@] 词边界（0-based 半开 [a, b)）。
---不用 Vim 正则的 \%c：游标类原子在 match/matchstrpos 里不支持（E1273）。
---@param line string
---@param col number 0-based 光标列
---@return number, number
local function word_at(line, col)
	-- 光标正好在反斜杠上时，词从下一个字节起
	if line:sub(col + 1, col + 1) == "\\" then
		col = col + 1
	end
	local a, b = col, col
	while a > 0 and line:sub(a, a):match("[a-zA-Z@]") do
		a = a - 1
	end
	while b < #line and line:sub(b + 1, b + 1):match("[a-zA-Z@]") do
		b = b + 1
	end
	return a, b
end

---找出光标所属的 \cmd{...}：光标可以在参数里，也可以在命令名上（\ref{ 还没进去）。
---@return string? cmd, string? seg
local function enclosing_arg()
	local _, col = unpack(vim.api.nvim_win_get_cursor(0)) -- col: 0-based 字节列
	local line = vim.api.nvim_get_current_line()

	-- 1) 光标在参数里：before 里最后一个 {，且它的 } 在光标之后
	local before = line:sub(1, col)
	local open = before:match("^.*{")
	if open then
		local open_i = #open
		local close_i = line:find("}", open_i + 1, true)
		if close_i and col < close_i then
			local cmd = cmd_before(before:sub(1, open_i - 1))
			if cmd then
				return cmd, segment(line:sub(open_i + 1, close_i - 1), col - open_i)
			end
		end
	end

	-- 2) 光标在命令名上：往后看 \cmd 后面紧跟的不是 { 吗
	local a, b = word_at(line, col)
	local name = line:sub(a + 1, b)
	local rest = line:sub(b + 1)
	local gap = rest:match("^%s*") or ""
	if name:match("^[a-zA-Z@]+$") and rest:sub(#gap + 1, #gap + 1) == "{" then
		local open_i = b + 1 + #gap
		local close_i = line:find("}", open_i + 1, true)
		if close_i then
			return name, segment(line:sub(open_i + 1, close_i - 1), 0)
		end
	end

	return nil
end

---工程根（vimtex 没起来时退回当前文件所在目录）
---@return string
local function project_scope()
	local ok_root, root = pcall(function()
		return vim.b.vimtex.root
	end)
	return (ok_root and root) or vim.fn.expand("%:p:h")
end

---@param patterns string[] rg 的多个 -e 模式
---@param root string
---@return {filename:string,lnum:number,text:string}[]
local function search_with_rg(patterns, root)
	local args = { "rg", "-n", "--no-heading", "--color", "never", "-g", "*.tex", "-g", "*.bib" }
	for _, p in ipairs(patterns) do
		args[#args + 1] = "-e"
		args[#args + 1] = p
	end
	args[#args + 1] = root

	local ok, out = pcall(function()
		local res = vim.system(args, { text = true }):wait()
		return res.stdout or ""
	end)
	if not ok then
		return {}
	end

	local hits = {}
	for l in out:gmatch("[^\r\n]+") do
		local f, n, text = l:match("^(.-):(%d+):(.*)$")
		if f and n then
			hits[#hits + 1] = { filename = f, lnum = tonumber(n), text = text }
		end
	end
	return hits
end

---没有 rg 时的兜底：自己扫工程目录下的 .tex/.bib（不依赖 latexmk / fls）
---@param vim_patterns string[] Vim very-magic 模式
---@param root string
---@return {filename:string,lnum:number,text:string}[]
local function search_with_file_scan(vim_patterns, root)
	-- vim.fs.find 的 ** 不往下递归（实测 n=0），用 glob() 的 **
	-- （注：路径里含 glob 元字符时不可靠，rg 才是主路径）
	local ok, files = pcall(function()
		return vim.fn.glob(root .. "/**/*.tex", false, true)
	end)
	if not ok or type(files) ~= "table" then
		return {}
	end
	for _, f in ipairs(vim.fn.glob(root .. "/**/*.bib", false, true)) do
		files[#files + 1] = f
	end

	local hits = {}
	for _, file in ipairs(files) do
		local f = io.open(file, "r")
		if f then
			local n = 0
			for line in f:lines() do
				n = n + 1
				for _, p in ipairs(vim_patterns) do
					if vim.fn.match(line, p) ~= -1 then
						hits[#hits + 1] = { filename = file, lnum = n, text = line }
						break
					end
				end
			end
			f:close()
		end
	end
	return hits
end

---@param rg_patterns string[]
---@param vim_patterns string[]
---@return {filename:string,lnum:number,text:string}[]
local function search(rg_patterns, vim_patterns)
	local root = project_scope()
	local hits = search_with_rg(rg_patterns, root)
	if #hits == 0 then
		hits = search_with_file_scan(vim_patterns, root)
	end
	return hits
end

---命中结果放进 quickfix 并跳第一个；多个命中时把窗口留着
---@param hits {filename:string,lnum:number,text:string}[]
---@param what string
---@return boolean found
local function jump(hits, what)
	if #hits == 0 then
		vim.notify("没找到 " .. what .. " 的定义", vim.log.levels.INFO)
		return false
	end
	vim.cmd("normal! m'") -- <C-O> 能回来
	-- setqflist 的 list 与 what 不能同时给，标题分两次设
	vim.fn.setqflist(hits, "r")
	vim.fn.setqflist({}, "a", { title = "TeX: " .. what })
	vim.cmd.cfirst()
	if #hits == 1 then
		vim.cmd.cclose()
	end
	return true
end

local function key_of(seg)
	local s = (seg or ""):match("^%s*(.-)%s*$")
	if s ~= "" then
		return s
	end
	return vim.fn.expand("<cword>")
end

---按光标下的东西跨文件找定义。返回值 = 是否处理了（不等于是否找到）。
function M.goto_definition()
	local cmd, seg = enclosing_arg()

	if cmd and INCLUDE_CMDS[cmd] then
		vim.cmd("normal! gf")
		return true
	end

	-- \cite 族 → bib 条目 / \bibitem
	if cmd and cmd:match("cite") then
		local key = key_of(seg)
		local e = re_esc(key)
		local hits = search({
			"\\{\\s*" .. e .. "\\s*,",
			"\\\\bibitem(\\[[^]]*\\])?\\{" .. e .. "\\}",
		}, {
			"\\v\\{\\s*" .. vim.pesc(key) .. "\\s*,",
			[==[\v\\bibitem(\[[^]]*\])?\{]==] .. vim.pesc(key) .. [[\}]],
		})
		return jump(hits, "bib key " .. key)
	end

	-- \ref 族 / 光标直接在 \label{...} 上
	if cmd and (cmd:match("ref$") or cmd == "label") then
		local key = key_of(seg)
		local e = re_esc(key)
		local hits = search({
			"\\\\(new)?label\\s*\\{" .. e .. "\\}",
		}, {
			"\\v\\\\(new)?label\\s*\\{" .. vim.pesc(key) .. "\\}",
		})
		return jump(hits, "label " .. key)
	end

	-- 不在参数里：<cword> 含 ':' 之类 → 也先当 label key 试
	local word = vim.fn.expand("<cword>")
	if word == "" then
		return false
	end
	if word:match(":") then
		local e = re_esc(word)
		local hits = search({
			"\\\\(new)?label\\s*\\{" .. e .. "\\}",
			"\\{\\s*" .. e .. "\\s*,",
		}, {
			"\\v\\\\(new)?label\\s*\\{" .. vim.pesc(word) .. "\\}",
			"\\v\\{\\s*" .. vim.pesc(word) .. "\\s*,",
		})
		if jump(hits, "label/key " .. word) then
			return true
		end
	end

	-- 命令名 / 环境名 → 找定义
	local e = re_esc(word)
	local hits = search({
		"\\\\(re)?newcommand\\*?\\s*\\{?\\\\" .. e .. "\\b",
		"\\\\(re)?newenvironment\\*?\\s*\\{" .. e .. "\\b",
		"\\\\(re)?(def|let)\\s*\\\\" .. e .. "\\b",
		"\\\\DeclareMathOperator\\*?\\s*\\{\\\\" .. e,
		"\\\\DeclareDocumentCommand\\s*\\{?\\\\" .. e,
	}, {
		-- 词尾不用 \>：\v（very magic）下 \v...\> 实测不命中；\ze([^a-zA-Z]|$) 才对
		[==[\v\\(re)?newcommand\*?\{?\\]==] .. vim.pesc(word) .. [==[\ze([^a-zA-Z]|$)]==],
		[==[\v\\(re)?newenvironment\*?\{]==] .. vim.pesc(word) .. [==[\ze([^a-zA-Z]|$)]==],
		[==[\v\\(re)?(def|let)\s*\\]==] .. vim.pesc(word) .. [==[\ze([^a-zA-Z]|$)]==],
	})
	return jump(hits, "命令/环境 " .. word)
end

---调试用：看光标被判成什么目标（测试/排错）
function M.debug_target()
	local cmd, seg = enclosing_arg()
	return { cmd = cmd, seg = seg, cword = vim.fn.expand("<cword>") }
end

return M
