## 本机环境

- 这是一台用 Nix 配置的机器，配置源码在 `~/nixos-config`（https://github.com/urie96/nixos-config）。

## 查找文件

- 不要 `find /` 全盘扫描：慢，且会命中 `/nix/store`、`/proc` 造成大量无关输出和报错。
- 在当前项目找文件用 `rg --files <dir>` 或 `fd <pattern> <dir>`，始终给出明确范围，而不是 `/`。
- Nix 源码/依赖：
  - 先确认目录里有 `flake.nix`，再用
    `nix eval --raw --impure --expr '(builtins.getFlake (toString ./.)).inputs.<name>.outPath'`
  - 已有输入名可用 `nix flake metadata --json` 查看，避免猜 `<name>`。
- Go 第三方依赖源码：`go list -m -f '{{.Dir}}' <module>`（需在有 `go.mod` 的模块内、依赖已下载）；
  列出全部依赖用 `go list -m -f '{{.Path}} {{.Dir}}' all`；标准库在 `$(go env GOROOT)/src`。
- 查某个命令的真实定义：先 `type -a <cmd>`；若结果是 wrapper 脚本（Nix 里常见），再用 read 读取它输出的那个路径，不要靠猜。

## 缺少工具时

- 需要的命令不在 `PATH` 里，优先用 Nix 临时获取（`nix shell nixpkgs#<pkg> -c <cmd>`），不要因此改配置，也不要 `curl | bash` 或全局 pip 安装。
