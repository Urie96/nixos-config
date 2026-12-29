{ self, ... }:
let
  homeModule =
    {
      config,
      pkgs,
      ...
    }:
    {
      config = {
        # vdirsyncer / khal / khard / todoman 现在统一由 Home Manager 管理。
        # 本地目录约定仍是：
        #   ~/.calendars/personal  -> Radicale personal
        #   ~/.calendars/work      -> Lark work
        #   ~/.contacts/contacts   -> Radicale contacts
        programs.vdirsyncer.enable = true;
        services.vdirsyncer.enable = true;
        systemd.user.services.vdirsyncer.Service = {
          Environment = [
            "PATH=${pkgs.rbw}/bin:/run/wrappers/bin:/run/current-system/sw/bin"
          ];
          ExecStartPre = "${config.programs.vdirsyncer.package}/bin/vdirsyncer discover";
        };

        programs.khal = {
          enable = true;
          locale = {
            timeformat = "%H:%M";
            dateformat = "%Y-%m-%d";
            longdateformat = "%Y-%m-%d";
            datetimeformat = "%Y-%m-%d %H:%M";
            longdatetimeformat = "%Y-%m-%d %H:%M";
          };
          settings = {
            default.default_calendar = "personal";
            view.theme = "light";
          };
        };

        programs.khard = {
          enable = true;
          settings = {
            general = {
              debug = false;
              default_action = "list";
              editor = "nvim";
              merge_editor = "nvim";
            };
            "contact table" = {
              display = "formatted_name";
              group_by_addressbook = false;
              reverse = false;
              show_nicknames = false;
              show_uids = true;
              sort = "formatted_name";
              localize_dates = true;
              preferred_phone_number_type = [
                "pref"
                "cell"
                "home"
              ];
              preferred_email_address_type = [
                "pref"
                "work"
                "home"
              ];
            };
            vcard = {
              private_objects = [
                "Jabber"
                "Skype"
                "Twitter"
              ];
              preferred_version = "3.0";
              search_in_source_files = false;
              skip_unparsable = false;
            };
          };
        };

        programs.todoman = {
          enable = true;
          extraConfig = ''
            default_list = "personal"
            date_format = "%Y-%m-%d"
            time_format = "%H:%M"
            default_priority = 5
            color = "auto"
            humanize = True
          '';
        };

        accounts.calendar = {
          basePath = ".calendars";
          accounts = {
            personal = {
              primary = true;
              local = {
                type = "filesystem";
                fileExt = ".ics";
              };
              remote = {
                type = "caldav";
                url = "https://caldav.lubui.com:8443/urie/personal/";
                userName = "urie";
                passwordCommand = [
                  "${pkgs.rbw}/bin/rbw"
                  "get"
                  "caldav.lubui.com"
                ];
              };
              vdirsyncer.enable = true;
              khal = {
                enable = true;
                color = "light blue";
              };
            };

            work = {
              local = {
                type = "filesystem";
                fileExt = ".ics";
              };
              remote = {
                type = "caldav";
                url = "https://caldav.larkoffice.com/u_unvi2037/609B3BBF-9D91-801C-609B-3BBF9D91801C/";
                userName = "u_unvi2037";
                passwordCommand = [
                  "${pkgs.rbw}/bin/rbw"
                  "get"
                  "lark caldav"
                ];
              };
              vdirsyncer.enable = true;
              khal = {
                enable = true;
                color = "light green";
              };
            };
          };
        };

        accounts.contact = {
          basePath = ".contacts";
          accounts.default = {
            local = {
              type = "filesystem";
              path = "${config.home.homeDirectory}/.contacts/contacts";
              fileExt = ".vcf";
            };
            remote = {
              type = "carddav";
              url = "https://caldav.lubui.com:8443/urie/contacts/";
              userName = "urie";
              passwordCommand = [
                "${pkgs.rbw}/bin/rbw"
                "get"
                "caldav.lubui.com"
              ];
            };
            vdirsyncer.enable = true;
            khard.enable = true;
          };
        };
      };
    };
in
{
  flake.homeModules.pim = homeModule;

  flake.nixosModules.pim = {
    hm.imports = [ self.homeModules.pim ];
  };
  flake.sysModules.pim = {
    hm.imports = [ self.homeModules.pim ];
  };
}
