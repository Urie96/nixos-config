{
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
      # 生成器定义必须两端（nixos / darwin）完全一致：clan CLI 会对比共享生成器的
      # share/dependencies/prompts/validationHash/files，定义漂了直接报错。
      #
      # 为什么用 prompt 而不是 script：token 是人从 GitHub 上生成的，没法派生。
      # type = hidden 让输入不回显；persist = true 把值存进 vars/（sops 加密、
      # 提交进 git），之后部署复用，不用每台机器再输一遍。
      clan.core.vars.generators.${generatorName} = {
        # 同一个 GitHub 账号的 token，所有机器共用一份。
        share = true;
        prompts.${tokenFile} = {
          type = "hidden";
          persist = true;
          description = "GitHub PAT（不需要任何 scope，只用来抬高 api.github.com 的匿名限额）";
        };
      };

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
  # devbox 不是 clan 机器，没有 clan vars，所以这里单独走 sops.secrets：
  # token 存在 modules/machines/devbox/secrets.yaml 里。
  #
  # 用共享组而不是给主用户：gitea runner 是 DynamicUser（运行时才分配 uid/gid），
  # 只能通过 SupplementaryGroups 加入静态组。
  flake.sysModules.nix-access-token = { config, ... }: {
    sops.secrets = {
      github-token-rate-limit = { };
    };

    nix.extraOptions = ''
      !include ${config.sops.templates.nixAccessTokens.path}
    '';

    users.groups.nix-tokens = { };
    users.users.${config.my.mainUser.name}.extraGroups = [ "nix-tokens" ];

    sops.templates.nixAccessTokens = {
      mode = "0440";
      group = "nix-tokens";
      content = ''
        access-tokens = github.com=${config.sops.placeholder.github-token-rate-limit}
      '';
    };
  };
}
