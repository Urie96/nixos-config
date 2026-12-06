# mitmproxy：不再用 wrapper，安装和配置都走 Home Manager（和 rclone 同一个套路）。
#
# 只有两件事 HM 做不了，留在系统侧：
#   · CA 私钥 → clan 共享 vars（generator `mitmproxy-ca`），sops 部署到 /run/secrets，
#     HM 只软链过去，私钥仍然不落盘；
#   · 系统信任库 → security.pki.certificateFiles（只有 NixOS / nix-darwin 有）。
#
# 其余全是 build 期产物：config.yaml / keys.yaml / addons / dhparam / 公开证书 / p12。
#
# confdir 用 mitmproxy 自己的默认值 ~/.mitmproxy（`mitmproxy --options` 里就是它），
# 所以不需要 `--set confdir=`，也就完全不需要包装脚本。目录里只有 HM 管的软链，
# 加上 mitmproxy 自己写的运行时文件（command_history 等）。
{ self, lib, ... }:
let
  # 公开证书。clan 的 public var 本体就是仓库里的明文文件
  # `vars/<rel_dir>/<file>/value`，这里直接读它，而不是走 generator 的 `.value`：
  # system-manager（devbox）侧的 `clan.core.vars.generators` 只是「只声明不消费」的
  # freeform 骨架（见 modules/features/clan-vars.nix），没有 clan 的 fileModule，
  # 拿不到 value；读同一个文件在 nixos / darwin / system-manager 上都成立。
  #
  # 用 builtins.path 而不是直接内插路径：拿一个只跟内容相关的 store path，避免
  # 把整个仓库源码拖进闭包（同 modules/common/nixos.nix 原来的写法）。
  caCertPem = builtins.path {
    path = ../../../vars/shared/mitmproxy-ca/ca-cert.pem/value;
    name = "mitmproxy-ca-cert.pem";
  };

  # nixos / darwin / system-manager 共用的系统侧胶水。
  #
  # 系统侧 import `mitmproxy` 就等于宣布「这台机器的 mitmproxy 走 HM」：
  # 声明 generator（clan CLI 据此生成/授权 vars，owner 也在里面），并把
  # homeModules.mitmproxy 挂到主用户的 HM 上 —— 场景文件不用再单独写一遍。
  varsSide =
    { config, pkgs, ... }:
    {
      clan.core.vars.generators.mitmproxy-ca = {
        # 一把 CA 全局信任，所有机器共用、只生成一次。
        share = true;

        # 私密：私钥 + 证书（mitmproxy 只认 <confdir>/mitmproxy-ca.pem 这个文件）。
        files."ca.pem".owner = config.my.mainUser.name;
        # 公开：只有证书，给客户端安装 / 信任库用。
        files."ca-cert.pem".secret = false;

        # 只在 `clan vars regenerate` 时才会真正执行：已有 CA 是外部导入的
        # （`clan vars set`），换 CA 等于所有设备都要重装证书。
        runtimeInputs = [ pkgs.openssl ];
        script = ''
          tmp=$(mktemp -d)
          trap 'rm -rf "$tmp"' EXIT
          openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
            -subj "/CN=mitmproxy" \
            -addext "basicConstraints=critical,CA:TRUE" \
            -addext "keyUsage=critical,keyCertSign,cRLSign" \
            -keyout "$tmp/key.pem" -out "$out/ca-cert.pem"
          cat "$tmp/key.pem" "$out/ca-cert.pem" > "$out/ca.pem"
        '';
      };

      hm.imports = [ self.homeModules.mitmproxy ];
    };

  # 信任那把 CA。放在本模块而不是 common：只有装了 mitmproxy 的机器需要信任它
  # （rpi4、代理服务器这些只 import base/server 的机器不再信任一把 MITM CA）。
  trustStore = {
    security.pki.certificateFiles = [ caCertPem ];
  };
