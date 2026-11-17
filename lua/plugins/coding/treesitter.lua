return {
    "nvim-treesitter/nvim-treesitter",
    -- 新版 main API：不支持懒加载，setup 只配 install_dir；
    -- parser 用 install{} 安装，高亮按语言 autocmd 开启
    lazy = false,
    -- parser 编译靠 tree-sitter CLI（见下），缺 CLI 的机器不跑 :TSUpdate，避免每次 sync 报错
    build = vim.fn.executable("tree-sitter") == 1 and ":TSUpdate" or nil,
    config = function()
        local langs = {
            "markdown", "markdown_inline", "cpp", "c", "python",
            "lua", "bash", "zsh", "vim", "regex", "toml", "yaml", "json", "vimdoc", "xml",
        }
        require("nvim-treesitter").setup({})
        -- 装 parser 需要 tree-sitter CLI + C 编译器。两者缺任一（本机 Windows 就是）
        -- 则跳过安装：退回 Neovim 内置 parser（c/lua/markdown/markdown_inline/query/vim/vimdoc）
        -- 加 vim 自带 syntax 脚本。需要完整 treesitter 时装 tree-sitter CLI + clang 即可。
        if vim.fn.executable("tree-sitter") == 1 then
            require("nvim-treesitter").install(langs)
        end
        vim.api.nvim_create_autocmd("FileType", {
            -- 高亮触发按 filetype：含 sh（bash parser 覆盖 sh/zsh 脚本）
            pattern = vim.list_extend(langs, { "sh" }),
            callback = function()
                -- sh/zsh 等 filetype 与 parser 名不一致时显式映射，避免 warning
                local ft2lang = { sh = "bash" }
                -- parser 没装（上面跳过了 install）时 start 会报错 → pcall 兜住，
                -- 该 filetype 自然回退到 syntax 高亮
                pcall(vim.treesitter.start, 0, ft2lang[vim.bo.filetype])
            end,
        })
    end,
}
