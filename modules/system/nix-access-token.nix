{
  self,
  lib,
  ...
}:
let
  # GitHub 的 api.github.com 对匿名请求按出口 IP 限流（`nix flake update` 解析
  # `github:` 输入时就撞上 403）。nix.conf 没有 `access-tokens-file` 这种选项
  # （NixOS/nix#6536 还开着），只能用 `!include` 引一个文件；而这个文件必须能被
  # **跑 nix 的普通用户**读到（flake input 是 client 进程自己拉的），所以不能直接
  # 部署成 0400 root。
  #
  # 做法：token 由 clan vars 管（sops 加密、随仓库走），sops-nix 把它渲染成一行
  # `access-tokens = ...` 的 include 文件，权限给到本机的管理员组。
  generatorName = "nix-access-tokens";

  # prompt 落成的 var 文件名，内容就是 token 本身。
  tokenFile = "github-token";

  # 渲染出的 include 文件名（也是 /run/secrets/rendered/<name>）。
  renderedFile = "nix-access-tokens.conf";

  # clan 的共享生成器把 secret 放在 vars/shared/<generator>/<file>，
  # sops.secrets 里的 key 就是这个名字。
  tokenSecret = "vars/shared/${generatorName}/${tokenFile}";

  # 生成器声明本身。NixOS / darwin 机器通过 mkAccessToken 的 imports 引入，
  # devbox 的 sysModules 分支（本文件末尾）也 import 这一份 —— 非 clan 机器只有
  # 声明 generator 才能当 recipient，而共享 generator 的定义必须每处完全一致，
  # 所以只能有一份。
  #
  # 为什么用 prompt 而不是 script：token 是人从 GitHub 上生成的，没法派生。
  # type = hidden 让输入不回显；persist = true 把值存进 vars/（sops 加密、
  # 提交进 git），之后部署复用，不用每台机器再输一遍。
  varsModule = {
    clan.core.vars.generators.${generatorName} = {
      # 同一个 GitHub 账号的 token，所有机器共用一份。
      share = true;
      prompts.${tokenFile} = {
        type = "hidden";
        persist = true;
        description = "GitHub PAT（不需要任何 scope，只用来抬高 api.github.com 的匿名限额）";
      };
    };
  };

  # 两端共用的模块体。permissions 是 sops 模板文件（include 进 nix.conf 的那份）
  # 的 mode/group。
  mkAccessToken =
    permissions:
    { config, ... }:
    let
      # token 还没生成时 clan 不会声明这个 sops secret，此时整个模块保持沉默，
      # 机器照旧用匿名限额，不会把 eval 打挂。
      hasToken = config.sops.secrets ? ${tokenSecret};
    in
    {
      # 生成器定义抽成下面的 varsModule，四个使用方（nixos / darwin / devbox 的
      # sysModules）都 import 同一份 —— 定义必须完全一致，clan CLI 会对比共享
      # 生成器的 share/dependencies/prompts/validationHash/files，漂了直接报错。
      imports = [ varsModule ];

      sops.templates.${renderedFile} = lib.mkIf hasToken (
        {
          content = ''
            access-tokens = github.com=${config.sops.placeholder.${tokenSecret}}
          '';
        }
        // permissions
      );

      # `!` 前缀：文件不存在时不报错（首次 activation 时 sops 还没解出文件，
      # nix.conf 的校验不能因此失败）。
      nix.extraOptions = lib.optionalString hasToken ''
        !include ${config.sops.templates.${renderedFile}.path}
      '';
    };