in
{
  flake.nixosModules.mitmproxy = {
    imports = [
      varsSide
      trustStore
    ];
  };
  flake.darwinModules.mitmproxy = {
    imports = [
      varsSide
      trustStore
    ];
  };
  # system-manager 没有 security.pki，只声明 vars + 装到 HM。
  flake.sysModules.mitmproxy = varsSide;

  flake.homeModules.mitmproxy =
    {
      config,
      osConfig,
      pkgs,
      ...
    }:
    let
      confdir = "${config.home.homeDirectory}/.mitmproxy";

      # mitmproxy 全局 option（键名见 `mitmproxy --options`）→ <confdir>/config.yaml。
      # scripts 必须是绝对路径：mitmproxy 解析脚本路径用的是 CWD，不是 confdir
      # （mitmproxy/addons/script.py 里 `os.path.isfile(fullpath)`）。
      settings = {
        scripts = [ "${confdir}/addons/addons.py" ];
        stream_large_bodies = "3m";
        validate_inbound_headers = false;
      };

      # console 键位 → <confdir>/keys.yaml。字段和 mitmproxy 一致：
      # key / cmd 必填，ctx 空 = 不写 ctx（mitmproxy 默认按 global）。
      keybindings = [
        {
          key = "ctrl q";
          cmd = "console.exit";
        }
        {
          key = "c";
          ctx = [
            "flowlist"
            "flowview"
          ];
          cmd = "console.choose.cmd Format export.formats\nextra.osc_copy {choice} @focus\n";
        }
        {
          key = "F";
          ctx = [ "flowlist" ];
          cmd = "console.choose.cmd Action extra.filter_similar_options\nextra.filter_similar {choice}\n";
        }
        {
          key = "M";
          ctx = [
            "flowlist"
            "flowview"
          ];
          cmd = "console.choose.cmd Action extra.modify_later_options\nextra.modify_later {choice}\n";
        }
        {
          key = "t";
          ctx = [
            "flowlist"
            "flowview"
          ];
          cmd = "extra.test";
        }
        {
          key = "h";
          ctx = [ "flowlist" ];
          cmd = "console.choose.cmd Action extra.add_header_options\nextra.add_header_pre {choice}\n";
        }
        {
          key = "H";
          ctx = [ "flowlist" ];
          cmd = "console.command.set custom_env\n";
        }
        {
          key = "s";
          ctx = [
            "flowlist"
            "flowview"
          ];
          cmd = "extra.sse_stream_toggle";
        }
      ];

      keysYaml = (pkgs.formats.yaml { }).generate "mitmproxy-keys.yaml" (
        map (
          b:
          {
            inherit (b) key cmd;
          }
          // lib.optionalAttrs (b ? ctx) { inherit (b) ctx; }
        ) keybindings
      );

      # 顶层 pkgs.mitmproxy 是 nixpkgs 已经处理好的那一份：它内部把 aioquic 钉在
      # aioquic_1_2（pkgs/by-name/mi/mitmproxy/package.nix 的 overrideScope），
      # 并且有二进制缓存。不要换回 python3Packages.mitmproxy —— 那一份仍用
      # aioquic 1.3.0 且被标成 meta.broken（aioquic 1.3 把 `_get_or_create_stream`
      # 改成返回 context manager，mitmproxy 12.3.1 的 HTTP/3 层会
      # `AttributeError: '_GeneratorContextManager' object has no attribute 'ended'`），
      # 而 broken 的包没有缓存，只能本地连测试重编译；用 overrideScope 自己拼一套
      # 同理，python3.14-mitmproxy 的 drv 会变，缓存也就命不中。
      #
      # 但 pkgs.mitmproxy 是 toPythonApplication，passthru.pythonModule = false，
      # 不能直接塞进 withPackages。所以只借它的依赖清单（requiredPythonModules
      # 全部来自缓存，含 aioquic 1.2）拼一个 python 环境，再用 PYTHONPATH 把
      # 它自己的 site-packages 接上，这样 import 常量不需要重编 mitmproxy。
      mitmproxyPython = pkgs.python3.withPackages (_: pkgs.mitmproxy.requiredPythonModules);
      mitmproxySitePackages = "${pkgs.mitmproxy}/${pkgs.python3.sitePackages}";

      # 直接从 mitmproxy 包里取它内置的 DEFAULT_DHPARAM，避免它往 confdir 里自己写
      # 一份（也可以在 build 期省掉，让 mitmproxy 首次启动时写；预置是为了让
      # ~/.mitmproxy 的内容完全由 HM 决定）。
      #
      # 用 runCommand 而不是 runCommandLocal：这里的输入是 **目标平台** 的
      # python（orangepi5plus / rpi4 这些 aarch64 机器的配置在 x86 上求值时，
      # 这个 drv 的 system 就是 aarch64-linux，属于「异架构原生构建」而不是交叉
      # 编译），应该交给能构建 aarch64-linux 的 builder 去跑；而 runCommandLocal
      # = preferLocalBuild + allowSubstitutes = false，在 x86 上会先尝试本地：
      # 本机把 aarch64 注册进 extra-platforms（binfmt）时，它会先把整个 aarch64
      # python 闭包拉到本地再用 qemu 跑一遍，之后才轮到远程 builder；同时这个
      # 输出永远不能从 cache 取（见 modules/wrappers/neovim/checks.nix 里同样的坑）。
      dhparamPem = pkgs.runCommand "mitmproxy-dhparam.pem" { } ''
        PYTHONPATH=${mitmproxySitePackages} ${mitmproxyPython}/bin/python -c \
          'from mitmproxy.certs import DEFAULT_DHPARAM; import sys; sys.stdout.buffer.write(DEFAULT_DHPARAM)' > $out
      '';

      # 只含证书的 p12（mitm.it 下载用）。证书是公开的，所以在 build 时生成。
      # 同样用 runCommand：输入里的 openssl 是目标平台的包，没有理由强制本地构建。
      caCertP12 = pkgs.runCommand "mitmproxy-ca-cert.p12" { nativeBuildInputs = [ pkgs.openssl ]; } ''
        openssl pkcs12 -export -nokeys -in ${caCertPem} -out $out -passout pass:
      '';

      # 合一的 CA（私钥 + 证书）。sops-nix 部署在 /run/secrets（tmpfs），这里只软链，
      # 私钥既不进 store 也不长期落盘；重启后 sops 重新部署，软链自动继续有效。
      caPem = osConfig.sops.secrets."vars/shared/mitmproxy-ca/ca.pem".path;
    in
    {
      home.packages = [ pkgs.mitmproxy ];

      home.file = {
        ".mitmproxy/config.yaml".source = (pkgs.formats.yaml { }).generate "mitmproxy-config.yaml" settings;
        ".mitmproxy/keys.yaml".source = keysYaml;

        # 目录软链到 store（recursive 默认 false = 整个目录一个软链）。
        ".mitmproxy/addons".source = ./addons;

        ".mitmproxy/mitmproxy-dhparam.pem".source = dhparamPem;

        # 公开证书：mitm.it 下载 / NODE_EXTRA_CA_CERTS / 客户端手动安装。
        ".mitmproxy/mitmproxy-ca-cert.pem".source = caCertPem;
        ".mitmproxy/mitmproxy-ca-cert.cer".source = caCertPem;
        ".mitmproxy/mitmproxy-ca-cert.p12".source = caCertP12;

        ".mitmproxy/mitmproxy-ca.pem".source = config.lib.file.mkOutOfStoreSymlink caPem;
      };
    };
}
