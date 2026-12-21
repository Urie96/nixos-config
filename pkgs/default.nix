{
  pkgs ? import <nixpkgs> { },
}:

let
  hackbook-web = pkgs.callPackage ./pkgs/hackbook-web { };

  # 上游 pin 单独成一个包，好让 nix-update 能更新它（见该文件开头）。
  mattpocock-skills = pkgs.callPackage ./pkgs/mattpocock-skills { };
  ui-ux-pro-max-skill = pkgs.callPackage ./pkgs/ui-ux-pro-max-skill { };
  anthropic-skills = pkgs.callPackage ./pkgs/anthropic-skills { };
  # ffmpeg-skill 的 skill payload pin；skill 本体在 pkgs/skills/ffmpeg-skill，
  # 见该文件开头为什么 attr 名必须叫 ffmpeg-skill（updater 按目录名找 attr）。
  ffmpeg-skill = pkgs.callPackage ./pkgs/ffmpeg-skill { };
  # diagram-design 的 skill payload pin；skill 本体在 pkgs/skills/diagram-design。
  # 同理，这个 attr 名必须叫 `diagram-design`（updater 按 pkgs/ 下的目录名找
  # `packages.<system>.<name>`，nix-update 也只认这个名字对得上）。
  diagram-design = pkgs.callPackage ./pkgs/diagram-design { };
