return {
    "michaelb/sniprun",
    enabled = require("config.machine").coding, -- 本机不写代码 → 不装/不加载
    branch = "master",
    cmd = { "SnipRun" },
    build = "sh install.sh",
    config = function()
        require("sniprun").setup({
            display = {
                "NvimNotify",
            },
        })
    end,
}
