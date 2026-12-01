local start_pos = string.find(vim.uv.cwd() or '', '/work/')
local use_work_ai = start_pos ~= nil and os.getenv 'WORK'

if not use_work_ai then
  Config.on_event('InsertEnter', function()
    vim.cmd.packadd 'windsurf.nvim'

    local windsurf = require 'codeium'
    local windsurf_config = require 'codeium.config'
    local allow_ft =
      vim.split('sh,go,rust,python,lua,nix,java,c,cpp,javascript,typescript,json,yaml,toml,sql,html,css,markdown', ',')
    local ft_table = {}
    for _, ft in ipairs(allow_ft) do
      ft_table[ft] = true
    end

    Snacks.toggle({
      name = 'AI',
      get = function() return windsurf_config.options.virtual_text.manual ~= true end,
      set = function(state)
        if state then
          windsurf_config.options.virtual_text.manual = false
        else
          windsurf_config.options.virtual_text.manual = true
        end
      end,
    }):map '<leader>uA'

    windsurf.setup {
      enable_cmp_source = false,
      virtual_text = {
        enabled = true,
        filetypes = ft_table,
        default_filetype_enabled = false,
        key_bindings = {
          accept = '<C-l>',
        },
      },
    }
    -- 让插件在懒加载完成后正确初始化 virtual text 高亮（CodeiumSuggestion），
    -- 否则高亮组未定义，回退到 Normal.fg = 白色，与已输入代码无法区分。
    vim.schedule(function() vim.cmd.colorscheme 'catppuccin-nvim' end)
  end)
else
  Config.on_event('InsertEnter', function()
    vim.g.marscode_no_map_tab = true
    vim.g.marscode_disable_bindings = true

    vim.pack.add { 'https://code.byted.org/chenjiaqi.cposture/codeverse.vim.git' }

    vim.cmd 'inoremap <script><silent><nowait><expr> <C-Tab> trae#Accept()'
    vim.cmd 'imap <C-Enter> <Plug>(marscode-next-or-complete)'

    -- 同上：vim.schedule 确保插件初始化完成后触发 ColorScheme 事件，
    -- 让插件有机会定义 virtual text 高亮组，避免白色无法区分。
    vim.schedule(function() vim.cmd.colorscheme 'catppuccin-nvim' end)
  end)
end

-- clipreview.nvim：像 code review 一样在 buffer 上打注释（行 or 选区），
-- 干完后一次性复制成一段 agent 可读的 markdown，粘到 pi / claude / codex 的对话框。
--
-- 包装体在 modules/wrappers/neovim/default.nix（specs.general，启动即加载），
-- 插件自己在 plugin/clipreview.lua 里注册命令和键位，所以这里只需要追加配置。
--
-- 默认键位（leader 是空格，见 config/options.lua；`<leader>a` 之前没有被占用）：
--   <leader>ac  n/x  注释当前行 / 选区（x 模式下保留精确的列范围）
--   <leader>al  n    列出所有注释（浮动窗口：<CR> 编辑、d 删除、j/k 跳转）
--   <leader>ay  n    把所有注释复制到剪贴板寄存器（没有 provider 的机器上是 '0'）
--   <leader>aY  n    不复制，先把 payload 铺在 scratch buffer 里过一眼
--   <leader>as  n/x  复制 path:line 加一段代码围栏（贴给 agent 当上下文）
--   <leader>ai  n    只复制 path:12-20，不带注释和代码，补在你写到一半的句子里
-- 命令行等价物：:ClipReview {comment,list,copy,preview,ref,selection,clear,export}
Config.later(function()
  local has_clipboard = vim.fn.has 'clipboard' == 1

  require('clipreview').setup {
    register = has_clipboard and '+' or '0',
    scope = 'repo', -- 注释只导出当前 buffer 所在 git 仓库里的；想一次导出所有仓库改成 'all'。
    persist = true, -- 重启后保留注释（JSON 存在 stdpath('state')/clipreview/）。默认关闭。
    clear_after_copy = true,
    footer = '请逐条处理上面的注释，并分别说明每条改了什么。',
  }

  -- 状态栏待发注释数量：把下面这段加到 statusline 里即可显示 "● 3"。
  -- require('clipreview').statusline()
end)
