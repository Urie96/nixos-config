# 更新 npm 全局包（内网 registry），并把包自带的 agent skill 链到
# ~/.agents/skills。由 modules/machines/devbox.nix 的 npm-globals.service 调用
# （user timer 每天跑一次），不要直接调用：node/npm 的 PATH 由那边给定。
#
# 加新包：在文件末尾加一行 `update_pkg <包名> <registry> [<skill 名>]`。
#
# --ignore-scripts 是故意的：bytedcli 的 postinstall 会跑 `bytedcli self skill
# update --global`，把 ~/.agents/skills/bytedcli 重新写成一个实体目录，和下面的
# 软链打架（npm 11 默认也不跑 install 脚本，显式写出来只是不刷那个警告）。
# ark-cli 的 postinstall 会跑交互式的 `byted-arkcli +connect --ask`
# （装它自己的 skills），timer 里没终端，所以也跳过；要用它的 skills 手动跑
#   byted-arkcli +connect
# 两个包的 CLI 本身都不依赖 postinstall（已实测：跳过脚本后 `--version` 正常）。
#
# 全局前缀是 ~/.npmrc 的 `prefix=~/.npm-global`（由 modules/home/home.nix 声明），
# 所以装出来的包在 `npm root -g`（= ~/.npm-global/lib/node_modules）下面，路径
# 稳定、不用像 pnpm 那样猜 hash 目录。

set -u

# 不读环境：timer 的父进程是 systemd --user，读 ~/.npmrc 靠的是 $HOME，不是 shell。
cd "$HOME" || exit 1

failed=0

# update_pkg <包名> <registry> [<skill 名>]
#   给了 skill 名就把包内 skills/<skill 名> 链到 ~/.agents/skills/<skill 名>。
#   bytedcli 包里 skills/ 下有近 300 个平级原子能力目录，只有 skills/bytedcli 是
#   聚合入口（它再引用 references/subskills/*），所以只链那一个。
update_pkg() {
  local pkg="$1" registry="$2" skill="${3:-}" src dst root

  echo "── $pkg ($registry)"
  if ! npm install -g "$pkg@latest" --registry "$registry" --ignore-scripts; then
    # 装失败不动已有的软链：旧目录还在，链接仍然有效。
    echo "$pkg: npm install 失败，保留现有版本和 skill 链接" >&2
    failed=1
    return
  fi

  [ -n "$skill" ] || return 0

  if ! root=$(npm root -g 2>/dev/null) || [ -z "$root" ]; then
    echo "$pkg: 拿不到 npm root -g" >&2
    failed=1
    return
  fi

  src="$root/$pkg/skills/$skill"
  if [ ! -d "$src" ]; then
    echo "$pkg: 包里没有 skills/$skill（布局变了？跳过建链）" >&2
    failed=1
    return
  fi

  dst="$HOME/.agents/skills/$skill"
  mkdir -p "$(dirname "$dst")"
  # 已存在且不是软链：早期手工装出来的拷贝（或别的工具写的实体目录），先挪开
  # 再建链（就一份 .bak，重复运行只保留最后一次的）。
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then
    rm -rf "$dst.bak"
    mv "$dst" "$dst.bak"
    echo "$dst 不是软链，已挪到 $dst.bak"
  fi
  ln -sfn "$src" "$dst"
  echo "$dst -> $src"
}

update_pkg @bytedance-dev/bytedcli https://bnpm.byted.org bytedcli
update_pkg @byted-aml/ark-cli https://bnpm.byted.org

exit "$failed"
