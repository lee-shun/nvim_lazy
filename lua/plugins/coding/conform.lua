return {
    "stevearc/conform.nvim",
    enabled = require("config.machine").coding, -- 本机不写代码 → 不装/不加载
    cmd = { "ConformInfo" },
    keys = {
        {
            -- Customize or remove this keymap to your liking
            "<leader>cf",
            function()
                require("conform").format({ async = true, lsp_fallback = true })
            end,
            mode = "",
            desc = "📝 Format buffer",
        },
    },
    opts = {
        formatters_by_ft = {
            tex = { "tex-fmt" },
            python = { "yapf" },
            markdown = { "prettier", },
            cpp = {"clang-format"},
            cmake = {"cmake_format"},
            lua = {"stylua"},
            ["_"] = { "trim_whitespace" },
        },
        -- Set up format-on-save
        format_on_save = nil,
        format_after_save = nil,
    },
    config = function(_, opts)
        require("conform").setup(opts)
        vim.api.nvim_create_user_command("Format",
            function() require("conform").format({ async = true, lsp_fallback = true }) end, {})
    end
}
