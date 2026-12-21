{ self, lib, ... }:
let
  nixCommon =
    {
      config,
      pkgs,
      ...
    }:
    {
      nix.channel.enable = false;
      nix.package = pkgs.nixVersions.latest;
      nix.nixPath = [ "nixpkgs=${self.inputs.nixpkgs}" ];

      nix.settings = {
        nix-path = "nixpkgs=${self.inputs.nixpkgs}";
        # store 里内容相同的文件改成硬链接，不做内容去重的话，src 改一行就会产出
        # 一份逐字节重复的新闭包（例：pi-durable-bot 的 node_modules 一份 515M，
        # 而且每改一次就多一份）。NixOS / nix-darwin / system-manager 都 import
        # nixCommon，所以放在这里统一生效；droidModules 不 import 它，不受影响。
        # 只对之后新加入 store 的路径自动生效，已经存在的重复文件要手动
        # `sudo nix-store --optimise` 跑一次；代价是入库时多一遍全量文件哈希。
        auto-optimise-store = true;
        warn-dirty = false;

        substituters = [
          "https://cache.lubui.com:8443"
          "https://mirrors.ustc.edu.cn/nix-channels/store"
          "https://cache.numtide.com"
        ];
        trusted-substituters = [
          "https://cache.lubui.com:8443"
          "https://mirrors.ustc.edu.cn/nix-channels/store"
          "https://cache.numtide.com"
        ];
        trusted-public-keys = [
          # harmonia（cache.lubui.com）的缓存 key：它给 narinfo 签名。
          "cache.lubui.com-2:tfGYA7ZOj7ubsmDDpe4q5n4jl58lsbtOa0N5QMHt1dY="
          # 构建签名 key：构建机（home-server / orangepi5plus / mac-mini）的 nix daemon
          # 用它给本机构建的包签名（模块 modules/system/nix-signing.nix），
          # home-server 导入这些包、其它机器替用这些路径时都靠它过 require-sigs。
          "cache.lubui.com-1:sOTVoQUdzu6FAIBD8bqWVWtMRdkr3LSHRMpw4ggKVFA="
          "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
        ];
        fallback = lib.mkForce false;
      };
    };
in
{
  flake.nixosModules.nix-daemon = { lib, ... }: {
    imports = [ nixCommon ];
    nix = {
      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 10d";
      };

      settings = {
        # for nix-direnv
        keep-outputs = true;
        keep-derivations = true;

        trusted-users = [
          "@wheel"
          "root"
        ];
      };
    };
  };

  flake.darwinModules.nix-daemon =
    {
      config,
      ...
    }:
    {
      imports = [ nixCommon ];

      nix = {
        gc = {
          automatic = true;
          options = "--delete-older-than 7d";
        };

        settings = {
          use-xdg-base-directories = true;
          trusted-users = [
            config.system.primaryUser
          ];
        };
      };
    };

  flake.droidModules.nix-daemon = { self, ... }: {
    nix.extraOptions = ''
      experimental-features = nix-command flakes
    '';

    nix = {
      substituters = [
        "https://cache.lubui.com:8443?priority=10"
        "https://mirrors.ustc.edu.cn/nix-channels/store?priority=20"
        "https://cache.numtide.com?priority=30"
      ];
      trustedPublicKeys = [
        "cache.lubui.com-1:sOTVoQUdzu6FAIBD8bqWVWtMRdkr3LSHRMpw4ggKVFA="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
    };

    nix.registry.nixpkgs.flake = self.inputs.nixpkgs;
  };

  flake.sysModules.nix-daemon =
    {
      config,
      lib,
      ...
    }:
    {
      imports = [ nixCommon ];

      nix = {
        enable = lib.mkDefault true;

        settings.trusted-users = [
          config.my.mainUser.name
          "root"
        ];
      };
    };
}