in
{
  updater = pkgs.callPackage ./pkgs/updater { };
  nivv = pkgs.callPackage ./pkgs/nivv { };

  inherit mattpocock-skills;
  inherit ui-ux-pro-max-skill;
  inherit anthropic-skills;
  # 这个 attr 名必须是 `ffmpeg-skill`：updater 按 pkgs/ 下的目录名找
  # `packages.<system>.<name>`（pkgs/updater/package.py），nix-update 也只认
  # 这两个名字对得上。skill 本体在 skills.ffmpeg-skill，不在 packages 里。
  inherit ffmpeg-skill;
  inherit diagram-design;
  skills = import ./pkgs/skills {
    inherit
      pkgs
      mattpocock-skills
      ui-ux-pro-max-skill
      anthropic-skills
      ;
    # 传进去叫 ffmpeg-skill-src / diagram-design-src，免得和下面
    # `skills.ffmpeg-skill`、`skills.diagram-design` 这些 skill 名字在同一个
    # attrset 里撞车。
    ffmpeg-skill-src = ffmpeg-skill;
    diagram-design-src = diagram-design;
  };
  piExtensions = import ./pkgs/piExtensions { inherit pkgs; };

  # HA 本体就是 nixpkgs 的，不改；这里 export 只是为了让 nixos-config 能拿
  # 「和 hass-* 组件同一个 nixpkgs」的那个 HA 实例。要哪些集成
  # （extraComponents/extraPackages）属于部署选择，在 nixos-config 里 override。
  inherit (pkgs) home-assistant;
  # 组件只用 pkgs 里的 buildHomeAssistantComponent / python3Packages：override
  # 只改 HA 的 extraComponents/extraPackages，不碰 python3Packages，所以运行时
  # 那个 override 过的 HA 和这里的组件仍然链到同一套 python 包。
  hass-sonoff-lan = pkgs.callPackage ./pkgs/hass-sonoff-lan { };
  hass-volc-tts = pkgs.callPackage ./pkgs/hass-volc-tts { };

  ncmdump = pkgs.callPackage ./pkgs/ncmdump { };
  translate = pkgs.callPackage ./pkgs/translate { };
  flatnvim = pkgs.callPackage ./pkgs/flatnvim { };
  clipreview-nvim = pkgs.callPackage ./pkgs/clipreview-nvim { };
  courier-nvim = pkgs.callPackage ./pkgs/courier-nvim { };
  herdr-reviewr = pkgs.callPackage ./pkgs/herdr-reviewr { };
  keywrap = pkgs.callPackage ./pkgs/keywrap { };
  lazydeck = pkgs.callPackage ./pkgs/lazydeck { };
  preview = pkgs.callPackage ./pkgs/preview { };
  NeteaseCloudMusicApi = pkgs.callPackage ./pkgs/NeteaseCloudMusicApi { };
  tencent-cloud-update-ssl = pkgs.callPackage ./pkgs/tencent-cloud-update-ssl { };
  hackbook-web = hackbook-web;
  hackbook = pkgs.callPackage ./pkgs/hackbook { web = hackbook-web; };
  music-tag-web = pkgs.callPackage ./pkgs/music-tag-web { };
  yt-dlp-web-ui = pkgs.callPackage ./pkgs/yt-dlp-web-ui { };
  find-project-root = pkgs.callPackage ./pkgs/find-project-root { };
  fmt-file = pkgs.callPackage ./pkgs/fmt-file { };
  love-yue = pkgs.callPackage ./pkgs/love-yue { };
  apprise-server = pkgs.callPackage ./pkgs/apprise-server { };
  mac-ocr = pkgs.callPackage ./pkgs/mac-ocr { };
  cliclick = pkgs.callPackage ./pkgs/cliclick { };
  app-switch-watcher = pkgs.callPackage ./pkgs/app-switch-watcher { };
  confetti = pkgs.callPackage ./pkgs/confetti { };
  # sing-box = pkgs.callPackage ./pkgs/sing-box { };
  sing-box = pkgs.sing-box;
  llm-api-proxy = pkgs.callPackage ./pkgs/llm-api-proxy { };
  kosync = pkgs.callPackage ./pkgs/kosync { };
  ownfoil = pkgs.callPackage ./pkgs/ownfoil { };
  fira-code-italic = pkgs.callPackage ./pkgs/fira-code-italic { };
  fira-mono-italic = pkgs.callPackage ./pkgs/fira-mono-italic { };
  obscura = pkgs.callPackage ./pkgs/obscura { };

  pi-server = pkgs.callPackage ./pkgs/pi-server { };
  pi-durable-bot = pkgs.callPackage ./pkgs/pi-durable-bot { };
  xiaozhi-server-rs = pkgs.callPackage ./pkgs/xiaozhi-server-rs { };
  rime-cli = pkgs.callPackage ./pkgs/rime-cli { };
  skhd-zig = pkgs.callPackage ./pkgs/skhd-zig { };
  split-audio = pkgs.callPackage ./pkgs/split-audio { };
  slim-kitten = pkgs.callPackage ./pkgs/slim-kitten { };
  pick-window = pkgs.callPackage ./pkgs/pick-window { };
  copy = pkgs.callPackage ./pkgs/copy { };
  rbw = pkgs.callPackage ./pkgs/rbw { };
  xopen = pkgs.callPackage ./pkgs/xopen { };
  tgdl = pkgs.callPackage ./pkgs/tgdl { };
  apple-music-api = pkgs.callPackage ./pkgs/apple-music-api { };
  hacbrewpacklz = pkgs.callPackage ./pkgs/hacbrewpacklz { };
  baton = pkgs.callPackage ./pkgs/baton { };

  # binary
  kitty = pkgs.callPackage ./pkgs/kitty { };
  # raycast = pkgs.callPackage ./pkgs/raycast { };
  tinycast = pkgs.callPackage ./pkgs/tinycast { };
  # balenaetcher = pkgs.callPackage ./pkgs/balenaetcher { };
  # arc = pkgs.callPackage ./pkgs/arc { };
  # kicad = pkgs.callPackage ./pkgs/kicad { };
  # calibre = pkgs.callPackage ./pkgs/calibre { };
  # telegram = pkgs.callPackage ./pkgs/telegram { };
  # wechat = pkgs.callPackage ./pkgs/wechat { };
  # bambu-studio = pkgs.callPackage ./pkgs/bambu-studio { };
  # feishu = pkgs.callPackage ./pkgs/feishu { };
  # neteasemusic = pkgs.callPackage ./pkgs/neteasemusic { };
}
