-- 查看器按 OS 分（见 lua/config/machine.lua）：
--   Linux   → zathura（专用 viewer，`-x` 反搜）
--   Windows → SumatraPDF。当前 vimtex 已无 'sumatrapdf' viewer（见 :h
--           g:vimtex_view_method），走 general viewer + forward-search 参数。
--           vimtex 只在 SumatraPDF 在 PATH 上时才自动配好（autoload/vimtex/options.vim），
--           本机装在 Program Files 且不在 PATH → 这里补上。
--           注意 general viewer 的 _check 会把 viewer 字符串按空格切了再
--           executable()（autoload/vimtex/view/general.vim），所以带空格的绝对路径
--           会被切成 "C:\Program" 判成不可执行 → 必须把目录加进 PATH、viewer 用裸名。
-- 其他 Windows 机器安装位置不同时用 NVIM_SUMATRA_PDF_DIR 覆盖（传目录，不含 exe 名）。
local machine = require("config.machine")
local SUMATRA_DIR = os.getenv("NVIM_SUMATRA_PDF_DIR") or "C:\\Program Files\\SumatraPDF"

return {
    "lervag/vimtex",
    -- 不能 ft 懒加载：zathura 的 -x / SumatraPDF 的反搜都靠 headless 实例里的
    -- :VimtexInverseSearch 命令，懒加载时 headless 实例里命令不存在
    config = function()
        if machine.windows then
            if vim.fn.executable("SumatraPDF") == 0
                and vim.fn.executable(SUMATRA_DIR .. "\\SumatraPDF.exe") == 1
            then
                vim.env.PATH = SUMATRA_DIR .. ";" .. (vim.env.PATH or "")
            end
            vim.g.vimtex_view_method = "general"
            vim.g.vimtex_view_general_viewer = "SumatraPDF"
            vim.g.vimtex_view_general_options = "-reuse-instance -forward-search @tex @line @pdf"
        else
            vim.g.vimtex_view_method = "zathura"
        end
        vim.g.vimtex_compiler_progname = "nvr"
        vim.g.vimtex_quickfix_mode = 0
        vim.g.vimtex_mappings_enabled = 0
        vim.g.vimtex_imaps_enabled = 0
        vim.g.vimtex_text_obj_enabled = 0
        vim.g.vimtex_fold_enabled = 0
        -- 关闭 vimtex 全部 conceal 特性：编辑时保持 LaTeX 原始符号。
        -- （旧版选项 g:tex_conceal 当前 vimtex 已不读取，已删；
        --   全局 conceallevel = 0 也保证任何来源的 conceal 都不显示）
        vim.g.vimtex_syntax_conceal_disable = 1
        vim.g.vimtex_format_enabled = 0
        vim.g.vimtex_syntax_enabled = 0
        vim.g.vimtex_compiler_silent = 1
        vim.g.tex_flavor = 'latex'
        vim.g.vimtex_compiler_method = 'latexmk'
        vim.cmd([[
        let g:vimtex_compiler_latexmk = {
            \ 'extra_options': '-xelatex -file-line-error -synctex=1 -shell-escape',
            \ 'callback' : 1,
            \ 'continuous' : 1,
            \}
            ]])
    end,
}
