# Betterfox / BetterZen 的全部 prefs —— 抄自 yokoffing/Betterfox 的 zen/user.js
# （version 148，rev 067172a4b0dc90e78e5b8b94d9abfe6430c6a7be），按上游的顺序和分段
# 原样搬过来，只有值的语法换成了 Nix。
#
# 为什么抄成静态 attrset，而不是开 zen-browser-flake 的 presets.betterfox.enable：
# 那个 preset 在求值期对 fetchFromGitHub 的输出做 builtins.readFile
# （hm-module/lib/user-js-preset.nix:51）—— 就是 IFD。iets 求值器不构建任何
# derivation，碰到 IFD 直接失败（"import from derivation is not supported"）；
# 抄成常量之后求值不依赖任何构建。
#
# 这里和 default.nix 里的 settings 是同一个 profile 的 settings，平级合并。
# 唯一重复的键是 browser.shell.checkDefaultBrowser（两处都是 false），
# 等值定义由模块系统按 mergeEqualOption 合并，不冲突。
#
# 刷新上游：
#   1) 取 zen-browser 的 sources.json 里 addons.betterfox 的 rev / hash；
#   2) nix build --no-link --print-out-paths --impure --expr '
#        let f = builtins.getFlake (toString ./.);
#            pkgs = f.inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
#        in pkgs.fetchFromGitHub {
#             owner = "yokoffing"; repo = "Betterfox"; rev = "…"; hash = "…";
#           }'
#   3) 对照 <out>/zen/user.js 逐条更新下面的键。
#
# 上游的那些被注释掉的段（ZEN-SPECIFIC OVERRIDES / MY OVERRIDES / SMOOTHFOX，
# 当前都是空模板）没有搬进来；要启用其中某条，直接加到对应的
# programs.zen-browser.profiles.default.settings 里。

