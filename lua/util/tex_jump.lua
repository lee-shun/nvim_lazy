-- LaTeX 跨文件 "go to definition"（没有语言服务器时用；键位接线见 lang/tex.lua 的 gd）。
-- 三类目标：\ref 系的 label → \label{key}；\cite 系的 bib key → .bib 条目/\bibitem；
-- 命令与环境名 → \newcommand/\def/\newenvironment…。\input 族交给 gf。
-- 匹配只用「字面串 + 词尾检查」，不用正则（Vim 正则和 rg 正则转义规则不同，一套字面串更好维护）；
-- rg 只用来列工程里的文件（顺带尊重 .gitignore），没 rg 就 glob 递归。

local M = {}

local INCLUDE_CMDS = { -- 这类跳的是文件，交给 gf
	input = true, include = true, includeonly = true, subfile = true,
	subimport = true, import = true, InputIfFileExists = true,
}

-- 定义命令：命令名形式（前面带 \）与环境名形式（写在 {…} 里）
local DEF_CMD_HEADS = {
	[[\newcommand]], [[\renewcommand]], [[\DeclareMathOperator]], [[\DeclareDocumentCommand]],
	[[\def]], [[\let]], [[\gdef]], [[\edef]],
}
local DEF_ENV_HEADS = { [[\newenvironment]], [[\renewenvironment]] }

local WHAT = { label = "label ", bib = "bib key ", def = "命令/环境 " }

-- ---------------------------------------------------------------------------
-- 工程范围
-- ---------------------------------------------------------------------------

---工程根（vimtex 没起来时退回当前文件所在目录）
---@return string
function M.project_root()
	local ok, root = pcall(function()
		return vim.b.vimtex.root
	end)
	return (ok and root) or vim.fn.expand("%:p:h")
end

