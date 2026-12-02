-- LaTeX filetype configuration.
-- Moved from after/ftplugin/tex.lua; text wrapping lives in util.wrap.

local M = {}

function M.setup(buf)
    vim.opt_local.textwidth = 80
    vim.opt_local.spell = true

    -- 接管 'includeexpr'：见 M.include_expr 的说明（不包这层，gf 在带花括号的
    -- 文本上报 E219/E220）
    vim.bo[buf].includeexpr = 'v:lua.require("lang.tex").include_expr()'

    -- gd：这台机器 tex 没有 LSP，原生 gd 只能“当前 buffer + 往回找”，跳不了
    -- chapters/*.tex（实测：定义在后 / 跳文件都不跳）。这里用 vim.keymap.set
    -- 直接注册（不走 wk.add：wk.add 只排队给 which-key，headless 下根不了）。
    -- 以后在 Linux 上挂 texlab：有 client 就走 LSP 的 definition。
    vim.keymap.set("n", "gd", function()
        if #vim.lsp.get_clients({ bufnr = buf }) > 0 then
            vim.lsp.buf.definition()
            return
        end
        require("util.tex_jump").goto_definition()
    end, { buffer = buf, desc = "📍 Go to definition（LSP 优先，否则 TeX 跳文件）" })

    local wk = require("which-key")

    wk.add({
        {
            "<leader>xt",
            function()
                vim.cmd("VimtexStop")
                vim.cmd("VimtexCompile")
            end,
            buffer = buf,
            desc = "🔄 Recompile LaTeX",
        },
        {
            "<leader>xv",
            function()
                vim.cmd("VimtexView")
            end,
            buffer = buf,
            desc = "👁️ View PDF",
        },
        {
            "<leader>xb",
            function()
                -- wrap_selection 自己会退出可视模式并把光标落回原位置，这里不能再喂 <Esc>
                require("util.wrap").wrap_selection("\\boldsymbol")
            end,
            buffer = buf,
            mode = { "n", "v" },
            desc = "𝐛 Bold (boldsymbol)",
        },
    })
end

-- gf / gF / <C-W>f 走 'includeexpr'：'isfname' 默认含 {}，gf 抓到的文本会带花括号；
-- vimtex 的 includeexpr 把它直接吐给 glob()（autoload/vimtex/include.vim 的
-- search_candidates_texinputs），而 fnameescape() 不转义花括号 → Vim 的 glob 把
-- {} 当花括号展开语法解析 → E219: Missing {. / E220: Missing }.
-- （触发条件：抓到的名字含花括号，且 vimtex 的前置解析失败——它的 input 正则要求
-- 命令在行首，所以注释掉的 \input{...}、非 input 命令的 {} 组都会撞。）
-- 这里包一层：先把 {…} 里的路径抽出来直接定位，失败再 pcall 走 vimtex 兜底。
function M.include_expr()
    local raw = vim.v.fname
    local name = raw:match("%{%s*([^{}]*)") or raw
    name = (name:gsub("^%s*(.-)%s*$", "%1"))

    local ok_root, root = pcall(function() return vim.b.vimtex.root end)
    root = (ok_root and root) or vim.fn.expand("%:p:h")

    for _, cand in ipairs({ name, name .. ".tex", name .. ".bib" }) do
        if cand ~= "" then
            local hit = vim.fn.findfile(cand, root)
            if hit and hit ~= "" then
                return hit
            end
        end
    end

    -- 兜底：vimtex 的 TEXINPUTS / kpsewhich 搜索（\command 名等不是文件，
    -- 失败就原样返回，最多“找不到文件”，不炸 E219）
    local ok, res = pcall(vim.fn["vimtex#include#expr"])
    if ok and type(res) == "string" and res ~= "" then
        return res
    end
    return raw
end

return M
