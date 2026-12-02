-- Generic text wrapping helpers for normal and visual modes.
-- Requires Neovim >= 0.9 (uses vim.v.maxcol).
-- Assumes 'selection' is "inclusive" (the default).

local M = {}

-- ---------------------------------------------------------------------------
-- Byte/char helpers (UTF-8 safe)
-- ---------------------------------------------------------------------------

---Return the full (possibly multi-byte) char starting at 1-based byte col.
---@param line string
---@param col1 integer 1-based byte column
---@return string
local function char_at(line, col1)
	if col1 < 1 or col1 > #line then
		return ""
	end
	return vim.fn.strcharpart(line:sub(col1), 0, 1)
end

---Extend a 1-based byte col to the LAST byte of the char starting there.
---Returns col1 - 1 when col1 points past the line (i.e. "no char").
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

---Convert a 1-based virtual (screen) column to a 1-based byte column.
---Returns #line + 1 when the vcol is past the end of the line.
---@param line string
---@param vcol integer
---@return integer
local function vcol_to_byte(line, vcol)
	if vcol <= 1 then
		return 1
	end
	local scol = 1 -- current virtual column (1-based)
	local byte = 1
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

---Clamp a {row, col0} cursor so it sits on an actual character.
---多字节安全：col0 落在某个字符的中间字节时，回退到该字符的起始字节。
---@param row integer 1-based
---@param col0 integer 0-based
---@return integer, integer
local function clamp_cursor(row, col0)
	local llen = #(vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or "")
	col0 = math.min(math.max(col0, 0), math.max(llen - 1, 0))
	-- UTF-8 延续字节 = 0x80..0xBF；目标字节若是延续字节，往前退到该字符首字节
	local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
	while col0 > 0 and col0 < #line do
		local b = line:byte(col0 + 1) -- 目标（0-based col0）自己的字节
		if b and b >= 0x80 and b < 0xC0 then
			col0 = col0 - 1
		else
			break
		end
	end
	return row, col0
end

-- ---------------------------------------------------------------------------
-- Normal mode
-- ---------------------------------------------------------------------------

