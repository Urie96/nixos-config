{ self, ... }:
let
  homeModule =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      mkPasswordCommand = secret: [ "${pkgs.rbw}/bin/rbw" "get" "'${secret}'" ];

      # mblaze 的 filter 文件不支持注释行
      mblazeFilter = "text/html: ${pkgs.w3m}/bin/w3m -T text/html -dump -cols 100\n";

      mkMailAccount =
        name:
        {
          address,
          realName,
          displayName,
          imapHost,
          smtpHost,
          passwordSecret,
          primary ? false,
          imapAuthentication ? "plain",
          smtpAuthentication ? "plain",
          himalayaSettings ? { },
          himalayaAliases ? { },
        }:
        {
          inherit
            primary
            address
            realName
            ;
          userName = address;
          passwordCommand = mkPasswordCommand passwordSecret;

          imap = {
            host = imapHost;
            port = 993;
            authentication = imapAuthentication;
          };

          smtp = {
            host = smtpHost;
            port = 465;
            authentication = smtpAuthentication;
          };

          folders = {
            inbox = "INBOX";
            sent = null;
            drafts = null;
          };

          mbsync = {
            enable = true;
            subFolders = "Maildir++";
            create = "both";
            remove = "none";
            expunge = "both";
            patterns = [ "*" "!Virtual*" ];
            extraConfig.local = {
              # mbsync 的 Maildir++ 布局把账号根目录当 Inbox；folders.inbox 保持
              # INBOX 给 aerc/himalaya/mblaze 用，这里单独覆盖 mbsync 的 Inbox。
              Inbox = "${config.home.homeDirectory}/mail/${name}/";
            };
          };

          himalaya = {
            enable = true;
            settings = {
              "display-name" = displayName;
              email = address;
              mailbox.alias = { inbox = "INBOX"; } // himalayaAliases;
            } // himalayaSettings;
          };

          msmtp = {
            enable = true;
            extraConfig = {
              logfile = "${config.xdg.stateHome}/msmtp/msmtp.log";
            };
          };

          notmuch.enable = true;

          aerc = {
            enable = true;
            extraAccounts = {
              outgoing = "${pkgs.msmtp}/bin/msmtp -a ${name}";
              # mbsync 的 Maildir++ 账号根目录不会被 aerc 的 notmuch maildir
              # 集成显示成 INBOX，用 query-map 显式补一个 INBOX 入口。
              query-map = "${config.xdg.configHome}/aerc/notmuch-querymap-${name}";
            };
          };

          mblaze = {
            enable = true;
            sendMailCommand = "${pkgs.msmtp}/bin/msmtp -a ${name}";
          };
        };
    in
    {
      accounts.email = {
        maildirBasePath = "mail";
        accounts = {
          gmail = mkMailAccount "gmail" {
            primary = true;
            address = "lubui.com@gmail.com";
            realName = "lubui.com";
            displayName = "lubui.com";
            imapHost = "imap.gmail.com";
            smtpHost = "smtp.gmail.com";
            passwordSecret = "gmail imap";
            himalayaAliases = {
              archive = "[Gmail]/All Mail";
              sent = "[Gmail]/Sent Mail";
              drafts = "[Gmail]/Drafts";
              trash = "[Gmail]/Trash";
            };
          };

          qq = mkMailAccount "qq" {
            address = "urie96@qq.com";
            realName = "Yang Rui";
            displayName = "urie96";
            imapHost = "imap.qq.com";
            smtpHost = "smtp.qq.com";
            passwordSecret = "qq imap";
          };

          ustc = mkMailAccount "ustc" {
            address = "urie@mail.ustc.edu.cn";
            realName = "urie";
            displayName = "urie";
            imapHost = "mail.ustc.edu.cn";
            smtpHost = "mail.ustc.edu.cn";
            passwordSecret = "ustc imap";
            imapAuthentication = "login";
          };
        };
      };

      programs.himalaya = {
        enable = true;
        # 发信走 aerc / mblaze 的 msmtp，不在 himalaya-mcom 包装器里重复保存 Sent；
        # 避免要求每个账号都有本地 folders.sent。
        mblaze.saveSent = false;
        settings = {
          downloads-dir = "~/Downloads";
          envelope.list.page-size = 50;
          mailbox.alias.inbox = "INBOX";
        };
      };

      programs.aerc = {
        enable = true;
        includeDefaultBinds = true;
        extraBinds = {
          global = {
            "<C-j>" = ":prev-tab<Enter>";
            "<C-l>" = ":next-tab<Enter>";
          };
          messages = {
            "<Left>" = ":prev-folder<Enter>";
            "<Right>" = ":next-folder<Enter>";
          };
          # [view] 默认把 C-j/C-l 用作 next-part/open-link；这里也改成切账号，
          # 这样打开邮件时也能直接切。
          view = {
            "<C-j>" = ":prev-tab<Enter>";
            "<C-l>" = ":next-tab<Enter>";
          };
        };
        extraConfig = {
          general = {
            unsafe-accounts-conf = true;
            default-save-path = "~/Downloads";
          };
          ui = {
            styleset-name = "catppuccin";
            border-char-vertical = "│";
            border-char-horizontal = "─";
            index-format = "%D %-17.17n %s";
            timestamp-format = "2006-01-02 03:04 PM";
            sidebar-width = 25;
            preview-height = 10;
          };
          compose = {
            editor = "nvim";
            header-layout = "To|From,Subject";
            address-book-cmd = "khard email --parsable --remove-first-line %s";
          };
          filters = {
            "text/plain" = "wrap -w 100 | colorize";
            "text/html" = "! html";
            "text/calendar" = "calendar";
            "message/delivery-status" = "colorize";
            "message/rfc822" = "colorize";
            ".headers" = "colorize";
          };
        };
      };

      programs.mblaze = {
        enable = true;
        editor = "nvim";
      };

      home.packages = [ pkgs.w3m ];

      # mblaze 从 $MBLAZE/filter 读取 MIME 过滤器；默认 profile 在 ~/.mblaze，
      # 其他账号 profile 在 ~/.config/mblaze/<name>/。
      home.file.".mblaze/filter".text = mblazeFilter;

      xdg.stateFile."msmtp/.keep".text = "";

      programs.mbsync.enable = true;

      # 只在 Linux 上启用 Home Manager 的 mbsync timer；同步完成后立即更新
      # notmuch 索引，否则 aerc/notmuch 看到的还是旧邮件。
      services.mbsync = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        enable = true;
        frequency = "*:0/5";
        postExec = "${config.programs.notmuch.package}/bin/notmuch new";
      };

      programs.msmtp.enable = true;

      programs.notmuch = {
        enable = true;
        package = pkgs.notmuch.override { withEmacs = false; };
        settings = {
          database.mail_root = "${config.home.homeDirectory}/mail";
          maildir.synchronize_flags = true;
          user.name = "Yang Rui";
        };
      };

      # aerc 的 notmuch backend 用 query-map 补出各账号根 maildir 对应的 INBOX
      xdg.configFile = {
        "aerc/notmuch-querymap-gmail".text = "INBOX=folder:gmail\n";
        "aerc/notmuch-querymap-qq".text = "INBOX=folder:qq\n";
        "aerc/notmuch-querymap-ustc".text = "INBOX=folder:ustc\n";
        "mblaze/gmail/filter".text = mblazeFilter;
        "mblaze/qq/filter".text = mblazeFilter;
        "mblaze/ustc/filter".text = mblazeFilter;
      };
    };
in
{
  flake.homeModules.email = homeModule;

  flake.nixosModules.email = {
    hm.imports = [ self.homeModules.email ];
  };
  flake.sysModules.email = {
    hm.imports = [ self.homeModules.email ];
  };
}
