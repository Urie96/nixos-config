{ self, ... }: {
  flake.nixosModules.selfhost = {
    imports = with self.nixosModules; [
      llama
      avahi
      kea
      umami
      nginx
      dashy
      music-assistant
      home-assistant
      freshrss
      btrbk
      navidrome
      music-tag-web
      gitea
      podman
      openlist
      aria2
      samba
      acme
      radicale
      mosquitto
      stash
      snapserver
      netease-cloud-music-api
      # apple-music-api
      esphome
      translate-server
      ddns-go
      vaultwarden
      # rsshub
      memos
      ntfy
      # pairdrop
      monitoring
      immich
      # paperless
      papiro
      jellyfin-server
      love-yue
      interval-web
      webdav
      harmonia
      cache-push
      apprise-server
      capdrop
      # llm-api-proxy
      postgresql
      lldap
      authelia
      audiobookshelf
      searx
      # calibre
      bookorbit
      # kosync
      ownfoil
      tgdl
      yt-dlp-web-ui
      # xiaozhi-server-rs
      # pi-server
    ];
  };
}