---Wrap the character under the cursor (multi-byte safe).
---@param pattern string e.g. "\\boldsymbol"
local function wrap_normal(pattern)
	local row, col = require("util.buffer").cursor_pos() -- 0-based row/col
	local line = vim.api.nvim_get_current_line()
	local char = char_at(line, col + 1)
	if char == "" then
		return
	end
	local wrapped = pattern .. "{" .. char .. "}"
	vim.api.nvim_buf_set_text(0, row, col, row, col + #char, { wrapped })
	-- 光标留在被包裹的字符本身上（前缀 "pattern{" 占了 #pattern+1 字节）
	local t_row, t_col = clamp_cursor(row + 1, col + #pattern + 1)
	pcall(vim.api.nvim_win_set_cursor, 0, { t_row, t_col })
end

-- ---------------------------------------------------------------------------
-- Visual block mode (rectangle per line, virtual-column aware)
-- Cursor target: 光标留在原来那一行的块内字符上（在哪一端就停在哪一端）。
-- ---------------------------------------------------------------------------

---@param pattern string
---@param start_pos table getpos("v") result
---@param end_pos table getpos(".") result (cursor corner)
---@return integer, integer cursor {row(1-based), col(0-based)}
local function wrap_block(pattern, start_pos, end_pos)
	local s_row, e_row = start_pos[2], end_pos[2]
	if s_row > e_row then
		s_row, e_row = e_row, s_row
	end

	local cur_row = end_pos[2] -- the cursor's row

	-- Rectangle edges are defined by VIRTUAL columns, not byte columns.
	-- 先记下光标在矩形的哪一边，包裹后光标留在同一边。
	local sv0 = vim.fn.virtcol("v")
	local ev0 = vim.fn.virtcol(".")
	local cursor_at_left = sv0 > ev0
	local sv, ev = math.min(sv0, ev0), math.max(sv0, ev0)

	-- "<C-V>$" sets curswant to maxcol: extend each row to end of line.
	local to_eol = (vim.fn.getcurpos()[5] == vim.v.maxcol)

	-- Default: cursor stays where it is (used if its row is skipped).
	local ret_row, ret_col = clamp_cursor(cur_row, end_pos[3] - 1)

	for lnum = e_row, s_row, -1 do
		local line = (vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false))[1] or ""

		local s_byte = vcol_to_byte(line, sv)
		if s_byte <= #line then -- empty/short lines are skipped
			local e_byte
			if to_eol then
				e_byte = #line
			else
				e_byte = math.min(char_end_col(line, vcol_to_byte(line, ev)), #line)
			end

			if s_byte <= e_byte then
				local selected = line:sub(s_byte, e_byte)
				local wrapped = pattern .. "{" .. selected .. "}"
				vim.api.nvim_buf_set_text(0, lnum - 1, s_byte - 1, lnum - 1, e_byte, { wrapped })

				if lnum == cur_row then
					-- "pattern{" (#pattern + 1 bytes) was inserted before the
					-- block, so the block shifts right by that amount.
					-- 0-based 列：块内首字符 = s_byte + #pattern，块内尾字符 = e_byte + #pattern
					local target0 = cursor_at_left and (s_byte + #pattern) or (e_byte + #pattern)
					ret_row, ret_col = clamp_cursor(cur_row, target0)
				end
			end
		end
	end

	return ret_row, ret_col
end

-- ---------------------------------------------------------------------------
-- Visual line mode (wrap each line independently, skip empty lines)
-- Cursor target: 光标原来那一行的首个被包裹字符。
-- ---------------------------------------------------------------------------

---@param pattern string
---@param start_line integer 1-based
---@param end_line integer 1-based
---@param cursor_line integer 1-based（光标所在的行）
---@return integer, integer cursor {row(1-based), col(0-based)}
local function wrap_line(pattern, start_line, end_line, cursor_line)
	if start_line > end_line then
		start_line, end_line = end_line, start_line
	end

	local lines = vim.api.nvim_buf_get_lines(0, start_line - 1, end_line, false)
	if #lines == 0 then
		return cursor_line, 0
	end

	for i, content in ipairs(lines) do
		if content ~= "" then
			lines[i] = pattern .. "{" .. content .. "}"
		end
		-- empty lines are left untouched
	end

	vim.api.nvim_buf_set_lines(0, start_line - 1, end_line, false, lines)
	-- 光标留在它原来那一行的首个被包裹字符上
	return clamp_cursor(cursor_line, #pattern + 1)
end

-- ---------------------------------------------------------------------------
-- Visual char mode (selection as one unit, multi-byte safe)
-- Cursor target: 光标留在被包裹内容本身上（在哪一端就停在哪一端）。
-- ---------------------------------------------------------------------------

---@param pattern string
---@param start_pos table getpos("v") result
---@param end_pos table getpos(".") result
---@return integer, integer cursor {row(1-based), col(0-based)}
local function wrap_char(pattern, start_pos, end_pos)
	local s_row, s_col = start_pos[2], start_pos[3] -- 锚点 getpos("v")
	local e_row, e_col = end_pos[2], end_pos[3]     -- 光标 getpos(".")
	-- 光标在选区的哪一端（包裹后留在同一端）
	local cursor_at_left = e_row < s_row or (e_row == s_row and e_col < s_col)
	if s_row > e_row or (s_row == e_row and s_col > e_col) then
		s_row, e_row = e_row, s_row
		s_col, e_col = e_col, s_col
	end

	local lines = vim.api.nvim_buf_get_lines(0, s_row - 1, e_row, false)
	if #lines == 0 then
		return clamp_cursor(e_row, e_col - 1)
	end

	-- Extend the end column so the LAST selected char is taken whole.
	local last_line = lines[#lines]
	local e_end = char_end_col(last_line, math.min(e_col, #last_line))

	local pieces = {}
	for i, content in ipairs(lines) do
		local lnum = s_row + i - 1
		local line_start = (lnum == s_row) and math.min(s_col, #content + 1) or 1
		local line_end = (lnum == e_row) and e_end or #content
		if line_start <= line_end then
			pieces[#pieces + 1] = content:sub(line_start, line_end)
		else
			pieces[#pieces + 1] = ""
		end
	end

	local wrapped = pattern .. "{" .. table.concat(pieces, "\n") .. "}"
	local wrapped_lines = vim.split(wrapped, "\n", { plain = true })

	local s_start = math.min(s_col, #lines[1] + 1)
	vim.api.nvim_buf_set_text(0, s_row - 1, s_start - 1, e_row - 1, e_end, wrapped_lines)

	-- 光标应落在被包裹的内容本身上。单行时选区尾部还在原行里，必须算上
	-- 插入起点（s_start-1）与前缀宽度；多行时选区尾部落在最后一条插入行里。
	-- （旧写法少了 s_start-1，光标会落在插入的 "pattern{" 中间——就是“位置不对”的根源）
	local last_row = s_row + #wrapped_lines - 1
	local last_col0
	if #wrapped_lines == 1 then
		last_col0 = e_end + #pattern -- 选区最后一个字节右移前缀宽度，落在被包字符上
	else
		last_col0 = #wrapped_lines[#wrapped_lines] - 2 -- 末尾 "}" 前一个字符
	end
	if cursor_at_left then
		return clamp_cursor(s_row, s_start + #pattern) -- 选区首字符
	end
	return clamp_cursor(last_row, last_col0)
end

-- ---------------------------------------------------------------------------
-- Entry point
-- ---------------------------------------------------------------------------

---Wrap the current cursor char / selection with a LaTeX-like pattern.
---Supports normal, visual-char, visual-line and visual-block modes.
---@param pattern string
function M.wrap_selection(pattern)
	local mode = vim.fn.mode()

	if mode == "n" then
		wrap_normal(pattern)
		return -- no <Esc> needed in normal mode
	end

	local is_visual = mode:sub(1, 1) == "v" or mode == "V" or mode == "\22"
	if not is_visual then
		return
	end

	local start_pos = vim.fn.getpos("v")
	local end_pos = vim.fn.getpos(".")

	local cur_row, cur_col
	if mode == "\22" then
		cur_row, cur_col = wrap_block(pattern, start_pos, end_pos)
	elseif mode == "V" then
		cur_row, cur_col = wrap_line(pattern, start_pos[2], end_pos[2], end_pos[2])
	else
		cur_row, cur_col = wrap_char(pattern, start_pos, end_pos)
	end

	-- 先同步退出可视模式（feedkeys 的 x 标志会把 typeahead 立即处理完），
	-- 再把光标落到目标上——顺序确定，不会被 <Esc> 自身的光标移动覆盖。
	local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
	vim.fn.feedkeys(esc, "nx")
	pcall(vim.api.nvim_win_set_cursor, 0, { cur_row, cur_col })
end

return M
