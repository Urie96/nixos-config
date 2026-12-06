{
  self,
  ...
}:
{
  perSystem =
    {
      pkgs,
      lib,
      system,
      self',
      inputs',
      ...
    }:
    {
      _module.args = {
        mkSystemManagerConfig =
          {
            modules ? [ ],
          }:
          self.inputs.system-manager.lib.makeSystemConfig {
            # system-manager 的 main 分支只对它的 `supportedReleases`（当前是 26.11）里的
            # nixpkgs 做支持性检查，而我们的 nixpkgs 跟着 nixos-unstable 走，nixos-unstable
            # 现在是 27.05pre，于是 makeSystemConfig 会直接 throw（它建议的
            # `release-27.05` 分支上游还没建）。devbox 只需要 system-manager 生成
            # systemd unit / 装包这些跟发行版无关的部分，所以先显式跳过这个检查；
            # 等上游把 27.05 加进 supportedReleases 就能删掉这行。
            allowUnsupportedNixpkgs = true;

            modules = [
              {
                nixpkgs.hostPlatform = system;
                _module.args.pkgs = lib.mkForce pkgs; # 如果用 nixpkgs.overlays 会出现循环递归
              }
            ]
            ++ modules;

            specialArgs = {
              inherit
                self
                inputs'
                self'
                ;
            };
          };

        mkDroidConfig =
          {
            modules ? [ ],
          }:
          self.inputs.nix-on-droid.lib.nixOnDroidConfiguration {
            # nix-on-droid 的 flake 模式不接受 nixpkgs.config/overlays,
            # 必须把配置好的 pkgs 作为函数参数传进来。
            inherit pkgs;
            modules = modules;
            extraSpecialArgs = {
              inherit
                self
                inputs'
                self'
                ;
            };
          };
      };
    };

}