---工程里的 .tex/.bib（排序 → 命中顺序稳定，有 rg / 没 rg 都一样）
---@param root string
---@return string[]
local function project_files(root)
	local files = {}
	if vim.fn.executable("rg") == 1 then
		local ok, out = pcall(function()
			local r = vim.system({ "rg", "--files", "-g", "*.tex", "-g", "*.bib", root }, { text = true }):wait()
			return r.stdout or ""
		end)
		if ok then
			for f in out:gmatch("[^\r\n]+") do
				files[#files + 1] = f
			end
		end
	end
	if #files == 0 then
		for _, pat in ipairs({ "/**/*.tex", "/**/*.bib" }) do
			for _, f in ipairs(vim.fn.glob(root .. pat, false, true)) do
				files[#files + 1] = f
			end
		end
	end
	table.sort(files)
	return files
end

-- ---------------------------------------------------------------------------
-- 光标下的目标是什么
-- ---------------------------------------------------------------------------

---光标所在的 [a-zA-Z@] 词边界（0-based 半开区间 [a, b)）
---@param line string
---@param col integer 0-based
---@return integer, integer
local function word_at(line, col)
	if line:sub(col + 1, col + 1) == "\\" then -- 光标正好压在反斜杠上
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

---逗号列表（\ref{a,b}）里光标所在的那一段；空则退回光标下的词
---@param content string
---@param off integer content 内的 0-based 偏移
---@return string
local function segment(content, off)
	local start, i = 1, 1
	while i <= #content do
		if content:byte(i) == 44 then -- ','
			if off < i - 1 then
				break
			end
			start = i + 1
		end
		i = i + 1
	end
	local seg = content:sub(start, math.min(i - 1, #content)):match("^%s*(.-)%s*$")
	return seg ~= "" and seg or vim.fn.expand("<cword>")
end

---紧邻 { 之前的命令名（允许中间有空格或 [选项]）
---Lua 模式里反斜杠不是转义符：`\(` = 字面反斜杠 + 开 capture；写 `\\(` 就变成要匹配两个反斜杠
---@param s string
---@return string?
local function cmd_before(s)
	s = s:gsub("%s+$", ""):gsub("%[%b[]%s*$", "")
	return s:match([=[\([a-zA-Z@]+)$]=])
end

---光标所属的 \cmd{…}：光标可以在参数里，也可以停在命令名上（\ref{ 还没进去）
---@return string? cmd, string? seg
local function enclosing_arg()
	local _, col = unpack(vim.api.nvim_win_get_cursor(0))
	local line = vim.api.nvim_get_current_line()
	local before = line:sub(1, col)

	-- 光标在参数里：before 里最后一个 {，且它的 } 在光标之后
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

	-- 光标停在命令名上：往后看是不是紧跟 {
	-- （前面已经闭合的 {…} 不算，比如 \ref{eq:x} 里光标在第二个 \ref 上）
	local a, b = word_at(line, col)
	local name, rest = line:sub(a + 1, b), line:sub(b + 1)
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

---要搜的东西 = kind（file|label|bib|def）+ needle
---@return string? kind, string? needle
local function goal()
	local cmd, seg = enclosing_arg()
	if cmd and INCLUDE_CMDS[cmd] then
		return "file"
	end
	if cmd and cmd:match("cite") then
		return "bib", seg
	end
	if cmd and (cmd:match("ref$") or cmd == "label") then
		return "label", seg
	end
	local word = vim.fn.expand("<cword>")
	if word == "" then
		return nil
	end
	if word:match(":") then -- eq:x 这类 key
		return "label", word
	end
	return "def", word
end

-- ---------------------------------------------------------------------------
-- 匹配：字面串 + 词尾检查
-- ---------------------------------------------------------------------------

---行里出现字面串 lit，且紧随其后的不是名字字符（\foo 不命中 \foobar）
---@param line string
---@param lit string
---@return boolean
local function has_wordlit(line, lit)
	local from = 1
	while true do
		local s, e = line:find(lit, from, true)
		if not s then
			return false
		end
		local nxt = line:sub(e + 1, e + 1)
		if nxt == "" or not nxt:match("[%w@]") then
			return true
		end
		from = s + 1
	end
end

---@param name string
---@return string[]
local function def_literals(name)
	local out = {}
	for _, head in ipairs(DEF_CMD_HEADS) do
		for _, sep in ipairs({ "{\\", "*{\\", "\\", "*\\" }) do
			out[#out + 1] = head .. sep .. name
		end
	end
	for _, head in ipairs(DEF_ENV_HEADS) do
		for _, sep in ipairs({ "{", "*{" }) do
			out[#out + 1] = head .. sep .. name
		end
	end
	return out
end

---一类目标对应的字面串，以及要不要词尾检查
---@param kind string
---@param needle string
---@return string[], boolean
local function literals_for(kind, needle)
	if kind == "label" then
		return { [==[\label{]==] .. needle .. "}", [==[\newlabel{]==] .. needle .. "}" }, false
	end
	if kind == "bib" then
		return { [==[\bibitem{]==] .. needle .. "}" }, false
	end
	return def_literals(needle), true
end

---.bib 条目 `{ key,`（花括号后允许空格）
---@param line string
---@param key string
---@return boolean
local function has_bib_entry(line, key)
	return line:find("%{%s*" .. key:gsub("([^%w])", "%%%1") .. "%s*,", 1) ~= nil
end

---@param kind string
---@param needle string
---@param line string
---@return boolean
local function matches(kind, needle, line)
	local lits, need_wordend = literals_for(kind, needle)
	for _, lit in ipairs(lits) do
		if (need_wordend and has_wordlit(line, lit)) or line:find(lit, 1, true) then
			return true
		end
	end
	return kind == "bib" and has_bib_entry(line, needle)
end

---扫工程文件 → quickfix 条目
---@param kind string
---@param needle string
---@return {filename:string,lnum:number,text:string}[]
local function scan(kind, needle)
	local hits = {}
	for _, file in ipairs(project_files(M.project_root())) do
		local f = io.open(file, "r")
		if f then
			local n = 0
			for line in f:lines() do
				n = n + 1
				if matches(kind, needle, line) then
					hits[#hits + 1] = { filename = file, lnum = n, text = line }
				end
			end
			f:close()
		end
	end
	return hits
end

---命中放进 quickfix 并跳第一个；多个命中时把窗口留着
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

---按光标下的东西跨文件找定义。返回值 = 是否处理了（不等于是否找到）。
function M.goto_definition()
	local kind, needle = goal()
	if kind == "file" then
		vim.cmd("normal! gf")
		return true
	elseif not kind then
		return false
	end
	return jump(scan(kind, needle), WHAT[kind] .. needle)
end

---调试用：光标被判成什么目标（测试/排错）
function M.debug_target()
	local cmd, seg = enclosing_arg()
	return { cmd = cmd, seg = seg, cword = vim.fn.expand("<cword>") }
end

return M
