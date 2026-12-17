{
  lib,
  ...
}:
# 所有 class 的字体配置集中在这个文件里（原来的 modules/desktop/font.nix 已并入，
# 路径提示见 modules/machines/wsl.nix）。五个 class 的入口一律叫 `font`：
#
#   flake.nixosModules.font       NixOS：fonts.packages + fonts.fontconfig
#   flake.darwinModules.font      macOS（nix-darwin）：/Library/Fonts + /etc/fonts
#   flake.windowsModules.font     WSL 的 Windows 侧：fonts.files（nix-windows）
#   flake.droidModules.font       nix-on-droid：fonts.packages + fonts.fontconfig
#                                 （上游模块在 flake.droidModules.nixos-upstream）与
#                                 terminal.fonts（Termux 终端字体，不进 fontconfig）
#   flake.sysModules.font         system-manager（这台 Debian devbox）：只写 fonts.*，
#                                 上游 fontconfig 模块与那处 patch 在
#                                 modules/common/nixos-upstream.nix
#
# 所以各场景里都是 `with self.<class>Modules; [ … font … ]`，不需要记哪台机器用哪个名字
# （`fonts.fontconfig` 是 NixOS 的 option 名，和这里无关）。
#
# 放在一起的原因是每个 class 都得自己回答同一个问题：「Nix 里的字体怎么进
# fontconfig 的 <dir> 清单」。NixOS 有 fonts.fontconfig 模块，nix-darwin 有
# fonts.packages，Windows 侧是复制文件 + 写注册表，system-manager 靠上游的
# fontconfig 模块替换 /etc/fonts（见 nixos-upstream.nix，那里也解释了为什么上游文件
# 要删掉一行才能 import）。只看其中一个会以为改了它哪儿都生效。
let
  # NixOS 和 system-manager 共用的别名。monospace 两边不一样（NixOS 装了
  # FiraCode Nerd Font，devbox 用 CJK 包自带的 Noto Sans Mono CJK），所以在各自的
  # 模块里再叠加一条。
  defaultFonts = {
    serif = [
      "Noto Serif CJK SC"
      "Noto Serif"
    ];
    sansSerif = [
      "Noto Sans CJK SC"
      "Noto Sans"
    ];
    emoji = [ "Noto Color Emoji" ];
  };

  # 两边都需要的 Noto 一套。NixOS 再多两个大包（nerd-fonts、maple-mono）：
  # devbox 用不到，中文等宽由 Noto Sans Mono CJK 覆盖。
  notoPackages =
    pkgs:
    with pkgs;
    [
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-cjk-serif
      noto-fonts-color-emoji
    ];
