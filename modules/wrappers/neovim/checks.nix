{ self, ... }:
# neovim 配置的两个 check。放在 wrapper 目录里是因为它们只服务这份配置；
# `nix flake check`（本机架构）/ nixbot 的 PR 构建会自动跑到。
#
# 为什么需要：wrapper 只是把 `config/` 原样拷进 store，nix 不解析其中的 Lua，
# 所以「nix build 成功」不等于「nvim 能起来」。典型事故是
#   config/lua/plugins/lsp.lua 里把保留字当表键（`nil = { ... }`）：
#   nix 构建毫无问题，开 nvim 时才炸 `E5108: … '}' expected …`。
#
# 两个 check 的覆盖范围不同，缺一不可：
#   · lua-syntax   编译所有 .lua，覆盖语法错误（包括 nvim 启动时根本不加载的
#                  after/ftplugin/*.lua、ftplugin/*.lua、lua/kitty+page.lua）；
#   · neovim-smoke 真启动一次，覆盖「语法没问题但 require/API/选项在运行时炸」
#                  （最常见的是用了不存在的 API 或已被 rename 的选项）。
#
# 实测过这个差异：往 after/ftplugin/java.lua 尾部加一行语法错误，
# lua-syntax 失败并报 java.lua:16，而 nvim --headless +qa 退出码 0、冒烟通过
# （那个文件要打开 java buffer 才会被 source）。
#
# 两个 check 都用普通 runCommand 而不是 runCommandLocal：runLocal = preferLocalBuild
# + allowSubstitutes = false（只适合 <1s 且「本机一定能构建该 system」的琐碎命令），
# 会让 check 在每台求值的机器上重跑、并且在有 binfmt 的机器上宁可 qemu 模拟也不
# 派给原生 builder。这里保持可替换：CI 跑过之后进 cache.lubui.com，本机直接命中。
let
  inherit (self.inputs.nixpkgs) lib;

  # 语法检查扫的是**整个仓库**的 .lua（不只是 neovim 的）：yazi 的
  # wrappers/yazi/config/init.lua、dotConfig/{hypr/hyprland,lazydeck/init}.lua
  # 同样是 nix 完全不解析的 Lua，nvim 也永远加载不到它们。
  # 只拷 .lua 文件进 store（.git 整个跳过），成本 ~0.2s。
  luaTrees = lib.cleanSourceWith {
    src = self;
    filter =
      path: type:
      !(lib.hasInfix "/.git/" path)
      && (type == "directory" || lib.hasSuffix ".lua" path);
  };
in
{
  perSystem =
    {
      pkgs,
      self',
      ...
    }:
    {
      checks.lua-syntax = pkgs.runCommand "lua-syntax-check" {
        nativeBuildInputs = [ pkgs.luajit ];
      } ''
        fail=0
        total=0
        while IFS= read -r -d "" f; do
          total=$((total + 1))
          # `-b <file> /dev/null` 只编译不执行：语法错误时非零退出，并在 stderr 打出
          # "文件:行: 原因"（loadfile 也行，但 `-e` 里拿不到 arg[1]，会去读 stdin）。
          # 循环跑完所有文件，不是只报第一个。
          if ! err=$(luajit -b "$f" /dev/null 2>&1); then
            printf '✗ %s\n    %s\n' "$f" "$err"
            fail=1
          fi
        done < <(find ${luaTrees} -name '*.lua' -print0)

        if [ "$fail" -ne 0 ]; then
          echo
          echo "Lua 语法检查失败：上面每个 ✗ 都是一个无法编译的文件（nix 构建不会发现它们）。" >&2
          exit 1
        fi
        echo "Lua 语法检查通过：$total 个文件"
        touch $out
      '';

      checks.neovim-smoke = pkgs.runCommand "neovim-smoke" {
        # 依赖 wrapper 本身。`nix flake check` 里各机器 toplevel 已经含它
        # （modules/scene/base.nix 每个场景都装 neovim），所以不额外增加构建时间。
        nvim = self'.packages.neovim;
      } ''
        # HOME 必须手动指到可写目录：nix 给 builder 的不是「改好了的 home」，而是把
        # HOME 设成 /homeless-shelter（只读）。实测 `runCommand` 里的环境：
        #   HOME=/homeless-shelter  TMPDIR=$NIX_BUILD_TOP  （XDG_* 一个都没有）
        # 不改的话 nvim 启动第一步就挂：
        #   E739: Cannot create directory /homeless-shelter: read-only file system
        # （很多包的 build 脚本里那句 `export HOME=$TMPDIR` 就是消这个。）
        export HOME=$TMPDIR/home
        # XDG_* 在 builder 环境里本来就不存在，这几行是冗余保险：让 stdpath('*') 的落点
        # 不依赖 nvim/nixpkgs 以后对 HOME 的处理。真正必要的是本地手工复现时——
        # 交互 shell 里 XDG_DATA_HOME 指向真实 ~/.local/share，nvim 会绕过改过的 HOME
        # 直接写到真实目录（mini.sessions 就干这事）。
        export XDG_CONFIG_HOME=$TMPDIR/config
        export XDG_DATA_HOME=$TMPDIR/data
        export XDG_STATE_HOME=$TMPDIR/state
        export XDG_CACHE_HOME=$TMPDIR/cache
        mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
        cd "$TMPDIR"

        # 判定方式参考 nixpkgs 的 neovim 插件检查：neovim-require-check-hook.sh 里也是
        # `export HOME="$TMPDIR"`；vim-command-check-hook.sh 用 `cquit 0/1`，即把结论做成
        # 退出码，而不是在 bash 里猜文本。这里同理：启动完进 nvim 扫 `:messages`，命中
        # 错误行就 `cq 1`。必须用 `-c`（启动之后才跑），启动期错误（VIMINIT 里的）此时
        # 已经进了 messages。
        #
        # 为什么不学它用 `-es`：实测这条对我们无效——配置是通过 VIMINIT 加载的，
        # nvim 把它当「启动期错误」，`-es --headless +qa` 的退出码照样是 0。
        cat > check.lua <<'LUA'
local bad
local seen = vim.fn.execute("messages")
for line in seen:gmatch("[^\n]+") do
  if
    line:match("^Error in ")
    or line:match("^Error detected while processing")
    or line:match("^E%d+: ")
  then
    bad = line
    break
  end
end
if bad then
  io.stderr:write("startup error: " .. bad .. "\n")
  vim.cmd("cq 1")
end
LUA

        set +e
        "$nvim/bin/nvim" --headless -c "luafile $TMPDIR/check.lua" +qa >startup.out 2>startup.err
        status=$?
        set -e

        echo "nvim 退出码：$status"
        cat startup.err

        # 裸的 `nvim --headless +qa` 即使 init.lua 报错也以 0 退出（实测：
        # `Error in /tmp/bad.lua: E5112: Lua chunk: ... '}' expected near '='`，exit=0），
        # 所以只能靠 check.lua 里的 `cq 1` 把结论变成非零退出码。
        if [ "$status" -ne 0 ]; then
          echo >&2
          echo "neovim 能构建但起不来：看上面 stderr 和 check.lua 打印的第一个错误行。" >&2
          exit 1
        fi
        echo "neovim 启动冒烟测试通过"
        touch $out
      '';
    };
}
