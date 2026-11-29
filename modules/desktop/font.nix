{
  flake.nixosModules.font =
    { pkgs, ... }:
    {
      fonts.enableDefaultPackages = true;
      fonts.packages = with pkgs; [
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-cjk-serif
        noto-fonts-color-emoji
        nerd-fonts.fira-code
        maple-mono.NF-CN-unhinted
      ];

      fonts.fontconfig = {
        enable = true;
        defaultFonts = {
          serif = [
            "Noto Serif CJK SC"
            "Noto Serif"
          ];
          sansSerif = [
            "Noto Sans CJK SC"
            "Noto Sans"
          ];
          monospace = [ "FiraCode Nerd Font" ];
          emoji = [ "Noto Color Emoji" ];
        };
      };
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

  flake.darwinModules.font =
    { pkgs, inputs', ... }:
    let
      nur = inputs'.nur-packages.packages;
    in
    {
      # List of fonts to install into /Library/Fonts/Nix Fonts.
      fonts.packages = with pkgs; [
        fira-code
        nur.fira-mono-italic
        # nerd-fonts.fira-code
        fira-mono
        nerd-fonts.symbols-only

        maple-mono.NF-CN-unhinted
      ];

      environment.systemPackages = with pkgs; [
        fontconfig
      ];

      environment.etc = {
        "fonts/fonts.conf".source = "${pkgs.fontconfig.out}/etc/fonts/fonts.conf";
        "fonts/conf.d/10-macos-font-dirs.conf".text = ''
          <?xml version="1.0"?>
          <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
          <fontconfig>
            <dir>/System/Library/Fonts</dir>
            <dir>/Library/Fonts</dir>
            <dir>~/Library/Fonts</dir>
          </fontconfig>
        '';
      };

    };

  flake.droidModules.font = { pkgs, ... }: {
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
}
