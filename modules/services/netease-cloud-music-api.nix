{
  flake.nixosModules.netease-cloud-music-api =
    {
      self',
      ...
    }:
    let
      nur = self'.packages;
    in
    {
      systemd.services.netease-cloud-music-api = {
        after = [ "network.target" ];
        wantedBy = [ "multi-user.target" ];
        environment = {
          PORT = "3110";
        };
        serviceConfig = {
          Restart = "always";
          DynamicUser = true;
          ExecStart = "${nur.NeteaseCloudMusicApi}/bin/NeteaseCloudMusicApi";
        };
      };
    };
}
