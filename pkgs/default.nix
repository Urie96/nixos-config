{
  pkgs ? import <nixpkgs> { },
}:

let
  hackbook-web = pkgs.callPackage ./hackbook-web { };

  # 上游 pin 单独成一个包，好让 nix-update 能更新它（见该文件开头）。
  mattpocock-skills = pkgs.callPackage ./mattpocock-skills { };
  ui-ux-pro-max-skill = pkgs.callPackage ./ui-ux-pro-max-skill { };
  anthropic-skills = pkgs.callPackage ./anthropic-skills { };
  # ffmpeg-skill 的 skill payload pin；skill 本体在 pkgs/skills/ffmpeg-skill，
  # 见该文件开头为什么 attr 名必须叫 ffmpeg-skill（updater 按目录名找 attr）。
  ffmpeg-skill = pkgs.callPackage ./ffmpeg-skill { };
  # diagram-design 的 skill payload pin；skill 本体在 pkgs/skills/diagram-design。
  # 同理，这个 attr 名必须叫 `diagram-design`（updater 按 pkgs/ 下的目录名找
  # `packages.<system>.<name>`，nix-update 也只认这个名字对得上）。
  diagram-design = pkgs.callPackage ./diagram-design { };
  capdrop = pkgs.callPackage ./capdrop { };
in
{
  updater = pkgs.callPackage ./updater { };
  nivv = pkgs.callPackage ./nivv { };

  inherit mattpocock-skills;
  inherit ui-ux-pro-max-skill;
  inherit anthropic-skills;
  # 这个 attr 名必须是 `ffmpeg-skill`：updater 按 pkgs/ 下的目录名找
  # `packages.<system>.<name>`（pkgs/updater/package.py），nix-update 也只认
  # 这两个名字对得上。skill 本体在 skills.ffmpeg-skill，不在 packages 里。
  inherit ffmpeg-skill;
  inherit diagram-design;
  inherit capdrop;
  skills = import ./skills {
    inherit
      pkgs
      mattpocock-skills
      ui-ux-pro-max-skill
      anthropic-skills
      capdrop
      ;
    # 传进去叫 ffmpeg-skill-src / diagram-design-src，免得和下面
    # `skills.ffmpeg-skill`、`skills.diagram-design` 这些 skill 名字在同一个
    # attrset 里撞车。
    ffmpeg-skill-src = ffmpeg-skill;
    diagram-design-src = diagram-design;
  };
  piExtensions = import ./piExtensions { inherit pkgs; };

  # HA 本体就是 nixpkgs 的，不改；这里 export 只是为了让 nixos-config 能拿
  # 「和 hass-* 组件同一个 nixpkgs」的那个 HA 实例。要哪些集成
  # （extraComponents/extraPackages）属于部署选择，在 nixos-config 里 override。
  inherit (pkgs) home-assistant;
  # 组件只用 pkgs 里的 buildHomeAssistantComponent / python3Packages：override
  # 只改 HA 的 extraComponents/extraPackages，不碰 python3Packages，所以运行时
  # 那个 override 过的 HA 和这里的组件仍然链到同一套 python 包。
  hass-sonoff-lan = pkgs.callPackage ./hass-sonoff-lan { };
  hass-volc-tts = pkgs.callPackage ./hass-volc-tts { };

  ncmdump = pkgs.callPackage ./ncmdump { };
  translate = pkgs.callPackage ./translate { };
  flatnvim = pkgs.callPackage ./flatnvim { };
  clipreview-nvim = pkgs.callPackage ./clipreview-nvim { };
  courier-nvim = pkgs.callPackage ./courier-nvim { };
  herdr-reviewr = pkgs.callPackage ./herdr-reviewr { };
  keywrap = pkgs.callPackage ./keywrap { };
  lazydeck = pkgs.callPackage ./lazydeck { };
  preview = pkgs.callPackage ./preview { };
  NeteaseCloudMusicApi = pkgs.callPackage ./NeteaseCloudMusicApi { };
  tencent-cloud-update-ssl = pkgs.callPackage ./tencent-cloud-update-ssl { };
  hackbook-web = hackbook-web;
  hackbook = pkgs.callPackage ./hackbook { web = hackbook-web; };
  music-tag-web = pkgs.callPackage ./music-tag-web { };
  yt-dlp-web-ui = pkgs.callPackage ./yt-dlp-web-ui { };
  find-project-root = pkgs.callPackage ./find-project-root { };
  fmt-file = pkgs.callPackage ./fmt-file { };
  love-yue = pkgs.callPackage ./love-yue { };
  apprise-server = pkgs.callPackage ./apprise-server { };
  mac-ocr = pkgs.callPackage ./mac-ocr { };
  cliclick = pkgs.callPackage ./cliclick { };
  app-switch-watcher = pkgs.callPackage ./app-switch-watcher { };
  confetti = pkgs.callPackage ./confetti { };
  # sing-box = pkgs.callPackage ./sing-box { };
  sing-box = pkgs.sing-box;
  llm-api-proxy = pkgs.callPackage ./llm-api-proxy { };
  kosync = pkgs.callPackage ./kosync { };
  ownfoil = pkgs.callPackage ./ownfoil { };
  papiro = pkgs.callPackage ./papiro { };
  fira-code-italic = pkgs.callPackage ./fira-code-italic { };
  fira-mono-italic = pkgs.callPackage ./fira-mono-italic { };
  obscura = pkgs.callPackage ./obscura { };

  pi-server = pkgs.callPackage ./pi-server { };
  pi-durable-bot = pkgs.callPackage ./pi-durable-bot { };
  xiaozhi-server-rs = pkgs.callPackage ./xiaozhi-server-rs { };
  rime-cli = pkgs.callPackage ./rime-cli { };
  skhd-zig = pkgs.callPackage ./skhd-zig { };
  split-audio = pkgs.callPackage ./split-audio { };
  slim-kitten = pkgs.callPackage ./slim-kitten { };
  pick-window = pkgs.callPackage ./pick-window { };
  copy = pkgs.callPackage ./copy { };
  rbw = pkgs.callPackage ./rbw { };
  xopen = pkgs.callPackage ./xopen { };
  tgdl = pkgs.callPackage ./tgdl { };
  apple-music-api = pkgs.callPackage ./apple-music-api { };
  hacbrewpacklz = pkgs.callPackage ./hacbrewpacklz { };
  baton = pkgs.callPackage ./baton { };

  # binary
  kitty = pkgs.callPackage ./kitty { };
  # raycast = pkgs.callPackage ./raycast { };
  tinycast = pkgs.callPackage ./tinycast { };
  # balenaetcher = pkgs.callPackage ./balenaetcher { };
  # arc = pkgs.callPackage ./arc { };
  # kicad = pkgs.callPackage ./kicad { };
  # calibre = pkgs.callPackage ./calibre { };
  # telegram = pkgs.callPackage ./telegram { };
  # wechat = pkgs.callPackage ./wechat { };
  # bambu-studio = pkgs.callPackage ./bambu-studio { };
  # feishu = pkgs.callPackage ./feishu { };
  # neteasemusic = pkgs.callPackage ./neteasemusic { };
}
