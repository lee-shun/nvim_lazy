-- Generic text wrapping helpers for normal and visual modes.
-- 行为定义：包裹后光标留在「它原来那个字符」上——选区在哪一端就停在哪一端。
-- Requires Neovim >= 0.9 (uses vim.v.maxcol); assumes 'selection' = inclusive.

local M = {}

---前缀宽度：插到选区前面的 "pattern{" 占多少字节
---@param pattern string
---@return integer
local function prefix_width(pattern)
	return #pattern + 1
end

-- ---------------------------------------------------------------------------
-- 字节/字符工具（UTF-8 安全；Neovim 的列都是字节列）
-- ---------------------------------------------------------------------------

---从 1-based 字节列 col1 开始的完整字符；越界返回 ""
---@param line string
---@param col1 integer
---@return string
local function char_at(line, col1)
	if col1 < 1 or col1 > #line then
		return ""
	end
	return vim.fn.strcharpart(line:sub(col1), 0, 1)
end

---把 1-based 字节列扩到该字符的最后一个字节；col1 越过行尾时返回 col1 - 1
---@param line string
---@param col1 integer
---@return integer
local function char_end_col(line, col1)
	local ch = char_at(line, col1)
	if ch == "" then
		return col1 - 1
	end
	return col1 + #ch - 1
end

