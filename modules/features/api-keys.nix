# 所有机器共享的 API key / token。
#
# 一条链路：clan shared vars（sops 加密、随仓库走）→ 各 class 的 `sops.templates`
# 渲染成一个 fish 片段 → fish 的 `shellInit` 里 source 它。
#
# 为什么一个凭据一个 generator（而不是一个 generator 里 15 个 prompt，也不是一个
# secret 里塞整段 fish 代码）：generator 的粒度就是授信/轮换的粒度，
# `clan secrets machines remove-secret` 可以只撤一个 key。命名按**凭据**
# （`github-token` 而不是 `fish-env`）是为了让 pi 这类其它消费方也能直接引用
# `vars/shared/github-token/key`，与 fish 解耦。
#
# 首次迁移（旧的 modules/wrappers/fish/secrets.yaml 已删除）：
#   sops -d <旧文件>                      # 拿明文
#   clan vars generate -g github-token    # 或者按 prompt 逐条输入
#   printf '%s' '<值>' | clan vars set <机器> github-token/key
#   clan vars fix <机器>                  # 给每台机器补 recipient
{ lib, ... }:
let
  # env 名 → generator。generator 就是 vars 目录名
  # （vars/shared/<generator>/key/），凭据一律放在名为 `key` 的文件里。
  keys = {
    ARK_API_KEY = "ark-api-key";
    CONTEXT7_API_KEY = "context7-api-key";
    DEEPSEEK_API_KEY = "deepseek-api-key";
    GITHUB_TOKEN = "github-token";
    GLM_API_KEY = "glm-api-key";
    MEMOS_TOKEN = "memos-token";
    MINIMAX_CN_API_KEY = "minimax-cn-api-key";
    MOONSHOT_API_KEY = "moonshot-api-key";
    OLLAMA_API_KEY = "ollama-api-key";
    OPENCODE_API_KEY = "opencode-api-key";
    OPENROUTER_API_KEY = "openrouter-api-key";
    PAPERLESS_TOKEN = "paperless-token";
    # pi 的 web_search 打自建 SearXNG，token 由 nginx 校验（见
    # modules/services/searx.nix），值是我们自己随机生成的，不来自外部申请。
    SEARXNG_API_KEY = "searxng-api-key";
    XIAOMI_API_KEY = "xiaomi-api-key";
    YYBBCODE_API_KEY = "yybbcode-api-key";
  };

  # 每个 generator 只有一个文件，名字统一是 `key`。
  secretNameOf = gen: "vars/shared/${gen}/key";

  # secret 名 → env 名
  envOf = lib.mapAttrs' (env: gen: lib.nameValuePair (secretNameOf gen) env) keys;

  # 生成端声明。share = true → 所有机器共用一份密文；prompts + persist → 值来自
  # 外部申请（没法派生），输一次存进 vars/，之后部署复用。
  varsModule = {
    clan.core.vars.generators = lib.mapAttrs' (
      env: gen:
      lib.nameValuePair gen {
        share = true;
        prompts.key = {
          type = "hidden";
          persist = true;
          description = "${env}：外部申请的凭据，所有机器共用一份";
        };
      }
    ) keys;
  };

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

  # 四个 class 的实现完全一样，差别只在「sops 装在哪一层」：
  #   · NixOS / darwin / system-manager：sops-nix 自己的选项
  #   · nix-on-droid：modules/features/droid-sops.nix 在 droid 层摆同一套选项
  #     （值透传给 HM 渲染，owner/group 在那里被剥掉）
  # 所以一份模块声明，四个输出共用。
  apiKeysModule =
    { config, ... }:
    let
      r = render config.sops;
    in
    {
      # 生成端声明：clan 的假机器会把这些 generator 搬进 clan（devbox/droid 都是）。
      imports = [ varsModule ];

      sops.templates.${templateName} = lib.mkIf (r.ours != { }) {
        content = r.content;
        # NixOS/darwin/sys 的模板落在 /run/secrets.d 下，默认 root:root 0400，
        # fish 以主用户身份读，必须给 owner；droid 上文件就在 $HOME 下，
        # droid-sops 转发时会把 owner/group 丢掉（HM 没有这两个 option）。
        owner = config.my.mainUser.name;
      };

      # mkBefore：这段只有 set -gx，没有任何前置依赖，放最前面最早可用。
      # fish 由 modules/features/fish 用 Home Manager 的 programs.fish 配置。
      hm.programs.fish.shellInit = lib.mkIf (r.ours != { }) (
        lib.mkBefore (fishHook config.sops.templates.${templateName}.path)
      );
    };
in
{
  flake.nixosModules.api-keys = apiKeysModule;
  flake.darwinModules.api-keys = apiKeysModule;
  flake.sysModules.api-keys = apiKeysModule;
  flake.droidModules.api-keys = apiKeysModule;
}
