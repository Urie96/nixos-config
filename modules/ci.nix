# 本仓库自身的 CI：main 分支部署 + 定时任务，由 home-server 上的 nixbot 执行
# （不是 NixOS 模块）。
#
# nixbot 在每次默认分支（main）构建成功后，从 flake 的 `herculesCI` 里发现
# `onPush.default.outputs.effects` 并按 `after` / `lock` 执行；`onSchedule` 里的
# 定时任务则被持久化，之后按 `when`（**UTC**）触发。每次运行都 checkout 默认分支
# 的最新 commit，所以这里的改动要先合进 main 才生效；PR 里改它不会给自己加任务。
#
# PR 上 effect 不会真的跑（`effects_on_pull_requests` 默认关），但 nixbot 会把它们的
# 依赖当作 "Effect checks" 构建一遍——所以部署 effect 意味着 PR 也会构建各机器的
# toplevel（正好等价于 `clan machines build`）。
#
# 内容：
#   onPush.default  deploy-<machine>  每次 main push 后把机器切到本 commit 的配置
#                                   （NixOS 用 runNixOS，mac-mini 用 runNixDarwin）
#   onPush.default  publish-<machine>
#                                   把「拉取式部署机器应该跑的 toplevel」写成
#                                   /var/lib/desired-state/<机器名>（纯文本 store path），
#                                   由 cache.lubui.com 静态发出，机器自己拉取并切换
#                                   （modules/features/pull-deploy.nix）
#   onSchedule      package-update    北京 02:00（18:00 UTC）跑一次 pkgs/updater：原地更新
#                                   pkgs/ 的包，提交后直接推 **daily**（不是 main：daily 上的 push 不跑部署
#                                   effect，只有下面那次 daily → main 的合入才会切机器，
#                                   见 daily-merge）。不走 PR，也就没有按包拆开的构建
#   onSchedule      flake-update      每周更新 flake.lock 里除 nixpkgs 之外的直接 input，开 PR 到 main
#   onSchedule      nixpkgs-update    每月更新 flake.lock 里的 nixpkgs，开 PR 到 main
#                                   （nixpkgs-unstable 每次 bump 都可能构建失败，单独放慢节奏）
#   onSchedule      daily-merge       每天晚上把 main 合回 daily，再开好 daily → main 的 PR
#
# GitHub 侧前提：
#   · App 权限 Contents: Write（effect 要 push）、Checks: Write（上报 check run）
#   · 仓库设置里允许 Allow auto-merge
#   · main 的 branch protection 把 `nixbot/nix-eval`、`nixbot/nix-build` 设为 required checks。
#     不要加 `nixbot/effects`：本次构建没有任何 effect 条目时它根本不会被上报
#     （effect_checks.enqueue_checks 在 names 为空时直接 return），而没上报过的
#     required check 会让 PR 永远停在 "Waiting for status to be reported"。
#   · **daily** 不需要 branch protection / required checks：package-update 是直接
#     push 到 daily 的，不存在「等检查」这一步；daily 上的 push 也不构建（nixbot
#     只构建默认分支和 PR）。当晚 daily → main 的那个 PR 才是唯一的门。
#   · 反过来，别给 daily 配 `effects_branches`：那会让每天的更新立刻触发部署。
{ self, ... }:
let
  pkgs = self.inputs.nixpkgs.legacyPackages.x86_64-linux;
  inherit (pkgs) lib;
  effects = self.inputs.nixbot.lib.effects { inherit pkgs; };
  inherit (effects)
    flakeUpdate
    mkEffect
    runNixDarwin
    runNixOS
    ;

  # pkgs/updater：nur-packages 搬过来时一起搬进来的包更新器，扫 pkgs/ 下每个带
  # `nix-update-args` 或 `update.py` 的目录。
  updater = self.packages.x86_64-linux.updater;

  # 目标地址覆盖：home-server 就是这个 effect 的宿主，走公网域名（NAT 回环）
  # 不如直接打本机回环可靠。
  destinationOverride = {
    home-server = "root@127.0.0.1";
  };

  # 自动部署的机器清单：从 clan inventory 推导，不单独维护。条件：
  #   · machineClass 匹配（nixos → runNixOS，darwin → runNixDarwin）
  #   · inventory 里有 deploy.targetHost
  #   · 没有设 `clan.core.deployment.requireExplicitUpdate = true`
  #     那个选项的语义就是「不总是在线 / 不在常规更新周期」，正好等于要从自动
  #     部署里排除的机器（tencent、ali、rpi4、nixos-desktop、work-macbook 都设了它）。
  # 想让某台机器加入/退出自动部署就改那个选项，不用动这里。
  configSetFor =
    class: if class == "darwin" then self.darwinConfigurations else self.nixosConfigurations;

  deployableFor =
    class:
    let
      configurations = configSetFor class;
    in
    lib.filterAttrs (
      name: machine:
      machine.machineClass == class
      && (machine.deploy.targetHost or null) != null
      && !configurations.${name}.config.clan.core.deployment.requireExplicitUpdate
    ) self.clan.inventory.machines;

  # 一次部署 = runNixOS / runNixDarwin effect：构建好的 toplevel 用
  # nix-copy-closure 推到目标机，再在那边 `nix-env -p <profile> --set` + 切换配置
  # （NixOS 是 `switch-to-configuration switch`，darwin 是 `darwin-rebuild activate`）。
  # SSH 私钥来自 nixbot 的 effects secrets JSON（见 modules/services/nixbot.nix），
  # 公钥已经写进各机器 root 的 authorized_keys
  # （modules/common/nixbot-deploy-target.nix）。
  #
  # darwin 的 toplevel 是 home-server 通过 nix.buildMachines 里的 mac-mini
  # remote builder 编出来的（aarch64-darwin 原生构建），不需要 qemu。
  mkDeploys =
    class: deploy:
    let
      configurations = configSetFor class;
    in
    lib.mapAttrs' (
      name: machine:
      lib.nameValuePair "deploy-${name}" (deploy {
        configuration = configurations.${name};
        ssh = {
          destination = destinationOverride.${name} or machine.deploy.targetHost;
          # 沙箱里每次都是全新的 $HOME，没有 known_hosts；首次连接接受并记住目标
          # 主机公钥。
          sshOptions = "-o StrictHostKeyChecking=accept-new";
        };
        # 每台机器一把锁：两次 push 的部署不会在目标机上交错执行切换。
        lock = "deploy-${name}";
        # 与 JSON 里 data.privateKey 对应的 secretsMap 名字。
        secretsMap.ssh = "deploy-ssh";
        # runNixDarwin 自己会写 effectScript，key 只能在 userSetupScript 里准备。
        userSetupScript = "writeSSHKey ssh";
        # toplevel 没变就不重跑：否则每次 push 都会对每台机器跑一遍切换。
        # 只看上一次**成功**的运行，失败的会在下次 push 重试。
        when.changed.toplevel = configurations.${name}.config.system.build.toplevel.outPath;
      })
    ) (deployableFor class);

  # 拉取式部署：每台机器一个 effect（返回 `{ publish-<机器名> = effect; }`，方便和
  # 上面的 deploy-* 一起 `//` 起来），把「它应该跑的 toplevel」写成
  # /var/lib/desired-state/<机器名>（**纯文本**，内容就是 store path，
  # 客户端 curl 出来直接当路径用，不需要解析）。cache.lubui.com 上的 nginx 把
  # 这个目录静态发出去，机器自己定时拉取、比较、拉闭包并激活
  # （客户端见 modules/features/pull-deploy.nix）。
  #
  # 写盘目录来自 services.nixbot.effects.mountables（modules/services/nixbot.nix），
  # 只有默认分支的 effect 才拿得到。客户端可能在任意时刻读这个文件，所以先写临时
  # 文件再 mv，避免读到半个路径。
  #
  # 刻意不设 `after`：不等局域网机器的 deploy-* 成功，merge 进 main 就放行。
  mkPull = name: drv: {
    "publish-${name}" = mkEffect {
      name = "desired-state-${name}";
      __hci_effect_mounts = builtins.toJSON {
        "/var/lib/desired-state" = "desired-state";
      };
      # 这台机器的 toplevel 没变就不重写（只看上一次**成功**的运行）。
      when.changed.toplevel = "${drv}";
      effectScript = ''
        set -euo pipefail
        dir=/var/lib/desired-state
        printf '%s\n' '${drv}' > "$dir/.${name}.new"
        mv -f "$dir/.${name}.new" "$dir/${name}"
      '';
    };
  };
