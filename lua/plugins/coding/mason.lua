return {
    "williamboman/mason.nvim",
    enabled = require("config.machine").coding, -- 本机不写代码 → 不装/不加载
    cmd = "Mason",
    keys = { { "<leader>cm", "<cmd>Mason<cr>", desc = "📦 Mason" } },
    build = ":MasonUpdate",
    opts = {
        ensure_installed = {
            -- lua
            "stylua",
            "lua-language-server",
            -- cpp
            "clangd",
            "cpplint",
            "clang-format",
            -- cmake
            "neocmakelsp",
            -- "cmake-language-server",
            -- "shfmt",
            -- "flake8",
        },
    },
    ---@param opts MasonSettings | {ensure_installed: string[]}
    config = function(_, opts)
        require("mason").setup(opts)
        local mr = require("mason-registry")
        local function ensure_installed()
            for _, tool in ipairs(opts.ensure_installed) do
                local p = mr.get_package(tool)
                if not p:is_installed() then
                    p:install()
                end
            end
        end
        if mr.refresh then
            mr.refresh(ensure_installed)
        else
            ensure_installed()
        end
    end,
}
