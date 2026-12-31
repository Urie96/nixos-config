# Zen 的 Space 与固定标签页（pins），声明式管理。
#
# 数据来源：当前 profile 的 zen-sessions.jsonlz4（mozLz4 压缩）。重新导出用：
#
#   python3 scripts/mozlz4.py \
#     ~/Library/Application\ Support/zen/Profiles/default/zen-sessions.jsonlz4 | jq '.spaces'
#
# ⚠ 改这个文件后要先关掉 Zen 再 switch：activation 会解压 zen-sessions.jsonlz4、
#   跑 jq 合并、再压回去，浏览器开着时写入会被它自己的 session 保存覆盖。
# id 全部交给模块派生（stable-id.nix：sha256("space:<名>") / sha256("pin:<父id>/<名>")），
# 这里不写 id。派生 id 按属性路径走，所以：
#   - 改 space 的名字 = 换 uuid。旧 space 里的 tab 靠模块的 id-ledger 搬过去（它按
#     `spaces/<名>` 路径对比新旧 ledger；路径变了就在同类里按唯一叶子名、或唯一剩下的
#     旧/新对配对）。所以一次只改一个名字；配不上且 spacesForce = true 时旧 space 连同
#     里面的 tab 会被删掉。
#   - 改 pin 的 title = 换 id，同上靠 ledger 搬；配不上的话旧 pin 变「未声明」，因为本文件
#     没开 pinsForce，它不会被删，只会多出一条，手动删一次。
# 确实需要长期锁定某个 id（比如从浏览器里抄来的 space 必须保持不变）时再显式写 id，
# 但模块会对每个显式 id 打 warning（explicitIdWarnings），属于有意为之的提示。
#
# pins 写成列表，position 不手写（见下面 mkPins）：
#   position = (下标 + 1) * 100，列表顺序就是侧栏顺序。
{
  flake.homeModules.zen-browser =
    {
      lib,
      ...
    }:
    let
      # 条目里允许出现的键。没列出来的（拼错的）会直接报错，而不是在
      # 模块求值时报一句指向 hash 属性名的莫名其妙的话。
      # `id` 是逃生口（长期锁定某个 id），写了就会被模块的 explicitIdWarnings 警告。
      allowedKeys = [
        "title"
        "url"
        "container"
        "isEssential"
        "editedTitle"
        "isFolderCollapsed"
        "folderIcon"
        "id"
        "pins"
      ];

      # 条目列表 → spaces.*.pins。条目形如：
      #   { title = "GitHub"; url = "https://github.com/"; }
      #   { title = "视频"; isFolderCollapsed = true; pins = [ … ]; }   # 文件夹
      # 除了 title 以外都可以省略；pins 只在文件夹上用，isGroup 自动补。
      #
      # 属性名取 title：同 space（同文件夹）内必须唯一，否则 listToAttrs 会静默覆盖；
      # id 不写，交给模块按属性路径派生（所以 title 就是 pin 的身份）。
      mkPins =
        label: entries:
        let
          toEntry = idx: e: {
            name = e.title;
            value =
              removeAttrs e [ "pins" ]
              // {
                position = (idx + 1) * 100;
              }
              // lib.optionalAttrs (e ? pins) {
                isGroup = true;
                pins = mkPins "${label} / ${e.title}" e.pins;
              };
          };

          pins = lib.listToAttrs (lib.imap0 toEntry entries);
        in
        assert lib.assertMsg (lib.all (
          e: lib.all (k: lib.elem k allowedKeys) (lib.attrNames e)
        ) entries) "zen-browser: ${label} 的 pin 条目里有不认识的键，合法键见 allowedKeys";
        assert lib.assertMsg (
          lib.length entries == lib.length (lib.attrValues pins)
        ) "zen-browser: ${label} 里 pin 的 title 有重复，同名的只会保留最后一条";
        pins;
    in
    {
      programs.zen-browser.profiles.default = {
        spacesForce = true;

        spaces = {
          study = {
            position = 1000;
            icon = "📖";

            pins = mkPins "spaces.study" [
              {
                title = "视频";
                isFolderCollapsed = true;
                pins = [
                  {
                    title = "YouTube";
                    url = "https://www.youtube.com/";
                  }
                  {
                    title = "哔哩哔哩";
                    url = "https://www.bilibili.com/";
                  }
                ];
              }
              {
                title = "Reddit";
                url = "https://reddit.com/";
              }
              {
                title = "GitHub";
                url = "https://github.com/";
              }
              {
                title = "DeepSeek";
                url = "https://chat.deepseek.com/";
              }
              {
                title = "Gitea";
                url = "https://git.lubui.com:8443/urie";
              }
            ];

            # 渐变主题。注意 theme 是整对象替换（writer 里 $existing * $declared），
            # 这里漏写 colors 会把 Zen 里现有的渐变清成空列表。
            theme = {
              colors = [
                {
                  red = 107;
                  green = 125;
                  blue = 174;
                  algorithm = "analogous";
                  type = "explicit-lightness";
                  lightness = 55;
                  primary = true;
                  position = {
                    x = 81;
                    y = 84;
                  };
                }
                {
                  red = 144;
                  green = 107;
                  blue = 174;
                  algorithm = "analogous";
                  type = "explicit-lightness";
                  lightness = 55;
                  primary = false;
                  position = {
                    x = 189;
                    y = 43;
                  };
                }
                {
                  red = 107;
                  green = 174;
                  blue = 168;
                  algorithm = "analogous";
                  type = "explicit-lightness";
                  lightness = 55;
                  primary = false;
                  position = {
                    x = 43;
                    y = 193;
                  };
                }
              ];
              opacity = 0.5;
              texture = 0.0;
            };
          };

          work = {
            position = 2000;
            icon = "💼";

            routes = {
              "byted".reference = "byted.org";
              "bytedance".reference = "bytedance.net";
            };

            theme = {
              colors = [
                {
                  red = 217;
                  green = 199;
                  blue = 89;
                  algorithm = "analogous";
                  type = "explicit-lightness";
                  lightness = 60;
                  primary = true;
                  position = {
                    x = 225;
                    y = 237;
                  };
                }
                {
                  red = 126;
                  green = 217;
                  blue = 89;
                  algorithm = "analogous";
                  type = "explicit-lightness";
                  lightness = 60;
                  primary = false;
                  position = {
                    x = 164;
                    y = 252;
                  };
                }
                {
                  red = 217;
                  green = 91;
                  blue = 89;
                  algorithm = "analogous";
                  type = "explicit-lightness";
                  lightness = 60;
                  primary = false;
                  position = {
                    x = 253;
                    y = 181;
                  };
                }
              ];
              opacity = 0.5;
              texture = 0.0;
            };
          };
        };
      };
    };
}
