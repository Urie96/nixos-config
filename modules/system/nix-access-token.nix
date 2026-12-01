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

  # 四个 class 共用的模块体。permissions 是渲染文件（include 进 nix.conf 的那份）
  # 的 mode/group：
  #   · NixOS：wheel 0440（/run/secrets.d 是 0751 root:keys，主用户本来在 wheel）
  #   · darwin：staff 0440（macOS 的 root 组是 wheel，主用户不在里面）
  #   · system-manager：nix-tokens 0440（gitea runner 是 DynamicUser，只能靠组读）
  #   · nix-on-droid：不给（文件在 $HOME 下，HM 模板默认 0400；droid-sops 转发时
  #     还会丢掉 owner/group）
  mkAccessToken =
    permissions:
    { config, ... }:
    let
      # token 还没生成时 clan 不会声明这个 sops secret（NixOS/darwin 按文件存在性
      # 过滤），此时整个模块保持沉默，机器照旧用匿名限额，不会把 eval 打挂。
      # devbox/droid 的 sops.secrets 是按 generator 声明派生的，这里恒为 true。
      hasToken = config.sops.secrets ? ${tokenSecret};
    in
    {
      # 生成器定义抽成上面的 varsModule，四个使用方都 import 同一份 —— 定义必须
      # 完全一致，clan CLI 会对比共享生成器的 share/dependencies/prompts/
      # validationHash/files，漂了直接报错。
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
  flake.nixosModules.nix-access-token = mkAccessToken {
    mode = "0440";
    group = "wheel";
  };

  flake.darwinModules.nix-access-token = mkAccessToken {
    mode = "0440";
    group = "staff";
  };

  # devbox 还要把这个静态组加给主用户（gitea runner 的 DynamicUser 靠
  # SupplementaryGroups 加入）。
  flake.sysModules.nix-access-token = {
    imports = [
      (mkAccessToken {
        mode = "0440";
        group = "nix-tokens";
      })
      (
        { config, ... }:
        {
          users.groups.nix-tokens = { };
          users.users.${config.my.mainUser.name}.extraGroups = [ "nix-tokens" ];
        }
      )
    ];
  };

  # droid 的 `config.sops` 由 modules/features/droid-sops.nix 提供（值透传给 HM
  # 渲染），`nix.extraOptions` 落进 chroot 的 /etc/nix/nix.conf。
  flake.droidModules.nix-access-token = mkAccessToken { };
}
