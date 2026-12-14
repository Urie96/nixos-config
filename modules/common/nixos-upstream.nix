# devbox（system-manager）复用的 nixpkgs NixOS 模块，全仓库只在这里 import 一次。
#
# system-manager 只自带一小撮上游模块（nginx、acme、sudo、users、systemd…），
# 想用别的服务就得把 nixpkgs 的 NixOS 模块直接 import 进来。这些 import 以前
# 散落在各 sysModule 里（gitea、gitea-runner、harmonia、niks3 各写一条），
# 加一个服务就要再抄一遍路径；现在只有下面这一份，由消费方（目前只有
# modules/machines/devbox.nix）在模块列表里挂一次，各服务模块只写自己的配置：
#
#   (with self.sysModules; [ nixos-upstream ... gitea-work gitea-runner-work ])
#
# 一次性全导入不会「多装东西」：模块系统按路径去重，且上游模块的 config 基本
# 都包在 `lib.mkIf cfg.enable` 里，没启用的服务不产生 unit / 包 / 用户。
#
# 依赖：mysql / postgresql 的 option 默认值会读 system.stateVersion
# （system-manager 没有这个 option），它由 flake.sysModules.common 声明，
# 所以本模块必须和 base（含 common）出现在同一份配置里。
{ self, ... }:
{
  flake.sysModules.nixos-upstream =
    { lib, ... }:
    {
      imports = map (module: "${self.inputs.nixpkgs.outPath}/nixos/modules/${module}") [
        # gitea：database.type 选 mysql/postgres 时它会往 services.mysql /
        # services.postgresql 里写定义，所以这两个数据库模块要一起 import。
        "services/misc/gitea.nix"
        "services/databases/mysql.nix"
        "services/databases/postgresql.nix"
        # devbox 的 CI runner 和缓存服务
        "services/continuous-integration/gitea-actions-runner.nix"
        "services/networking/harmonia.nix"
      ];

      # 下面是让上游模块能在 system-manager 上求值所需的占位 option：
      # 上游无条件读这些 config.<x>，而 system-manager 没有对应模块。
      #
      # gitea-actions-runner 会读 virtualisation.{docker,podman}.enable（即使注册的
      # 全是 host 标签），host 模式用不到容器运行时，保持默认 false。
      options.virtualisation = {
        docker.enable = lib.mkEnableOption "docker（gitea-actions-runner 模块需要的占位）";
        podman.enable = lib.mkEnableOption "podman（gitea-actions-runner 模块需要的占位）";
      };
    };
}