---字符的起始 1-based 字节列：col1 落在多字节字符中间时往前退
---@param line string
---@param col1 integer
---@return integer
local function char_start_col(line, col1)
	col1 = math.min(math.max(col1, 1), math.max(#line, 1))
	while col1 > 1 do
		local b = line:byte(col1)
		if b and b >= 0x80 and b < 0xC0 then -- UTF-8 延续字节
			col1 = col1 - 1
		else
			break
		end
	end
	return col1
end

---1-based 虚拟（屏幕）列 → 1-based 字节列；虚拟列越过行尾时返回 #line + 1
---@param line string
---@param vcol integer
---@return integer
local function vcol_to_byte(line, vcol)
	if vcol <= 1 then
		return 1
	end
	local scol, byte = 1, 1 -- scol: 当前虚拟列（1-based）
	while byte <= #line do
		local ch = char_at(line, byte)
		if ch == "" then
			break
		end
		local w = vim.fn.strdisplaywidth(ch, scol - 1)
		if scol + w - 1 >= vcol then
			return byte
		end
		scol = scol + w
		byte = byte + #ch
	end
	return #line + 1
end

-- ---------------------------------------------------------------------------
-- 光标落点
-- ---------------------------------------------------------------------------

---把光标落点钳到行内，并保证落在某个字符的首字节上
---@param row integer 1-based
---@param col0 integer 0-based
---@return integer, integer
local function snap_cursor(row, col0)
	local line = (vim.api.nvim_buf_get_lines(0, row - 1, row, false))[1] or ""
	col0 = math.min(math.max(col0, 0), math.max(#line - 1, 0))
	return row, col0
end

---统一规则：包裹前光标所在字符的 0-based 列 + 前缀宽度 = 包裹后的落点
---@param row integer 1-based
---@param col0 integer 0-based（包裹前的列）
---@param pattern string
---@return integer, integer
local function target_after(row, col0, pattern)
	local line = (vim.api.nvim_buf_get_lines(0, row - 1, row, false))[1] or ""
	return snap_cursor(row, char_start_col(line, col0 + prefix_width(pattern) + 1) - 1)
end

-- ---------------------------------------------------------------------------
-- 各可视模式：就地包裹，返回落点 {row(1-based), col(0-based)}
-- ---------------------------------------------------------------------------

---普通模式：包裹光标下的字符
---@param pattern string
local function wrap_normal(pattern)
	local row, col = require("util.buffer").cursor_pos() -- 0-based
	local line = vim.api.nvim_get_current_line()
	local char = char_at(line, col + 1)
	if char == "" then
		return
	end
	vim.api.nvim_buf_set_text(0, row, col, row, col + #char, { pattern .. "{" .. char .. "}" })
	local t_row, t_col = target_after(row + 1, col, pattern)
	pcall(vim.api.nvim_win_set_cursor, 0, { t_row, t_col })
end

---可视块：每行套一层，矩形按虚拟列算；落点留在光标所在行的块内字符上
---@param pattern string
---@param start_pos table getpos("v")
---@param end_pos table getpos(".")（光标那一角）
---@return integer, integer
local function wrap_block(pattern, start_pos, end_pos)
	local s_row, e_row = start_pos[2], end_pos[2]
	if s_row > e_row then
		s_row, e_row = e_row, s_row
	end
	local cur_row = end_pos[2]

	-- 矩形边界用虚拟列；先记下光标在矩形的哪一边
	local sv0, ev0 = vim.fn.virtcol("v"), vim.fn.virtcol(".")
	local cursor_at_left = sv0 > ev0
	local sv, ev = math.min(sv0, ev0), math.max(sv0, ev0)
	local to_eol = (vim.fn.getcurpos()[5] == vim.v.maxcol) -- <C-v>$

	local ret_row, ret_col = snap_cursor(cur_row, end_pos[3] - 1)

	for lnum = e_row, s_row, -1 do
		local line = (vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false))[1] or ""
		local s_byte = vcol_to_byte(line, sv)
		if s_byte <= #line then -- 短行/空行跳过
			local e_byte = to_eol and #line
				or math.min(char_end_col(line, vcol_to_byte(line, ev)), #line)
			if s_byte <= e_byte then
				local block = line:sub(s_byte, e_byte)
				vim.api.nvim_buf_set_text(0, lnum - 1, s_byte - 1, lnum - 1, e_byte,
					{ pattern .. "{" .. block .. "}" })
				if lnum == cur_row then
					-- 光标下那个字符（块首或块尾）包裹前的 0-based 列
					local col0 = (cursor_at_left and s_byte or e_byte) - 1
					ret_row, ret_col = target_after(cur_row, col0, pattern)
				end
			end
		end
	end

	return ret_row, ret_col
end

---可视行：每行独立包裹，空行不动；落点留在光标所在行的首个被包字符
---@param pattern string
---@param a integer 1-based
---@param b integer 1-based
---@param cursor_line integer 1-based
---@return integer, integer
local function wrap_line(pattern, a, b, cursor_line)
	local first, last = math.min(a, b), math.max(a, b)
	local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
	for i, content in ipairs(lines) do
		if content ~= "" then
			lines[i] = pattern .. "{" .. content .. "}"
		end
	end
	if #lines > 0 then
		vim.api.nvim_buf_set_lines(0, first - 1, last, false, lines)
	end
	return target_after(cursor_line, 0, pattern)
end

---可视字符：整个选区当一个整体；落点留在选区首/尾字符上
---@param pattern string
---@param start_pos table getpos("v")
---@param end_pos table getpos(".")
---@return integer, integer
local function wrap_char(pattern, start_pos, end_pos)
	local s_row, s_col = start_pos[2], start_pos[3] -- 锚点
	local e_row, e_col = end_pos[2], end_pos[3] -- 光标
	local cursor_at_left = e_row < s_row or (e_row == s_row and e_col < s_col)
	if s_row > e_row or (s_row == e_row and s_col > e_col) then
		s_row, e_row = e_row, s_row
		s_col, e_col = e_col, s_col
	end

	local lines = vim.api.nvim_buf_get_lines(0, s_row - 1, e_row, false)
	if #lines == 0 then
		return snap_cursor(e_row, e_col - 1)
	end

	-- 选区尾字符要整字符取
	local e_end = char_end_col(lines[#lines], math.min(e_col, #lines[#lines]))
	local pieces = {}
	for i, content in ipairs(lines) do
		local lnum = s_row + i - 1
		local from = (lnum == s_row) and math.min(s_col, #content + 1) or 1
		local to = (lnum == e_row) and e_end or #content
		pieces[#pieces + 1] = from <= to and content:sub(from, to) or ""
	end

	local s_start = math.min(s_col, #lines[1] + 1)
	local wrapped_lines = vim.split(pattern .. "{" .. table.concat(pieces, "\n") .. "}", "\n", { plain = true })
	vim.api.nvim_buf_set_text(0, s_row - 1, s_start - 1, e_row - 1, e_end, wrapped_lines)

	if cursor_at_left then
		return target_after(s_row, s_start - 1, pattern) -- 选区首字符
	end
	if #wrapped_lines == 1 then
		return target_after(s_row, char_start_col(lines[#lines], e_end) - 1, pattern)
	end
	-- 多行：选区尾字符在最后一行插入的文本里，即末尾 "}" 前面那个字符
	local last = wrapped_lines[#wrapped_lines]
	return snap_cursor(s_row + #wrapped_lines - 1, char_start_col(last, #last - 1) - 1)
end

-- ---------------------------------------------------------------------------
-- 入口
-- ---------------------------------------------------------------------------

---包裹光标下的字符或当前选区（n / v / V / <C-v>）
---@param pattern string e.g. "\\boldsymbol"
function M.wrap_selection(pattern)
	local mode = vim.fn.mode()

	if mode == "n" then
		wrap_normal(pattern)
		return -- 普通模式不需要 <Esc>
	end
	if mode:sub(1, 1) ~= "v" and mode ~= "V" and mode ~= "\22" then
		return
	end

	local start_pos, end_pos = vim.fn.getpos("v"), vim.fn.getpos(".")
	local cur_row, cur_col
	if mode == "\22" then
		cur_row, cur_col = wrap_block(pattern, start_pos, end_pos)
	elseif mode == "V" then
		cur_row, cur_col = wrap_line(pattern, start_pos[2], end_pos[2], end_pos[2])
	else
		cur_row, cur_col = wrap_char(pattern, start_pos, end_pos)
	end

	-- 先同步退出可视模式（feedkeys 的 x 标志会立刻处理完 typeahead），再落光标：
	-- 顺序确定，不会被 <Esc> 自身的光标移动覆盖。
	vim.fn.feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx")
	pcall(vim.api.nvim_win_set_cursor, 0, { cur_row, cur_col })
end

return M