in
{
  # NixOS：root:wheel 0440。`wheel` 是本仓库所有机器上的管理员组，主用户本来就在
  # 里面（inventory 的 urie-user 角色加的），不用建组也不用重新登录。
  # sops-nix 的 /run/secrets.d/<n>/ 和 rendered/ 目录是 0751（others 只有 x），
  # 组外用户连目录都进不去。
  flake.nixosModules.nix-access-token = mkAccessToken {
    mode = "0440";
    group = "wheel";
  };

  # darwin：macOS 上 root 组是 wheel，主用户不在里面；普通用户的主组是 staff，
  # 给 staff 0440 就行（root 自己读得到，不依赖 owner 查 users.users）。
  flake.darwinModules.nix-access-token = mkAccessToken {
    mode = "0440";
    group = "staff";
  };

  # ── system-manager（devbox）─────────────────────────────────────────────
  # devbox 也用同一个 GitHub token：生成端 import varModule（和真机器同一份，
  # 这样 devbox 的假机器把 generators 搬进 clan 后它就是 recipient）；
  # sops.secrets 由 modules/machines/devbox/default.nix 的 helper 统一声明，
  # 这里只引 placeholder。
  #
  # 用共享组而不是给主用户：gitea runner 是 DynamicUser（运行时才分配 uid/gid），
  # 只能通过 SupplementaryGroups 加入静态组。
  flake.sysModules.nix-access-token =
    { config, ... }:
    let
      devboxTokenSecret = "vars/shared/${generatorName}/${tokenFile}";
    in
    {
      imports = [ varsModule ];

      # nix.conf 没有 `access-tokens-file`（NixOS/nix#6536 还开着），只能 !include
      # 一个文件；而这份文件必须能被跑 nix 的普通用户读到，所以给静态组 nix-tokens
      # 0440，而不是 0400 root。
      nix.extraOptions = ''
        !include ${config.sops.templates.${renderedFile}.path}
      '';

      users.groups.nix-tokens = { };
      users.users.${config.my.mainUser.name}.extraGroups = [ "nix-tokens" ];

      sops.templates.${renderedFile} = {
        mode = "0440";
        group = "nix-tokens";
        content = ''
          access-tokens = github.com=${config.sops.placeholder.${devboxTokenSecret}}
        '';
      };
    };

  # ── nix-on-droid ───────────────────────────────────────────────────────
  # droid 的 sops 选项在 Home Manager 里（见 modules/features/droid-sops.nix），所以
  # 模板在 HM 里声明、`!include` 在 droid 层（nix-on-droid 的 `nix.extraOptions`
  # 落进 chroot 的 /etc/nix/nix.conf）。
  #
  # 和 NixOS/darwin 不同，这里不需要组：userMode 下文件就归 app 用户所有，而跑 nix 的
  # 也是同一个用户，0400 即可（HM 模板的默认 mode 就是 0400）。
  flake.droidModules.nix-access-token =
    { config, lib, ... }:
    let
      home = config.user.home;

      # 落点跟 api-keys / droid-sops 一致（HM 模板默认在 xdg.configHome 下，显式改到
      # state；droid 上没有可写的 /run、/var）。
      renderedPath = "${home}/.local/state/sops/secrets/rendered/${renderedFile}";

      # token 还没生成 / droid 还不是 recipient 时整个模块保持沉默，机器照旧用匿名
      # 限额（判断标准和 clan 一致：secret 目录下有 machines/nix-on-droid symlink）。
      hasToken = self.lib.clanVars.for "nix-on-droid" ? ${tokenSecret};
    in
    {
      # 生成端声明：共享 generator 的定义只能有一份（和 NixOS/darwin/devbox 同一份），
      # droid 的假机器会把它搬进 clan，于是 `clan vars fix nix-on-droid` 能把它加成
      # recipient。
      imports = [ varsModule ];

      home-manager.sharedModules = [
        (
          { config, ... }:
          {
            # sops.secrets 由 droid-sops.nix 统一声明（sopsSecretsFor "nix-on-droid"）。
            sops.templates.${renderedFile} = lib.mkIf hasToken {
              path = renderedPath;
              content = ''
                access-tokens = github.com=${config.sops.placeholder.${tokenSecret}}
              '';
            };
          }
        )
      ];

      # `!` 前缀：首次 activation 时 sops 还没解出文件，nix.conf 的校验不能因此失败。
      nix.extraOptions = lib.optionalString hasToken ''
        !include ${renderedPath}
      '';
    };
}
