{ self, ... }:
let
  # work 内网 Gitea（10.37.107.28:3000，和 home-server 的 git.lubui.com 不是一个
  # 实例，所以 token 不能复用 vars/shared/gitea-runner-token）的 runner 注册 token。
  #
  # devbox（system-manager，消费端在本文件下面的 sysModules 里）和 work-macbook
  # 用同一个 token，所以 share = true；两边 import 同一份声明，clan 会校验同名
  # generator 的元数据必须一致。值存在 vars/shared/gitea-runner-token-work/token，
  # 灌值：printf '%s' '<token>' | clan vars set devbox gitea-runner-token-work/token
  giteaRunnerTokenWork = {
    clan.core.vars.generators.gitea-runner-token-work = {
      share = true;
      prompts.token = {
        type = "hidden";
        persist = true;
        description = "work Gitea（10.37.107.28:3000）的 runner 注册 token";
      };
    };
  };

  # clan 的 var 文件内容就是 token 本身，注册要的是 env 文件，所以用模板拼。
  tokenVarId = "vars/shared/gitea-runner-token-work/token";

  mkRunnerConfig = { config, pkgs, ... }: name: {
    enable = true;
    name = name;
    url = "http://10.37.107.28:3000/";
    tokenFile = config.sops.templates."gitea-runner-token.env".path;
    labels = [ "${pkgs.stdenv.hostPlatform.system}:host" ];
    hostPackages = with pkgs; [
      bash
      coreutils
      curl
      gawk
      gitMinimal
      gnused
      jq
      config.nix.package
      nodejs
      openssh
      wget
      diffutils
    ];
  };
in

{
  # 注意：generator 声明（giteaRunnerTokenWork）没有单独导出成 flake.*Modules，
  # 两个分支（darwin 的 work-macbook、sysModules 的 devbox）都直接 import 这个
  # let 绑定；devbox 的假机器再从 sysModule 里把它搬进 clan
  # （见 modules/features/clan-vars.nix）。

  flake.darwinModules.gitea-runner-work =
    {
      config,
      lib,
      pkgs,
      ...
    }@args:
    {
      imports = with self.darwinModules; [
        gitea-runner
      ] ++ [ giteaRunnerTokenWork ];

      services.gitea-actions-runner.instances.runner.enable = lib.mkForce false;

      services.gitea-actions-runner.instances.mac-runner = mkRunnerConfig args "mac-runner";

      # darwin 这台是真 clan 机器：clan 的 vars→sops 模块（nixosModules/clanCore/
      # vars/secret/sops）会把这个 generator 的 token 自动声明成
      # sops.secrets."vars/shared/gitea-runner-token-work/token"，不用再手工声明。
      sops.templates."gitea-runner-token.env" = {
        owner = "_gitea-runner"; # 与 runner 的运行用户一致
        content = ''
          GITEA_RUNNER_REGISTRATION_TOKEN=${config.sops.placeholder.${tokenVarId}}
          TOKEN=${config.sops.placeholder.${tokenVarId}}
        '';
      };
    };

  flake.sysModules.gitea-runner-work =
    { config, pkgs, ... }@args:
    {
      # giteaRunnerTokenWork 是生成端声明（本文件 let 里，work-macbook 也 import
      # 同一份）；devbox 的假机器会把这里声明的 generators 搬进 clan。
      imports = with self.sysModules; [
        gitea-runner
      ] ++ [ giteaRunnerTokenWork ];

      # sops.secrets 由 modules/machines/devbox/default.nix 的 helper 声明。
      # var 文件内容就是 token，注册要的是 env 文件，所以用模板拼。
      sops.templates."gitea-runner-token.env".content = ''
        GITEA_RUNNER_REGISTRATION_TOKEN=${config.sops.placeholder.${tokenVarId}}
        TOKEN=${config.sops.placeholder.${tokenVarId}}
      '';

      services.gitea-actions-runner.instances.devbox = mkRunnerConfig args "devbox";

      # Gitea 服务自己的环境变量也吃这份 env 文件（里面两行都给了）。
      systemd.services.gitea.serviceConfig.EnvironmentFile =
        config.sops.templates."gitea-runner-token.env".path;

      # runner 是 DynamicUser，只能通过静态组拿 GitHub token 的 include 文件。
      systemd.services."gitea-runner-devbox".serviceConfig.SupplementaryGroups = [ "nix-tokens" ];

      # 内网出口代理：runner 从 github 拉 action 仓库超时，要让 runner 进程
      # （以及它 fork 出去的 git/node）走这个代理。
      systemd.services."gitea-runner-devbox".environment =
        let
          proxy = "http://sys-proxy-rd-relay.byted.org:8118";
          no_proxy = "10.37.107.28,localhost,127.0.0.1,.byted.org,.bytedance.net";
        in
        {
          http_proxy = proxy;
          https_proxy = proxy;
          all_proxy = proxy;
          HTTP_PROXY = proxy;
          HTTPS_PROXY = proxy;
          ALL_PROXY = proxy;
          no_proxy = no_proxy;
          NO_PROXY = no_proxy;
        };
    };
}
