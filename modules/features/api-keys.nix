# 所有机器共享的 API key / token。
#
# 一条链路：clan shared vars（sops 加密、随仓库走）→ 各 class 的 `sops.templates`
# 渲染成一个 fish 片段 → fish 的 `shellInit` 里 source 它。
#
# 为什么一个凭据一个 generator（而不是一个 generator 里 15 个 prompt，也不是一个
# secret 里塞整段 fish 代码）：generator 的粒度就是授信/轮换的粒度，
# `clan secrets machines remove-secret` 可以只撤一个 key。命名按**凭据**
# （`github-token` 而不是 `fish-env`）是为了让 pi 这类其它消费方也能直接引用
# `vars/shared/github-token/token`，与 fish 解耦。
#
# 首次迁移（旧的 modules/wrappers/fish/secrets.yaml 已删除）：
#   sops -d <旧文件>                      # 拿明文
#   clan vars generate -g github-token    # 或者按 prompt 逐条输入
#   printf '%s' '<值>' | clan vars set <机器> github-token/token
#   clan vars fix <机器>                  # 给每台机器补 recipient
{ self, lib, ... }:
let
  # env 名 → 凭据。`generator` 决定 vars 目录（vars/shared/<generator>/<file>/）
  # 和 sops secret 名（vars/shared/<generator>/<file>）。
  keys = {
    ARK_API_KEY = {
      generator = "ark-api-key";
      file = "key";
    };
    CONTEXT7_API_KEY = {
      generator = "context7-api-key";
      file = "key";
    };
    DEEPSEEK_API_KEY = {
      generator = "deepseek-api-key";
      file = "key";
    };
    GITHUB_TOKEN = {
      generator = "github-token";
      file = "token";
    };
    GLM_API_KEY = {
      generator = "glm-api-key";
      file = "key";
    };
    MEMOS_TOKEN = {
      generator = "memos-token";
      file = "token";
    };
    MINIMAX_CN_API_KEY = {
      generator = "minimax-cn-api-key";
      file = "key";
    };
    MODELHUB_API_KEY = {
      generator = "modelhub-api-key";
      file = "key";
    };
    MOONSHOT_API_KEY = {
      generator = "moonshot-api-key";
      file = "key";
    };
    OLLAMA_API_KEY = {
      generator = "ollama-api-key";
      file = "key";
    };
    OPENCODE_API_KEY = {
      generator = "opencode-api-key";
      file = "key";
    };
    OPENROUTER_API_KEY = {
      generator = "openrouter-api-key";
      file = "key";
    };
    PAPERLESS_TOKEN = {
      generator = "paperless-token";
      file = "token";
    };
    XIAOMI_API_KEY = {
      generator = "xiaomi-api-key";
      file = "key";
    };
    YYBBCODE_API_KEY = {
      generator = "yybbcode-api-key";
      file = "key";
    };
  };

  secretNameOf = v: "vars/shared/${v.generator}/${v.file}";

  # secret 名 → env 名
  envOf = lib.mapAttrs' (env: v: lib.nameValuePair (secretNameOf v) env) keys;

  # 生成端声明。share = true → 所有机器共用一份密文；prompts + persist → 值来自
  # 外部申请（没法派生），输一次存进 vars/，之后部署复用。
  varsModule = {
    clan.core.vars.generators = lib.mapAttrs' (
      env: v:
      lib.nameValuePair v.generator {
        share = true;
        prompts.${v.file} = {
          type = "hidden";
          persist = true;
          description = "${env}：外部申请的凭据，所有机器共用一份";
        };
      }
    ) keys;
  };

  # 本机真的拿得到的 secret —— clan 只为 recipient 声明 sops.secrets，var 还没生成
  # 时一个都没有，此时整段模板不出现，fish 那边也不 hook。
  #
  # 值是纯文本内插（不 `cat`，避免每次开 shell 起 15 个进程），所以要求凭据里不含
  # `'` 和换行：fish 的单引号里只有 `\\` 和 `\'` 是转义，其它引号会直接语法错误。
  # 这条约束没法在 eval 期检查（值是密文），API key / token 都满足。
  render =
    sops:
    let
      ours = lib.filterAttrs (name: _: sops.secrets ? ${name} && envOf ? ${name}) sops.secrets;
    in
    {
      inherit ours;
      content = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: _: "set -gx ${envOf.${name}} '${sops.placeholder.${name}}'") ours
      );
    };

  # fish 侧只做一件事：文件在就 source 它。`test -r` 而不是 `-f`：文件可能是
  # root:root 0400（模板没给 owner）或者属于其他用户，读不到时静默跳过，而不是让
  # fish 报 permission denied。
  fishHook = path: ''
    if test -r ${path}
        source ${path}
    end
  '';

  templateName = "api-keys.fish";
