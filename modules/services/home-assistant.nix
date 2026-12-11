{
  flake.nixosModules.home-assistant =
    {
      inputs',
      ...
    }:
    let
      nur = inputs'.nur-packages.legacyPackages;
      # HA 实体用 nur 的 nixpkgs（26.11）里的 home-assistant，和
      # nur.hass-sonoff-lan / nur.hass-volc-tts（pkgs/hass-*/，各自用
      # fetchFromGitHub pin，nix-update 自动跟进）同一个 nixpkgs。具体要哪些集成是这台机器的选择，所以 override 放在这里：
      # 只改 extraComponents/extraPackages，不动 python3Packages，因此组件不用再
      # override 一次（NixOS 模块还会把 customComponents 的
      # propagatedBuildInputs 并进 extraPackages）。
      home-assistant = nur.home-assistant.override (oldArgs: {
        extraComponents = oldArgs.extraComponents or [ ] ++ [
          "esphome"
          "tasmota"
          "mqtt"
          "mobile_app"
          "google_translate"
          "ffmpeg"
          "zeroconf"
          "homekit"
          # "whisper"
          "piper"
          "mcp_server"
          "open_router"
          "matter"
          "wled"
          "music_assistant"
          "history"
        ];
        # extraComponents 只带上 HA 里的集成代码，不会自动装它们的 python
        # 依赖，所以这些包要单独列出来（模块自带的 extraPackages 选项只作用在
        # 模块一层，这里直接给包更直观）。
        extraPackages =
          ps: with ps; [
            pyatv
            aiohomekit
            python-otbr-api
            wyoming
          ];
      });
    in
    {
      services.home-assistant = {
        enable = true;
        package = home-assistant;
        customComponents = [
          nur.hass-sonoff-lan
          nur.hass-volc-tts
        ];
        config = {
          "automation ui" = "!include automations.yaml";
          "scene ui" = "!include scenes.yaml";
          "script ui" = "!include scripts.yaml";
          homeassistant = {
            name = "Urie Home";
            latitude = "39.9";
            longitude = "116.32";
          };
          # nginx反向代理需要
          http = {
            use_x_forwarded_for = true;
            trusted_proxies = [ "127.0.0.1" ];
          };
          mobile_app = { };
          mqtt = [ ];
          history = { };
          logbook = { };
        };
      };

      services.nginx.virtualHosts."hass.lubui.com" = {
        addSSL = true;
        useACMEHost = "lubui.com";

        locations."/" = {
          proxyPass = "http://127.0.0.1:8123";
          proxyWebsockets = true;
        };
      };
    };
}
