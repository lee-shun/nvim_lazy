-- LaTeX filetype configuration.
-- Moved from after/ftplugin/tex.lua; text wrapping lives in util.wrap.

local M = {}

function M.setup(buf)
    vim.opt_local.textwidth = 80
    vim.opt_local.spell = true

    -- 接管 'includeexpr'：见 M.include_expr 的说明（不包这层，gf 在带花括号的
    -- 文本上报 E219/E220）
    vim.bo[buf].includeexpr = 'v:lua.require("lang.tex").include_expr()'

    -- gd：本机 tex 没有 LSP，原生 gd 只能“当前 buffer + 往回找”（定义在后、
    -- 跳文件都不跳）。用 vim.keymap.set 直注册（wk.add 只会给 which-key 排队）；
    -- 以后挂上 texlab，有 client 就自动走 vim.lsp.buf.definition。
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

-- gf/gF/<C-W>f 走 'includeexpr'。vimtex 的实现把 gf 抓到的文本（'isfname' 含 {} →
-- 带花括号）直接吐给 glob()，glob 又把 {} 当展开语法 → E219/E220（详因见 AGENTS.md §4.6）。
-- 这里先剥出 {…} 里的路径自己定位，找不到再让 vimtex 兜底（TEXINPUTS / kpsewhich）。
function M.include_expr()
    local raw = vim.v.fname
    local name = (raw:match("%{%s*([^{}]*)") or raw):match("^%s*(.-)%s*$")

    local root = require("util.tex_jump").project_root()
    for _, cand in ipairs({ name, name .. ".tex", name .. ".bib" }) do
        local hit = cand ~= "" and vim.fn.findfile(cand, root) or ""
        if hit ~= "" then
            return hit
        end
    end

    local ok, res = pcall(vim.fn["vimtex#include#expr"])
    return (ok and type(res) == "string" and res ~= "") and res or raw
end

return M