in
{
  flake.nixosModules.font =
    { pkgs, ... }:
    {
      fonts.enableDefaultPackages = true;
      fonts.packages =
        notoPackages pkgs
        ++ (with pkgs; [
          nerd-fonts.fira-code
          maple-mono.NF-CN-unhinted
        ]);

      fonts.fontconfig = {
        enable = true;
        defaultFonts = defaultFonts // {
          monospace = [ "FiraCode Nerd Font" ];
        };
      };
    };

  # macOS：上游 fontconfig 模块（flake.darwinModules.nixos-upstream）生成 /etc/fonts，
  # 这里只写配置。
  #
  # `fonts.packages` 仍是 nix-darwin 自己的（装进 /Library/Fonts/Nix Fonts），上游
  # fontconfig.nix 会把它那几条 `<dir>` 写进 00-nixos-cache.conf，所以字体是可见的。
  # 缺的只是 macOS 自己的三个字体目录（Linux 那套 confPkg 不知道它们），用上游的
  # `fonts.fontconfig.confPackages` 补一个 conf.d 文件 —— NixOS 上加自定义规则也是
  # 这个方式，而不是去改 /etc/fonts（现在是 store 里的只读软链）。
  #
  # 迁移注意：/etc/fonts 从「两个文件」变成「整目录软链」，第一次 switch 前要先在
  # 每台 Mac 上 `sudo mv /etc/fonts /etc/fonts.before-nix-darwin`，否则 nix-darwin 的
  # activation 会 exit 2（/etc 里出现了它不认识的目录）。
  flake.darwinModules.font =
    { pkgs, inputs', ... }:
    let
      nur = inputs'.nur-packages.packages;

      macosFontDirs = pkgs.runCommand "macos-font-dirs" { } ''
        mkdir -p $out/etc/fonts/conf.d
        ln -s ${
          pkgs.writeText "fc-10-macos-font-dirs.conf" ''
            <?xml version="1.0"?>
            <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
            <fontconfig>
              <dir>/System/Library/Fonts</dir>
              <dir>/Library/Fonts</dir>
              <dir>~/Library/Fonts</dir>
            </fontconfig>
          ''
        } $out/etc/fonts/conf.d/10-macos-font-dirs.conf
      '';
    in
    {
      # List of fonts to install into /Library/Fonts/Nix Fonts（nix-darwin 的语义）。
      fonts.packages = with pkgs; [
        fira-code
        nur.fira-mono-italic
        # nerd-fonts.fira-code
        fira-mono
        nerd-fonts.symbols-only

        maple-mono.NF-CN-unhinted
      ];

      # 上游默认就是 true，写出来是为了显式、不受上游默认值变化影响。
      # fontconfig 本身（fc-list / fc-match）由上游模块塞进 environment.systemPackages。
      fonts.fontconfig.enable = true;

      fonts.fontconfig.confPackages = [ macosFontDirs ];
    };

  # Windows 侧（WSL）发哪些字体过去：逐个列出要复制的文件，每个文件会变成
  # 一条 file 资源（复制到 %LOCALAPPDATA%\Microsoft\Windows\Fonts）加一条
  # 注册表值（HKCU\...\Fonts\"<名字> (TrueType)"）。
  # 机制和 `fonts.files` 选项在独立仓库 nix-windows 里（那里的选项没有
  # `windows.` 前缀，整个 class 就是 Windows 侧）。
  #
  # 整包 16 个字重共 319 MB，Windows 侧只用得上这四个，所以不用通配符：
  # 包升级时多出来的字重不会被偷偷装进去。
  flake.windowsModules.font =
    { pkgs, ... }:
    let
      maple = pkgs.maple-mono.NF-CN-unhinted;
      file = name: "${maple}/share/fonts/truetype/${name}";
    in
    {
      fonts.files = [
        (file "MapleMono-NF-CN-Regular.ttf")
        (file "MapleMono-NF-CN-Bold.ttf")
        (file "MapleMono-NF-CN-Italic.ttf")
        (file "MapleMono-NF-CN-BoldItalic.ttf")
      ];
    };

  # nix-on-droid：字体/ fontconfig 的**配置**（上游模块与占位在
  # modules/common/nixos-upstream.nix 的 flake.droidModules.nixos-upstream 里）。
  #
  # 和 system-manager 那段不同的只有一点：nix-on-droid 没有 `fonts.fontconfig.enable`
  # 的占位，用的是上游声明（默认 true），这里写出来是为了显式、不受上游默认值变化影响。
  #
  # terminal.fonts 是另一回事：Termux 终端自己用的字体文件（不进 fontconfig），照旧。
  flake.droidModules.font = { pkgs, ... }: {
    fonts.fontconfig.enable = true;

    fonts.packages = notoPackages pkgs;

    fonts.fontconfig.defaultFonts = defaultFonts // {
      monospace = [ "Noto Sans Mono CJK SC" ];
    };

    terminal.fonts =
      let
        termuxFonts = pkgs.maple-mono.NF-CN-unhinted;
      in
      {
        regular = "${termuxFonts}/share/fonts/truetype/MapleMono-NF-CN-Regular.ttf";
        bold = "${termuxFonts}/share/fonts/truetype/MapleMono-NF-CN-Italic.ttf";
        italic = "${termuxFonts}/share/fonts/truetype/MapleMono-NF-CN-Bold.ttf";
        boldItalic = "${termuxFonts}/share/fonts/truetype/MapleMono-NF-CN-BoldItalic.ttf";
      };
  };

  # system-manager（非 NixOS 主机）：只有配置，没有机制。
  # 上游 NixOS 模块（config/fonts/{packages,fontconfig}.nix）、apparmor 占位、
  # `environment.etc.fonts.replaceExisting` 都在 modules/common/nixos-upstream.nix，
  # 所以这份配置必须和 flake.sysModules.nixos-upstream 出现在同一份系统配置里
  # （devbox 就是这么挂的）。
  #
  # 打开之后 /etc/fonts 就是 NixOS 那份 confPkg：fonts.conf（fontconfig 自带）、
  # conf.d/00-nixos-cache.conf（下面 fonts.packages 的 <dir>）、
  # conf.d/52-nixos-default-fonts.conf（下面的 defaultFonts），于是 Debian 的
  # /usr/share/fonts 和 Nix 的字体一起可见，`fc-match sans-serif` 会落到
  # Noto Sans CJK SC。
  flake.sysModules.font =
    { pkgs, ... }:
    {
      # 打开的是 system-manager 自己那个占位 option（默认 false）；上游那份声明
      # 已被 nixos-upstream.nix 删掉，不冲突。
      fonts.fontconfig.enable = true;

      fonts.packages = notoPackages pkgs;

      fonts.fontconfig.defaultFonts = defaultFonts // {
        monospace = [ "Noto Sans Mono CJK SC" ];
      };
    };
}
