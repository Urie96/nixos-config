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
#
# 谁依赖这里 import 的上游模块（配置留在各自的模块里）：
#   gitea / gitea-actions-runner / harmonia / niks3 / mysql / postgresql
#   config/fonts/*（fonts.*、/etc/fonts）→ 配置在 modules/system/fonts.nix
#
# darwin 也有自己的一条（flake.darwinModules.nixos-upstream）：nix-darwin 声明了
# `fonts.packages`（装进 /Library/Fonts/Nix Fonts），所以只引上游的 fontconfig.nix，
# 不引 packages.nix。
#
# 另外给 nix-on-droid 也开了一条（flake.droidModules.nixos-upstream）：它连
# `fonts` option 都没有，字体那套也得从上游引进来，但它**没有** system-manager 那个
# `fonts.fontconfig.enable` 占位，所以那边不需要 patch；反倒缺
# `environment.systemPackages` 和 `security.apparmor.includes`，见该模块里的占位。
{ self, ... }:
let
  # 这份 nixpkgs 的 lib 与 flake 里的 lib 是同一个，这里只是让 let 里的纯函数
  # （下面的 stripFontconfigEnable）能用它。
  lib = self.inputs.nixpkgs.lib;

  nixosModule = module: "${self.inputs.nixpkgs}/nixos/modules/${module}";

  # ── fontconfig：上游文件要改一处才能 import ──────────────────────────────
  #
  # `fonts.fontconfig.enable` 被声明了两次：system-manager 自己有一个占位 option
  # （nix/modules/upstream/nixpkgs/default.nix:88，默认 false，system-manager 内部
  # 没有任何读者），上游 fontconfig.nix 也声明了它（默认 true）。Nix 的模块系统在
  # 同一个 option 被两次声明时直接报 "is already declared in"（lib/modules.nix:1158；
  # bool 没有 typeMerge，所以连「默认值不同」都救不了），原样 import 会失败。
  #
  # 所以在 eval 阶段把上游文件里那段声明删掉，其余逐字保留：`enable` 用 system-manager
  # 那个占位，由 modules/system/fonts.nix 显式打开。上游把占位去掉之后，这里就能
  # 退化成一个纯 import。
  enableHeader = "        enable = lib.mkOption {";
  enableFooter = "        };";

  # 删掉「头 → 第一个尾」之间那几行。找不到头就报错，不会悄悄没删。
  stripFontconfigEnable =
    text:
    let
      lines = lib.splitString "\n" text;
      length = builtins.length;
      go =
        acc: seen: ls:
        if ls == [ ] then
          acc
        else
          let
            line = builtins.head ls;
            rest = builtins.tail ls;
          in
          # seen：正在丢（直到遇到 footer）；否则遇到 header 就开始丢。
          if seen then
            go acc (line != enableFooter) rest
          else if line == enableHeader then
            go acc true rest
          else
            go (acc ++ [ line ]) false rest;
      patched = go [ ] false lines;
    in
    assert lib.assertMsg (length patched < length lines) ''
      在 ${nixosModule "config/fonts/fontconfig.nix"} 里找不到 `${enableHeader}` 那段
      声明了：上游改过它，modules/common/nixos-upstream.nix 的 stripFontconfigEnable
      需要跟着改。'';
    builtins.concatStringsSep "\n" patched;

  # ── fontconfig：上游 confPkg 里的 legacy 软链对非 NixOS 主机是悬空的 ─────────
  #
  # confPkg 里有一段 2020 年留下的兼容代码（PR #95358 之前编的包会读它）：
  #
  #   mkdir -p $out/etc/fonts/2.11
  #   ln -s /etc/fonts/fonts.conf $out/etc/fonts/2.11/fonts.conf
  #
  # 注意它是**绝对路径软链**，指向宿主机的 /etc/fonts/fonts.conf。NixOS 上 /etc 由
  # activation 建好，能解析；system-manager 不行：它建 /etc 之前先遍历 static env
  # 并逐个 `fs::canonicalize`（crates/system-manager-engine/src/activate/etc_files.rs:231，
  # 为的是把目录展开、软链换成真实路径）。在这台还没被接管的 Debian 上
  # /etc/fonts 根本不存在，canonicalize 于是 ENOENT，整次 activation 中止：
  #
  #   ERROR ... Failed to get the canonical path of
  #     /nix/store/...-fontconfig-conf/etc/fonts/2.11/fonts.conf
  #
  # 这个兼容软链对 system-manager 没有意义（这里不跑 2020 年前的包），所以在 eval
  # 阶段把那 4 行整块删掉（头是 TODO 注释，尾是那行 `$out/etc/fonts/2.11/...`）。
  # 上游删掉这段之后，这里也会因为找不到头而报错，正好提醒去掉这个 patch。
  legacyHeader = "        # TODO: remove this legacy symlink";
  legacyFooter = "              $out/etc/fonts/2.11/fonts.conf";

  stripLegacyFontsConf =
    text:
    let
      lines = lib.splitString "\n" text;
      length = builtins.length;
      go =
        acc: seen: ls:
        if ls == [ ] then
          acc
        else
          let
            line = builtins.head ls;
            rest = builtins.tail ls;
          in
          if seen then
            go acc (line != legacyFooter) rest
          else if lib.hasPrefix legacyHeader line then
            go acc true rest
          else
            go (acc ++ [ line ]) false rest;
      patched = go [ ] false lines;
    in
    assert lib.assertMsg (length patched < length lines) ''
      在 ${nixosModule "config/fonts/fontconfig.nix"} 里找不到 `${legacyHeader}` 那段
      legacy 软链了：上游改过它，modules/common/nixos-upstream.nix 的
      stripLegacyFontsConf 需要跟着改（或直接删掉这个 patch）。'';
    builtins.concatStringsSep "\n" patched;

  fontconfigModule = builtins.toFile "fontconfig.nix" (
    stripLegacyFontsConf (
      stripFontconfigEnable (builtins.readFile (nixosModule "config/fonts/fontconfig.nix"))
    )
  );