in
{
  # ── NixOS ──────────────────────────────────────────────────────────────
  # sops.secrets 由 clan（nixosModules/clanCore/vars/secret/sops）自动声明，这里
  # 只需要模板：把这个机器的 15 个 clan var 拼成 fish 片段。
  flake.nixosModules.api-keys =
    { config, ... }:
    let
      r = render config.sops;
    in
    {
      imports = [ varsModule ];

      sops.templates.${templateName} = lib.mkIf (r.ours != { }) {
        content = r.content;
        # /run/secrets.d/<n>/rendered/ 是 0751 root:keys，文件默认 root:root 0400；
        # fish 以主用户身份读，不给 owner 就会被上面的 test -r 跳过。
        owner = config.my.mainUser.name;
      };

      # mkBefore：这段没有任何前置依赖（只有 set -gx），放最前面最早可用。
      wrappers.fish.shellInit = lib.mkIf (r.ours != { }) (
        lib.mkBefore (fishHook config.sops.templates.${templateName}.path)
      );
    };

  # ── nix-darwin ─────────────────────────────────────────────────────────
  # 和 NixOS 同构（clan 的 darwin 分支同样 import sops-nix 的 darwin 模块并声明
  # sops.secrets）；darwin 侧模板的 group 默认是 staff，不用额外给。
  flake.darwinModules.api-keys =
    { config, ... }:
    let
      r = render config.sops;
    in
    {
      imports = [ varsModule ];

      sops.templates.${templateName} = lib.mkIf (r.ours != { }) {
        content = r.content;
        owner = config.my.mainUser.name;
      };

      wrappers.fish.shellInit = lib.mkIf (r.ours != { }) (
        lib.mkBefore (fishHook config.sops.templates.${templateName}.path)
      );
    };

  # ── system-manager（devbox 这类 Debian 宿主）─────────────────────────────
  # sops.secrets 由 modules/machines/devbox/default.nix 的那个 helper 统一声明
  # （它本来就把 devbox 能解的 clan var 全挂上了），这里同样只加模板。
  flake.sysModules.api-keys =
    { config, ... }:
    let
      r = render config.sops;
    in
    {
      imports = [ varsModule ];

      sops.templates.${templateName} = lib.mkIf (r.ours != { }) {
        content = r.content;
        owner = config.my.mainUser.name;
      };

      wrappers.fish.shellInit = lib.mkIf (r.ours != { }) (
        lib.mkBefore (fishHook config.sops.templates.${templateName}.path)
      );
    };

  # ── nix-on-droid ───────────────────────────────────────────────────────
  # 唯一的差异是 sops 的选项在 Home Manager 里（见 modules/features/droid-sops.nix）
  # 而不是 droid 层的 config 上，所以模板内容在 HM 里算，fish 的 hook 在 droid 层
  # 加（programs.fish.package 取的是 droid 层的 config.wrappers.fish.wrapper）。
  #
  # sops.secrets 不在这里声明：droid 统一由 droid-sops.nix 一口气声明
  # sopsSecretsFor "nix-on-droid"（和 devbox 的机器文件一致）。
  flake.droidModules.api-keys =
    { config, lib, ... }:
    let
      home = config.user.home;

      # droid 没有可写的 /run、/var，sops 的落点全在 $HOME 下
      # （和 droid-sops.nix 里的 defaultSymlinkPath 保持一致）。
      templatePath = "${home}/.local/state/sops/secrets/rendered/${templateName}";

      # 设备上能解的 clan var：判断标准和 clan 自己一致（secret 目录下有
      # machines/nix-on-droid symlink），所以没生成过 / 还没授权的就是空集。
      # 只用来决定 fish 的 hook 要不要加 —— 模板内容在 HM 里按
      # config.sops.secrets 自己再筛一遍。
      droidSecrets = lib.filterAttrs (name: _: envOf ? ${name}) (
        self.lib.clanVars.sopsSecretsFor "nix-on-droid"
      );
    in
    {
      # 生成端声明（会被 flake.clanVarsOnlyMachines.nix-on-droid 搬进假机器）
      imports = [ varsModule ];

      home-manager.sharedModules = [
        (
          { config, ... }:
          let
            r = render config.sops;
          in
          {
            sops.templates.${templateName} = lib.mkIf (r.ours != { }) {
              path = templatePath;
              content = r.content;
            };
          }
        )
      ];

      wrappers.fish.shellInit = lib.mkIf (droidSecrets != { }) (lib.mkBefore (fishHook templatePath));
    };
}