in
{
  flake.herculesCI =
    { primaryRepo, ... }:
    let
      ownerRepo = "${primaryRepo.owner}/${primaryRepo.name}";
    in
    {
      # ── 部署：默认分支 push 成功后把每台机器切到本次 commit ──────────────
      #
      # 注意 home-server 是 nixbot 自己所在的机器：switch 如果改动到 nixbot.service
      # （或它的依赖）会把跑 effect 的进程一起重启，这次 effect 会显示失败但配置其实
      # 已经生效；下一次 push 会重跑一遍（switch 无事可做）并记成成功。
      onPush.default.outputs.effects =
        mkDeploys "nixos" runNixOS
        // mkDeploys "darwin" runNixDarwin
        # 拉取式部署：不在局域网、没有公网 IP 的机器。目录名就是 desired-state
        # 下的文件名，必须和客户端 modules/features/pull-deploy.nix 里的
        # pullDeploy.machine 一致。
        // mkPull "devbox" self.legacyPackages.x86_64-linux.systemConfigs.devbox
        // mkPull "work-macbook" self.darwinConfigurations.work-macbook.config.system.build.toplevel
        // mkPull "nix-on-droid" self.legacyPackages.aarch64-linux.nixOnDroidConfigurations.default.activationPackage;

      # ── 任务 0：每天更新 pkgs/ 里的包（原地更新，直接推 daily）───────────
      #
      # 落到 daily 而不是 main：`onPush.default` 只在**默认分支** push 后跑，所以
      # 这里的每次更新都不会切机器；它们等到每天一次的 daily-merge 合进 main 时
      # 才跟着部署（否则一个包一次全机器部署，太重）。
      #
      # 刻意不走 PR：daily 不部署，验证点本来就是当晚 daily → main 的那个 PR，再给
      # 每个包开一个 PR 只是多 N 次全量构建 + 一套 auto-merge 设置。代价是没有单包
      # 隔离——某次更新编不过时，当晚的 nightly PR 会红，需要在 daily 上 revert 那一
      # 行版本号（`git log -1 --stat` 就能看出是哪个包）。
      #
      # 一天只跑一次（北京 02:00），离同一天凌晨 04:30 的 daily-merge 还有 2.5h：
      # 足够跑完一轮（updater 是原地改 + 一次 push，不建 PR、不用等构建），又保证
      # 当天的更新当天就能跟着 nightly 一起进 main。
      onSchedule.package-update = {
        # 18:00 UTC = 北京 02:00（UTC+8，无夏令时）。nixbot 的 when 一律按 UTC 解。
        # 分钟不写，nixbot 按任务名算一个固定的伪随机分钟（:36），避免整点撞车。
        when.hour = [ 18 ];
        outputs.effects.update = mkEffect {
          name = "package-update";
          # 两次运行会互相踩工作区和 git push，用锁串起来。
          lock = "package-update";
          # 可写克隆（/build/checkout，origin 里带 App token）：commit/push 不需要
          # 额外 secret。
          checkout = true;
          # 不需要 secretsMap：这里不建 PR，push 用的是 nixbot 给可写克隆配好的
          # origin URL（里面已经带了 App token）。
          inputs = [
            pkgs.git
            pkgs.nix
            updater
          ];
          effectScript = ''
            set -euo pipefail
            # 不需要 gh / GH_TOKEN：这里不建 PR，push 走 origin 的 token URL。
            # effect 沙箱里没有系统 nix.conf，flake 相关命令要显式打开。
            export NIX_CONFIG="experimental-features = nix-command flakes"
            cd "$NIXBOT_EFFECT_CHECKOUT"

            git config user.name nixbot
            git config user.email nixbot@localhost

            # 检出是从 nixbot 的 blobless 镜像**本地** clone 出来的，
            # remote.origin.promisor / partialclonefilter 不会跟过来；checkout 一个
            # 没 materialize 过的 daily 时，git 缺 blob 只打两条「unable to read
            # sha1 file / invalid object」然后**返回 0**，把文件从索引和工作区删掉
            # （详见本文件 daily-merge 里的长注释）。标记成 partial clone 后，缺
            # blob 会去 origin 按需补拉。
            git config remote.origin.promisor true
            git config remote.origin.partialclonefilter blob:none

            # 必须在 daily 的最新 tip 上改：检出的 HEAD 是默认分支，main 的 tip 不是
            # daily 的祖先（nightly 以合并提交把 daily 合进 main），直接在它上面
            # commit 再 push 到 daily 会被拒（非快进）。
            git fetch --quiet --prune origin
            git checkout --quiet -B daily "origin/daily"
            if [ -n "$(git status --porcelain)" ]; then
              echo "❌ 检出 daily 后工作区不干净，本地对象库可能不全：" >&2
              git --no-pager status --short >&2
              exit 1
            fi

            # --all-systems：只发布在 aarch64-darwin 的包（kitty、tinycast）也尝试
            #   更新；nix-update 用「构建固定输出 src」取 hash，会派给 mac-mini。
            # 单个包失败不该让整轮更新白跑，所以放在 if 里（errexit 对条件不生效），
            # 后面照常提交其余成功的更新。
            if ! ${lib.getExe updater} --all-systems; then
              echo "::warning::部分包更新失败（见上面的日志），本轮只提交成功的部分"
            fi

            git add -A
            if git diff --cached --quiet; then
              echo "今天没有上游更新"
              exit 0
            fi

            # 提交信息里带上这轮动过的包，方便第二天 nightly PR 红了之后回查/定点 revert。
            # pipefail 下 grep 没匹配就会让赋值失败、把整个 effect 中断，所以兜一个空值。
            pkgs_changed=$(
              git diff --cached --name-only | grep '^pkgs/' | cut -d/ -f2 | sort -u | tr '\n' ' ' || true
            )
            git commit --quiet -m "pkgs: 上游更新 $(date -u +%F)" \
              -m "更新包：''${pkgs_changed:-（未识别）}"
            git push --quiet origin daily
            echo "已把 ''${pkgs_changed} 的更新推到 daily"
          '';
        };
      };
      # ── 任务 2：每周更新 input（nixpkgs 除外，见下面的任务 2b）────────
      onSchedule.flake-update = {
        when = {
          dayOfWeek = [ "Sat" ];
          hour = [ 21 ];
        };
        outputs.effects.update = flakeUpdate {
          inherit (primaryRepo) forgeType;
          updateBranch = "flake-update";
          # 每周先把分支 reset 到当前 main，再跑 `nix flake update`。
          # 不设 baseMergeBranch 时 effect 不会跟 main 同步（nixbot-flake-update.py:
          # `method = baseMergeMethod if baseMergeBranch else None`），分支一直停在创建
          # 时的那个 commit 上；而 main 侧的 `flake.lock`: Update PR 同时在改同一批
          # input，两边 lock 的 narHash/rev 逐行不同 → git 合不动，PR 会以
          # `merge of <sha> conflicts with base branch:` 失败（冲突文件只有 flake.lock）。
          # 用 reset 而不是默认的 merge / rebase：这个分支归 nixbot 所有，merge 和
          # rebase 都会在 lock 已经分岔时再次撞上同一批冲突（而 effect 里没人能解冲突），
          # reset 是 `checkout -B flake-update main` + force push，结果确定且永远可合。
          # 代价：分支上非 nixbot 的提交会被丢弃。
          baseMergeBranch = "main";
          baseMergeMethod = "reset";
          commitSummary = "flake.lock: update";
          # 等 required checks 通过后由 GitHub 自己 squash 合并；
          # 只在 github / gitea 上有效。
          autoMergeMethod = "squash";
          # nixpkgs 单独按月更新（任务 2b）；nixpkgs-stable 是刻意钉住的稳定版，
          # 升级 nixos-26.11 → 下一个稳定版时手动改 URL 并单独更新。
          excludeInputs = [
            "nixpkgs-stable"
            "nixpkgs"
          ];
          # perInput = true;
        };
      };

      # ── 任务 2b：每月更新 nixpkgs ─────────────────────────────────────
      # nixpkgs-unstable 每周跟进太频繁：一次 bump 就换掉几千个包，构建/行为
      # 出错时往往还没等到下一个修复就又被下一次更新覆盖，PR 基本没法收敛。
      # 所以只留 `nix flake update nixpkgs`（其余 input 都 follows = "nixpkgs"，
      # 这一条就够了），每月 1 号（UTC）跑一次。
      # 用独立分支和独立 PR：两条 schedule 各改 flake.lock 里不同的节点，
      # 各自先 reset 到当前 main 再更新，所以 PR 里只含自己那部分 diff，
      # 无论先合哪个都不会撞上另一条的改动。
      onSchedule.nixpkgs-update = {
        when = {
          dayOfMonth = [ 1 ];
          hour = [ 21 ];
        };
        outputs.effects.update = flakeUpdate {
          inherit (primaryRepo) forgeType;
          updateBranch = "nixpkgs-update";
          # 只更新这一个 input；`nix flake update nixpkgs` 不会动其它节点。
          inputs = [ "nixpkgs" ];
          baseMergeBranch = "main";
          baseMergeMethod = "reset";
          commitSummary = "flake.lock: update nixpkgs";
          autoMergeMethod = "squash";
        };
      };

      # ── 任务 1：每天晚上 daily → main ─────────────────────────────────
      onSchedule.daily-merge = {
        when = {
          hour = [ 20 ];
        };
        outputs.effects.pr = mkEffect {
          name = "daily-to-main";
          # 合并 + push 需要可写的克隆：nixbot 把仓库 clone 到 /build/checkout
          # （也就是 cwd，并导出为 $NIXBOT_EFFECT_CHECKOUT），origin 指向带
          # GitHub App token 的 URL，所以 git push 不用额外 secret。
          # 注意它是 detached HEAD、没有本地分支、没有 committer 身份。
          checkout = true;
          inputs = [
            pkgs.gh
            pkgs.git
          ];
          # { type = "GitToken"; } = 本次运行的 forge token，在脚本里以
          # {"data":{"token":...}} 的形式出现，用 readSecretString 取。
          secretsMap.token = {
            type = "GitToken";
          };
          effectScript = ''
            set -euo pipefail
            export GH_TOKEN="$(readSecretString token .token)"
            cd "$NIXBOT_EFFECT_CHECKOUT"

            # effect 克隆没有 committer 身份，merge 提交需要自己配
            git config user.name nixbot
            git config user.email nixbot@localhost

            repo=${ownerRepo}
            base=main
            dev=daily
            git fetch --quiet --prune origin

            # nixbot 的中心镜像本身是 blobless partial clone
            # （clone --bare --filter=blob:none），每次 effect 的检出却是从这个
            # 镜像 **本地路径** clone 出来的，而 git 不会把
            # remote.origin.promisor / partialclonefilter 带到新克隆里：结果这个
            # 检出看着普通，对象库里却只有镜像 materialize 过的那部分 blob。
            # 于是在里面 checkout 一个没被检出过的提交（比如 origin/daily 相对
            # 本次运行的 main 改动过的 modules/checks.nix）时，git 只会打两条
            # 「unable to read sha1 file / invalid object」然后**返回 0**，把这
            # 些文件从索引和工作区里删掉；接着 git merge 内部要跑
            # `git stash create`，就会以「Cannot save the current index state」
            # 「fatal: stash failed」失败，看上去像是冲突，其实一个冲突文件都没有。
            # 这里把检出标记成 partial clone，git 缺 blob 时就会去 origin
            # （nixbot 已把它换成带 token 的 forge URL）按需补拉。
            git config remote.origin.promisor true
            git config remote.origin.partialclonefilter blob:none

            # ── 1) 先把 main 合回 daily ──────────────────────────────
            # 只落在 main 上的提交（每周 flake-update / 每月 nixpkgs-update 的
            # flake.lock）如果不带回 daily，每晚的 daily → main 就会用 daily 的
            # 旧 lock 覆盖它或者直接冲突。
            # 用默认 merge（允许 fast-forward）：daily 只是落后于 main 时直接
            # 快进，不会为「没有内容变化」留一个合并提交。
            git checkout --quiet -B "$dev" "origin/$dev"
            # 上面这条在缺 blob 时只打错误、仍返回 0（见上），工作区因此不干净时
            # 直接停下，别把问题拖成后面那句「合并冲突」。
            if [ -n "$(git status --porcelain)" ]; then
              echo "❌ 检出 $dev 后工作区不干净，本地对象库可能不全：" >&2
              git --no-pager status --short >&2
              exit 1
            fi
            if ! git merge --no-edit \
              -m "chore: merge $base into $dev" "origin/$base"; then
              if [ -n "$(git --no-pager diff --name-only --diff-filter=U)" ]; then
                echo "❌ $base → $dev 合并冲突，需要手动解决：" >&2
                git --no-pager diff --name-only --diff-filter=U >&2
              else
                echo "❌ $base → $dev 合并失败，但没有冲突文件" >&2
                echo "   （本地对象库不全或工作区不干净，不是内容冲突）" >&2
                git --no-pager status --short >&2
              fi
              exit 1
            fi
            if [ "$(git rev-parse HEAD)" != "$(git rev-parse "origin/$dev")" ]; then
              git push --quiet origin "$dev"
              echo "已把 $base 合回 $dev"
            fi

            # ── 2) 和 main 内容一致就不建 PR ─────────────────────────
            # 不能数提交：主线上的合并提交本身就让 daily 比 main「多」一个
            # commit，但两边 tree 完全一样，这种 PR 在 GitHub 上是空 diff。
            if git diff --quiet "origin/$base" "$dev"; then
              echo "$dev 与 $base 内容一致，没有可合并的改动，跳过"
              # 之前跑出来的空 PR 顺手关掉，别让它挂着 auto-merge
              if [ "$(gh pr list --repo "$repo" --base "$base" --head "$dev" \
                --state open --json number --jq length)" -gt 0 ]; then
                echo "关闭没有 diff 的旧 PR"
                gh pr close "$dev" --repo "$repo" \
                  --comment "$dev 与 $base 内容已一致，自动关闭。"
              fi
              exit 0
            fi

            # ── 3) 同一时间只留一个 PR ───────────────────────────────
            if [ "$(gh pr list --repo "$repo" --base "$base" --head "$dev" \
              --state open --json number --jq length)" -eq 0 ]; then
              gh pr create --repo "$repo" \
                --base "$base" --head "$dev" \
                --title "chore: $dev → $base ($(date -u +%F))" \
                --body "由 nixbot 定时任务创建，检查通过后自动合并。"
            fi

            # ── 4) 只 arm auto-merge，合并交给 GitHub 等 required checks ──
            # 放在 push 之后：head 变化时 GitHub 可能把 auto-merge 关掉。
            # 用 --merge：main 会以合并提交包含 daily 的那些提交，第二天第 1 步
            # 就退化成纯快进（Already up to date），既不会产生空 PR，也不会有
            # 「squash 后的调和合并」。但这要求仓库设置里 Allow merge commits。
            if [ "$(gh pr view --repo "$repo" "$dev" \
              --json autoMergeRequest --jq '.autoMergeRequest != null')" != "true" ]; then
              gh pr merge --repo "$repo" "$dev" --auto --merge
            fi
          '';
        };
      };
    };
}
