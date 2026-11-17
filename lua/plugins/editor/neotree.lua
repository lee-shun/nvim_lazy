-- 文件浏览器：nvim-tree → neo-tree（2025 起 LazyVim 默认；nvim-tree 已放缓更新）
-- 源：filesystem / buffers / git_status 三个源，用 < 和 > 切换（source_selector 标签默认关）

-- ==================== 复制到系统剪切板 ====================
-- neo-tree 自带的 y/x/p 是它自己的“文件操作剪切板”（配合 p 在树里粘贴），
-- 不是系统剪切板——名字骗人。这里把 y 改成前缀：
--   yy 复制文件（neo-tree 自己的语义，配合 p 粘贴）
--   yn 文件名 / yN 文件名不带扩展 / yr 相对树根 / yR 绝对路径 / yd 所在目录
-- 后五个写进 + 寄存器，即系统剪切板（Windows 上走 Neovim 内置 Win32 剪切板，
-- 见 config/options.lua 的剪切板判定）。
local function copied(text, what)
    if text == nil or text == "" then
        return
    end
    vim.fn.setreg("+", text)
    vim.notify(("已复制 %s：%s"):format(what, text), vim.log.levels.INFO)
end

local function node_of(state)
    local node = state.tree and state.tree:get_node()
    if not node or node.type == "message" then
        return nil
    end
    return node
end

-- 节点绝对路径去掉树根前缀；neo-tree 内部用 / 分内部，外面看到的就是 /
local function relative_path(state, node)
    local path = node.path or node:get_id()
    local root = state.path or ""
    if root ~= "" and path:sub(1, #root) == root then
        path = path:sub(#root + 1)
    end
    return (path:gsub("^[/\\]", ""))
end

-- 去掉最后一个 . 及后面部分；无扩展名（或 .dotfile）时原样返回
local function stem(name)
    return name:match("^(.+)%.[^%.]+$") or name
end

return {
    -- 必须写全 owner/repo：只写 "neo-tree.nvim" 时 lazy 无法推导 URL，
    -- 旧机器上因本地已是完整 git 仓（origin 已配好）而不报错，
    -- 干净环境上会反复 clone 失败并卡住（Too many rounds of missing plugins）
    "nvim-neo-tree/neo-tree.nvim",
    keys = {
        { "<leader>t", "<cmd>Neotree toggle<cr>", desc = "📁 File Explorer" },
    },
    cmd = { "Neotree" }, -- v2.x 统一命令：:Neotree toggle/focus/show/close/float
    opts = {
        -- 行为对齐旧 nvim-tree 习惯
        enable_diagnostics = true,
        enable_git_status = true,
        enable_modified_markers = true, -- 未保存文件 [+] 标记
        open_files_in_last_window = true,
        window = {
            position = "left",
            width = 30,
            -- 键位映射：尽量沿用 nvim-tree 的肌肉记忆
            mappings = {
                ["<cr>"] = "open",
                ["l"] = "open",
                ["e"] = "open_split",          -- 水平分屏（nvim-tree: e）
                ["v"] = "open_vsplit",        -- 垂直分屏（nvim-tree: v）
                ["t"] = "open_tabnew",        -- 新 tab（nvim-tree: t）
                ["<C-e>"] = "open_drop",      -- 原地替换（nvim-tree: <C-e>）
                ["w"] = "open_with_window_picker",
                ["h"] = "close_node",         -- 关目录/返回上级（nvim-tree: h）
                ["a"] = "add",                -- 新建（nvim-tree: a）
                ["A"] = "add_directory",
                ["d"] = "delete",             -- 删除（nvim-tree: dF）
                ["x"] = "cut_to_clipboard",   -- 剪切（nvim-tree: dd）
                ["p"] = "paste_from_clipboard",
                -- y 前缀：nowait=false 才能等第二个键（neo-tree 默认 nowait=true，
                -- 不这么写 yy/yn… 会被单个 y 抢走）
                ["y"] = { "copy_to_clipboard", nowait = false, desc = "复制文件（树内粘贴用 p）" },
                ["yy"] = { "copy_to_clipboard", nowait = false, desc = "复制文件（树内粘贴用 p）" },
                ["yn"] = {
                    function(state)
                        local node = node_of(state)
                        if node then
                            copied(node.name, "文件名")
                        end
                    end,
                    nowait = false,
                    desc = "复制文件名",
                },
                ["yN"] = {
                    function(state)
                        local node = node_of(state)
                        if node then
                            copied(stem(node.name), "文件名无扩展")
                        end
                    end,
                    nowait = false,
                    desc = "复制文件名（不带扩展名）",
                },
                ["yr"] = {
                    function(state)
                        local node = node_of(state)
                        if node then
                            copied(relative_path(state, node), "相对树根路径")
                        end
                    end,
                    nowait = false,
                    desc = "复制相对树根路径",
                },
                ["yR"] = {
                    function(state)
                        local node = node_of(state)
                        if node then
                            copied(node.path or node:get_id(), "绝对路径")
                        end
                    end,
                    nowait = false,
                    desc = "复制绝对路径",
                },
                ["yd"] = {
                    function(state)
                        local node = node_of(state)
                        if not node then
                            return
                        end
                        local dir = (node.path or ""):match("^(.*)[/\\][^/\\]+$") or state.path
                        copied(dir, "所在目录")
                    end,
                    nowait = false,
                    desc = "复制所在目录",
                },
                ["r"] = "rename",             -- 重命名（nvim-tree: rn/rN）
                ["L"] = "expand_all_nodes",   -- 全部展开（nvim-tree: L）
                ["z"] = "close_all_nodes",    -- 全部折叠（nvim-tree: H）
                ["q"] = "close_window",
                ["R"] = "refresh",            -- 刷新（nvim-tree: <C-r>）
                ["?"] = "show_help",
            },
        },
        filesystem = {
            follow_current_file = true,      -- nvim-tree: update_focused_file
            bind_to_cwd = true,              -- nvim-tree: sync_root_with_cwd
            window = {
                mappings = {
                    ["<bs>"] = "navigate_up",        -- 上级目录（nvim-tree: <BS>）
                    ["/"] = "fuzzy_finder",          -- 过滤（nvim-tree: fs）
                    ["f"] = "filter_on_submit",
                    ["<C-x>"] = "clear_filter",
                    ["."] = "set_root",              -- 设为根（nvim-tree: CD 对应 <CR> 变体）
                    ["H"] = "toggle_hidden",         -- 显示/隐藏点文件+忽略文件（nvim-tree: <C-h>/. /<C-i> 合并）
                    ["[g"] = "prev_git_modified",
                    ["]g"] = "next_git_modified",
                },
            },
            filtered_items = {
                hide_dotfiles = false,       -- 旧配置 hide_dotfiles=false
                hide_gitignored = true,
                show_hidden_count = true,
            },
        },
        buffers = {
            follow_current_file = true,
        },
    },
}
