{
  # pulseaudio 是 nix-on-droid 上的一个常驻用户服务，由 dinit 托管
  # （见 modules/options/droid-dinit.nix）。
  flake.droidModules.audio =
    { pkgs, ... }:

    let
      pulseaudioRun = pkgs.writeScriptBin "pulseaudio-run" ''
        #!${pkgs.runtimeShell}

        # 每次都要干净地起：pid 文件还在就先杀掉记着的进程（失败忽略）再删文件，
        # 否则 stale pid 文件会让 pulseaudio 拒绝启动。

        runtime_dir="''${PULSE_RUNTIME_PATH:-/tmp/pulse-run}"
        pid_file="$runtime_dir/pid"

        if [ -f "$pid_file" ]; then
          old_pid="$(${pkgs.coreutils}/bin/tr -d '[:space:]' < "$pid_file" 2>/dev/null || true)"
          if [ -n "$old_pid" ]; then
            kill "$old_pid" 2>/dev/null || true
          fi
          rm -f "$pid_file"
        fi

        exec /data/data/com.termux.nix/files/home/.local/state/nix/profile/bin/pulseaudio --daemonize=no
      '';
    in
    {
      home-manager.config.dinit.services.pulseaudio = {
        command = pulseaudioRun;
        # 崩溃后一直拉回来（dinit 默认 10 秒内 3 次就放弃）。
        restart-limit-count = 0;
        restart-delay = 1;
        # 日志进内存环形缓冲，`dinitctl catlog pulseaudio` 看；不落盘，dinit 不轮转。
        log-type = "buffer";
        log-buffer-size = 65536;
      };

      build.activationAfter.installPulseaudio =
        let
          pulseaudioNarGz = pkgs.fetchurl {
            url = "https://github.com/Urie96/nixdroidpkgs/releases/download/v0.0.1/prebuilt.nar.gz";
            sha256 = "1qla663ghgnikpyp99ps89mlnxb3lkw7lw26cr77afpzakpsslk6";
          };
        in
        ''
          imported="$(${pkgs.gzip}/bin/gunzip -c "${pulseaudioNarGz}" | $DRY_RUN_CMD nix-store --import 2>/dev/null)"

          pulse_path="$(printf '%s\n' "$imported" | grep -E '/nix/store/.*-pulseaudio-android-' | head -n1)"
          test -n "$pulse_path"

          $DRY_RUN_CMD nix profile remove pulseaudio-android-aarch64-unknown-linux-android || true
          $DRY_RUN_CMD nix profile add "$pulse_path"
        '';

      environment.sessionVariables = {
        PULSE_SERVER = "unix:/tmp/pulse-run/native";
      };

      environment.etc."mpv/mpv.conf".text = ''
        ao=pulse
        # Disable Video Decode and Output
        vid=no
      '';

      environment.packages = with pkgs; [
        mpv
      ];
    };
}
