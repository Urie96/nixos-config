# 添加或修改包

`pkgs/<name>/` 里的每个目录是一个包，由 `pkgs/default.nix` 汇总，`modules/packages.nix` 导出成
`flake.packages.<system>.<name>`。这些包原来在 `github:Urie96/nur-packages`（已归档并整体搬进来），
目录布局和 `pkgs/updater` 都沿用那边的约定。

## 三条硬约束

1. **不要放进 `modules/`**。`flake.nix` 用 `import-tree ./modules` 导入 `modules/` 下**每个** `.nix`，
   包定义会被当成 flake-parts 模块 eval 而直接炸。所以包在仓库根的 `pkgs/`。
2. **目录名 == attr 名**。`pkgs/updater` 按目录名找 `packages.<system>.<name>`，`nix-update` 也只认
   `#packages.<system>.<name>` 这个 attr 路径。`pkgs/default.nix` 里 `foo = pkgs.callPackage ./foo { };`
   的变量名和目录名必须一致。
3. **一律用 `nixpkgs-stable` 构建**（= nixos-26.11），不是 perSystem 那份 unstable 的 `pkgs`。
   这样包只跟「手动推进 `nixpkgs-stable`」一起重编，不会被每周的 `flake.lock` 更新触发全量重编译
   （`modules/ci.nix` 的 `flake-update` 也排除了 `nixpkgs` / `nixpkgs-stable`）。
   代价是机器（unstable）和包（stable）各一套 stdenv，这是刻意的。

## 加一个包

```bash
mkdir -p pkgs/foo
$EDITOR pkgs/foo/default.nix     # 顶层写 version / src / hash 字面量，nix-update 才好改
$EDITOR pkgs/default.nix         # 加一行： foo = pkgs.callPackage ./foo { };
git add pkgs/foo                 # 不 add 就不在 flake 源里，build 会报 does not provide attribute
nix build .#foo
```

自动更新二选一（`pkgs/updater` 扫 `pkgs/<name>/` 下的文件决定用哪种方式）：

- `nix-update-args`：内容原样追加给 `nix-update`，例如 `--version=branch`；
- `update.py`：自定义流程，提供 `def main()`；配套的 `srcs.json` 用来存版本号（PR 标题要用）。

跨平台的包仍要写清楚平台（决定 `packages.<system>` 在哪些系统出现、updater 在哪个系统更新它）：

```nix
meta.platforms = lib.platforms.darwin;   # 或 platforms = [ "aarch64-darwin" ]
```

`packages.<system>` 用 `meta.availableOn` 过滤，`pkgs/updater` 也靠这个集合判断「这个包发布在哪个
system」（`--all-systems` 时才会去更新别的架构的包）。

## 从模块里取包

- onboarding 里最常用的是 `self'.packages.<name>`（per-system 视图）：NixOS / nix-darwin / Home
  Manager 模块都通过 `specialArgs` 拿到 `self'`（见 `modules/lib.nix`、`modules/home/home.nix`）。
  习惯上先 `let nur = self'.packages; in`，下文再 `nur.foo`。
- 不是 derivation 的东西（`skills`、`piExtensions` 这类 attrset，以及别的平台才有的包）在
  `legacyPackages`：`self.legacyPackages.<system>.skills`。
- wrapper 模块（`flake.wrappers.<name>`）里没有 per-system 视图，用
  `self.packages.${pkgs.stdenv.hostPlatform.system}.<name>`。

**命名冲突**：nix-wrapper-modules 会把每个 wrapper 也导出成 `packages.<system>.<name>`。如果和包名撞车，
在 `modules/packages.nix` 里用 `wrappers.packages.<name> = true` 把 wrapper 那份摘掉（`hacbrewpacklz`
就是这样，让 `packages.hacbrewpacklz` 指向上游包）。wrapper 本身仍在 `flake.wrappers.<name>`。

## 更新流水线

- CI（home-server 上的 nixbot）每天北京 02:00（18:00 UTC）跑 `pkgs/updater`：把 `pkgs/` 里有上游更新的包**原地**
  更新，一个 commit 提交后**直接推 `daily`**，并在提交信息里列出这轮动过的包。
- 刻意不推 `main`、也不走 PR：部署 effect 只挂在默认分支的 push 上，所以推 daily 不会切任何机器；
  这些更新等到每天一次的 `daily → main` 合入时才跟着部署（见 `modules/ci.nix`）。不走 PR 是因为
  daily 本身不部署、验证点本来就是当晚那个 nightly PR，再按包开 PR 只是多 N 次全量构建。
- 代价：没有单包隔离。某个包更新后编译不过时，当晚的 `daily → main` PR 会红，需要回查
  `git log -1 --stat` 找到那个包并在 daily 上 revert 那一行版本号。
- 本地试（在仓库根跑；不带 `--pr` 的默认模式就是原地修改工作区）：

  ```bash
  nix run .#updater -- --list                 # 看哪些目录会被更新
  nix run .#updater -- --dry-run -p foo       # 只跑一个包的更新流程（不提交）
  nix run .#updater -- --all-systems          # 就是 CI 跑的那一条
  nix run .#updater -- --pr --base daily      # 想单独走 PR 时用（CI 不这么做）
  ```

## 验证

```bash
nix build .#foo                                    # 单包
nix eval .#packages.x86_64-linux --apply builtins.attrNames   # 名字对不对
nix eval .#checks.x86_64-linux --apply builtins.attrNames     # 机器 toplevel 的构建清单
nix flake check --no-build --all-systems           # 只求值，不构建
```

`checks.<system>` **不再**按包铺开：只有 `modules/checks.nix` 里显式列出的机器 toplevel
（以及 `modules/wrappers/neovim/checks.nix` 里的两个 wrapper check）。包本身只要被某台机器用到，
就会作为机器闭包的一部分被 nixbot 构建；没被任何机器用到的包（以及某个包在没部署它的系统上）
不会被构建。所以新增/更新一个包时，`nix build .#foo` 的本地验证比等 CI 更重要。