{
  flake.homeModules.zen-browser = {
    programs.zen-browser.profiles.default.settings = {
      # ---------- SECTION: SECUREFOX ----------

      # TRACKING PROTECTION
      "browser.contentblocking.category" = "strict";
      "browser.download.start_downloads_in_tmp_dir" = true;
      "browser.uitour.enabled" = false;
      "privacy.globalprivacycontrol.enabled" = true;

      # OCSP & CERTS / HPKP
      "security.OCSP.enabled" = 0;
      "privacy.antitracking.isolateContentScriptResources" = true;
      "security.csp.reporting.enabled" = false;

      # SSL / TLS
      "security.ssl.treat_unsafe_negotiation_as_broken" = true;
      "browser.xul.error_pages.expert_bad_cert" = true;
      "security.tls.enable_0rtt_data" = false;

      # DISK AVOIDANCE
      "browser.cache.disk.enable" = false;
      "browser.privatebrowsing.forceMediaMemoryCache" = true;
      "media.memory_cache_max_size" = 65536;
      "browser.sessionstore.interval" = 60000;

      # SHUTDOWN & SANITIZING
      "privacy.history.custom" = true;
      "browser.privatebrowsing.resetPBM.enabled" = true;

      # SPECULATIVE LOADING
      "network.http.speculative-parallel-limit" = 0;
      "network.dns.disablePrefetch" = true;
      "network.dns.disablePrefetchFromHTTPS" = true;
      "browser.urlbar.speculativeConnect.enabled" = false;
      "browser.places.speculativeConnect.enabled" = false;
      "network.prefetch-next" = false;

      # SEARCH / URL BAR
      "browser.urlbar.trimHttps" = true;
      "browser.urlbar.untrimOnUserInteraction.featureGate" = true;
      "browser.search.separatePrivateDefault.ui.enabled" = true;
      "browser.search.suggest.enabled" = false;
      "browser.urlbar.quicksuggest.enabled" = false;
      "browser.urlbar.groupLabels.enabled" = false;
      "browser.formfill.enable" = false;
      "network.IDN_show_punycode" = true;

      # HTTPS-ONLY MODE
      "dom.security.https_only_mode" = true;
      "dom.security.https_only_mode_error_page_user_suggestions" = true;

      # PASSWORDS
      "signon.formlessCapture.enabled" = false;
      "signon.privateBrowsingCapture.enabled" = false;
      "network.auth.subresource-http-auth-allow" = 1;
      "editor.truncate_user_pastes" = false;

      # EXTENSIONS
      "extensions.enabledScopes" = 5;

      # HEADERS / REFERERS
      "network.http.referer.XOriginTrimmingPolicy" = 2;

      # CONTAINERS
      "privacy.userContext.ui.enabled" = true;

      # VARIOUS
      "pdfjs.enableScripting" = false;

      # SAFE BROWSING
      "browser.safebrowsing.downloads.remote.enabled" = false;

      # MOZILLA
      "permissions.default.desktop-notification" = 2;
      "permissions.default.geo" = 2;
      "geo.provider.network.url" = "https://beacondb.net/v1/geolocate";
      "browser.search.update" = false;
      "permissions.manager.defaultsUrl" = "";
      "extensions.getAddons.cache.enabled" = false;

      # TELEMETRY
      "datareporting.policy.dataSubmissionEnabled" = false;
      "datareporting.healthreport.uploadEnabled" = false;
      "toolkit.telemetry.unified" = false;
      "toolkit.telemetry.enabled" = false;
      "toolkit.telemetry.server" = "data:,";
      "toolkit.telemetry.archive.enabled" = false;
      "toolkit.telemetry.newProfilePing.enabled" = false;
      "toolkit.telemetry.shutdownPingSender.enabled" = false;
      "toolkit.telemetry.updatePing.enabled" = false;
      "toolkit.telemetry.bhrPing.enabled" = false;
      "toolkit.telemetry.firstShutdownPing.enabled" = false;
      "toolkit.telemetry.coverage.opt-out" = true;
      "toolkit.coverage.opt-out" = true;
      "toolkit.coverage.endpoint.base" = "";
      "browser.newtabpage.activity-stream.feeds.telemetry" = false;
      "browser.newtabpage.activity-stream.telemetry" = false;
      "datareporting.usage.uploadEnabled" = false;

      # EXPERIMENTS
      "app.shield.optoutstudies.enabled" = false;
      "app.normandy.enabled" = false;
      "app.normandy.api_url" = "";

      # CRASH REPORTS
      "breakpad.reportURL" = "";
      "browser.tabs.crashReporting.sendReport" = false;

      # ---------- SECTION: PESKYFOX ----------

      # MOZILLA UI
      "extensions.getAddons.showPane" = false;
      "extensions.htmlaboutaddons.recommendations.enabled" = false;
      "browser.discovery.enabled" = false;
      "browser.shell.checkDefaultBrowser" = false;
      "browser.newtabpage.activity-stream.asrouter.userprefs.cfr.addons" = false;
      "browser.newtabpage.activity-stream.asrouter.userprefs.cfr.features" = false;
      "browser.preferences.moreFromMozilla" = false;
      "browser.aboutConfig.showWarning" = false;
      "browser.startup.homepage_override.mstone" = "ignore";
      "browser.aboutwelcome.enabled" = false;
      "browser.profiles.enabled" = true;

      # THEME ADJUSTMENTS
      "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
      "browser.compactmode.show" = true;
      "browser.privateWindowSeparation.enabled" = false;                       # WINDOWS

      # AI
      "browser.ml.enable" = false;
      "browser.ml.chat.enabled" = false;
      "browser.ml.chat.menu" = false;
      "browser.tabs.groups.smart.enabled" = false;
      "browser.ml.linkPreview.enabled" = false;

      # FULLSCREEN NOTICE
      "full-screen-api.transition-duration.enter" = "0 0";
      "full-screen-api.transition-duration.leave" = "0 0";
      "full-screen-api.warning.timeout" = 0;

      # URL BAR
      "browser.urlbar.trending.featureGate" = false;

      # NEW TAB PAGE
      "browser.newtabpage.activity-stream.default.sites" = "";
      "browser.newtabpage.activity-stream.showSponsoredTopSites" = false;
      "browser.newtabpage.activity-stream.feeds.section.topstories" = false;
      "browser.newtabpage.activity-stream.showSponsored" = false;
      "browser.newtabpage.activity-stream.showSponsoredCheckboxes" = false;

      # DOWNLOADS
      "browser.download.manager.addToRecentDocs" = false;

      # PDF
      "browser.download.open_pdf_attachments_inline" = true;

      # TAB BEHAVIOR
      "browser.bookmarks.openInTabClosesMenu" = false;
      "browser.menu.showViewImageInfo" = true;
      "findbar.highlightAll" = true;
      "layout.word_select.eat_space_to_next_word" = false;
    };
  };
}