in
{
  flake.sysModules.nixos-upstream =
    { config, lib, ... }:
    {
      imports = map nixosModule [
        # gitea：database.type 选 mysql/postgres 时它会往 services.mysql /
        # services.postgresql 里写定义，所以这两个数据库模块要一起 import。
        "services/misc/gitea.nix"
        "services/databases/mysql.nix"
        "services/databases/postgresql.nix"
        # devbox 的 CI runner 和缓存服务
        "services/continuous-integration/gitea-actions-runner.nix"
        "services/networking/harmonia.nix"
      ] ++ [
        # fontconfig：packages.nix 原样（fonts.packages / enableDefaultPackages）；
        # fontconfig.nix 少掉与 system-manager 占位冲突的那 9 行声明（见上面）。
        # 配置（要不要开、装哪些字体、默认别名）在 modules/system/fonts.nix。
        (nixosModule "config/fonts/packages.nix")
        fontconfigModule
      ];

      # 下面是让上游模块能在 system-manager 上求值所需的占位 option：
      # 上游无条件读这些 config.<x>，而 system-manager 没有对应模块。
      options = {
        # gitea-actions-runner 会读 virtualisation.{docker,podman}.enable（即使注册的
        # 全是 host 标签），host 模式用不到容器运行时，保持默认 false。
        virtualisation = {
          docker.enable = lib.mkEnableOption "docker（gitea-actions-runner 模块需要的占位）";
          podman.enable = lib.mkEnableOption "podman（gitea-actions-runner 模块需要的占位）";
        };

        # fontconfig.nix 无条件往这里写 AppArmor 规则（即使不启用 AppArmor）。
        security.apparmor.includes = lib.mkOption {
          type = with lib.types; attrsOf lines;
          default = { };
          description = "占位：NixOS 的 fontconfig 模块会往这里写 AppArmor 规则（system-manager 不用 AppArmor）。";
        };
      };

      config = {
        # 上游那行只写 `environment.etc.fonts.source`，它假设 /etc 由 NixOS 自己管。
        # 发行版已经有一个 /etc/fonts，所以想「接管并备份」：replaceExisting = true。
        #
        # 但注意：在 system-manager 1.1.0 里这对**目录**条目没有效果。
        # 一个 source 是目录的 etc 条目，activation 时会展开成一个个子文件
        # （static env 里每个文件一条），而 replaceExisting 是按**精确 target**
        # 匹配继承的（crates/system-manager-engine/src/activate/etc_files.rs:247-252，
        # 拿 `/etc/fonts/conf.d/xx.conf` 去和 entries 里的 `/etc/fonts` 比），
        # 所以子文件永远拿不到这个 flag，遇到发行版已有的文件只会 warn：
        #   Unmanaged path already exists in filesystem, please remove it ...
        # 上游 main 也还是这样（2026-12 对比过，逻辑未变），不是本仓库写错。
        #
        # 实践上只能一次性把宿主机的 /etc/fonts 挪走（这台 devbox 是
        # /etc/fonts.bak），让 system-manager 从零接管；不是为了绕过 warning 才挪，
        # 因为替 system-manager 保留 Debian 那份只会得到一个「半边 Nix、半边 Debian」
        # 的 /etc/fonts（fonts.conf 仍是 Debian 的，Nix 的 fonts.fontconfig 配置
        # 不生效）。保留这个 flag 是为了上游哪天改成前缀匹配后自动生效。
        #
        # 包在 mkIf 里：没启用 fontconfig 的主机根本不会有这个 etc 条目（source 是
        # 必填项，单独设 replaceExisting 会让 eval 失败）。
        environment.etc.fonts = lib.mkIf config.fonts.fontconfig.enable {
          replaceExisting = true;
        };
      };
    };

  # nix-on-droid：只引字体那两个上游模块。
  #
  # 和 system-manager 那边相反：
  # - `fonts.fontconfig.enable` 在 nix-on-droid 里没人声明过，上游那份可以直接
  #   import（不用 stripFontconfigEnable），默认就是 true；
  # - 但 nix-on-droid 没有 `environment.systemPackages`（只有 environment.packages）
  #   和 `security.apparmor.includes`，而上游 fontconfig.nix 两个都会写：
  #   前者用占位 option + 桥接到 environment.packages（上游模块想「装进系统 profile」
  #   的东西，在这里就是 Termux 用户包），后者是纯占位。
  flake.droidModules.nixos-upstream =
    { config, lib, ... }:
    {
      imports = [
        (nixosModule "config/fonts/packages.nix")
        (nixosModule "config/fonts/fontconfig.nix")
      ];

      options = {
        # 占位：上游 fontconfig.nix 无条件往这里写 AppArmor 规则。
        security.apparmor.includes = lib.mkOption {
          type = with lib.types; attrsOf lines;
          default = { };
          description = "占位：NixOS 的 fontconfig 模块会往这里写 AppArmor 规则（nix-on-droid 不用 AppArmor）。";
        };

        # 桥：nix-on-droid 把它叫 environment.packages。上游模块用
        # environment.systemPackages 表达「装进系统的包」，这里原样接过去。
        environment.systemPackages = lib.mkOption {
          type = with lib.types; listOf package;
          default = [ ];
          description = "占位：转发到 nix-on-droid 的 environment.packages（上游 NixOS 模块用这个名字）。";
        };
      };

      config.environment.packages = config.environment.systemPackages;
    };

  # nix-darwin（macOS）：只引 `config/fonts/fontconfig.nix`。
  #
  # - `fonts.packages` 由 nix-darwin 自己声明（modules/fonts/default.nix：把这些包的
  #   字体装进 /Library/Fonts/Nix Fonts），所以**不能** import 上游的 packages.nix
  #   （同一个 option 两次声明 → "is already declared in"）。上游 fontconfig.nix 读
  #   config.fonts.packages 时拿到的就是 nix-darwin 那份，`00-nixos-cache.conf` 的
  #   <dir> 因此是这些包的根目录（递归扫描，字体在里面）。
  # - `fonts.fontconfig.*` 在 nix-darwin 里没人声明过，上游那份原样 import，
  #   默认 enable = true，不需要 patch（和 droid 一样，和 system-manager 相反）。
  # - nix-darwin 有 environment.etc / environment.systemPackages，缺的只有
  #   `security.apparmor.includes`，占位一下即可。
  #
  # 生成的 /etc/fonts 是**整目录**指向 store（不像以前是两个文件），
  # 所以切换前要在每台 Mac 上把旧的 `/etc/fonts` 挪开一次：
  #   sudo mv /etc/fonts /etc/fonts.before-nix-darwin
  # 否则 nix-darwin 的 activation 会 exit 2（/etc 里出现了它不认识的目录）。
  flake.darwinModules.nixos-upstream =
    { lib, ... }:
    {
      imports = [ (nixosModule "config/fonts/fontconfig.nix") ];

      options.security.apparmor.includes = lib.mkOption {
        type = with lib.types; attrsOf lines;
        default = { };
        description = "占位：NixOS 的 fontconfig 模块会往这里写 AppArmor 规则（macOS 不用 AppArmor）。";
      };
    };
}
