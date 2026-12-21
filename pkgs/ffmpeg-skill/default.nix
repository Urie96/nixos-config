# 上游 https://github.com/kajisho5/ffmpeg-skill 的一份 pin：只装 skill 真正会读的
# 那几个文件，不装 tests/ evals/ demos/ site/ CHANGELOG（仓库约 28MB，payload 约
# 3.6MB）。真正包成 skill 的是 pkgs/skills/ffmpeg-skill。
#
# 单独做成一个带 src 的 derivation，是因为 nix-update 的更新单元必须是这样：
# 它按 eval 出来的 `unsafeGetAttrPos "src"` 定位文件，再替换 `version` 和
# `src.hash`；updater 又只认 `packages.<system>.<pkgs 下的目录名>`（见
# pkgs/updater/package.py），所以这个 attr 在 default.nix 里必须叫
# `ffmpeg-skill`。skill 本身在 `skills.ffmpeg-skill`，两层互不冲突
# （flake 的 packages 只收裸 derivation，`skills` 是带 recurseForDerivations 的
# attrset，不会被当成包）。
#
# 跟 release tag 而不是 main：上游 README 明确要求下游 pin tag —— `main` 上合并
# 了但还没发布的提交会和 npm 上的版本差一段时间。nix-update-args 因此是空文件
# （nix-update 的默认 stable 模式就按 tag 走）。
#
# 装的是 `npx ffmpeg-skill` 会装的那一套（package.json 的 `files` 列表）：
# SKILL.md / package.json / LICENSE / scripts / templates / mcp / 10 个
# references/*.md / docs/contract.md，少掉维护者日记 references/process-pitfalls.md
# 和 references/architecture.ja.md。package.json 不能省：scripts/_contract.py 从
# SKILL.md 旁边的 package.json 读自己的版本，缺了 `contract` 会把版本报成 unknown。
#
# 运行期依赖（脚本自己去解析，包内不带）：
# - ffmpeg / ffprobe 必须在这台机器的 PATH 上（scripts/_common/runner.py 的
#   `ffmpeg_exe` 只看 PATH，没有 --ffmpeg 参数；缺了会报 `kind: missing_tool`），
#   FFmpeg 6.1+ 且带 drawtext/subtitles/zscale 的完整构建；
# - python3 3.10+，只用标准库；
# - 字幕/文字类工具要系统有 fontconfig 和对应字体的字体（fc-match / fc-scan），
#   中文/韩文/日文只是「有字体就能画」，没有字体不是包能补的。
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "ffmpeg-skill";
  version = "4.40.43";

  src = fetchFromGitHub {
    owner = "kajisho5";
    repo = "ffmpeg-skill";
    tag = "v${finalAttrs.version}";
    hash = "sha256-8WqSu27t8yy8APSZEf5Ted2COU5UQBINto8F3hx5Ax4=";
  };

  # 纯文件 payload：没有 configure/build 步骤。
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/references $out/docs
    install -m644 SKILL.md package.json LICENSE $out/
    cp -r scripts templates mcp $out/
    install -m644 \
      references/architecture.md \
      references/ci-platform-pitfalls.md \
      references/devices.md \
      references/flags.md \
      references/gotchas.md \
      references/report.md \
      references/requests.md \
      references/scripts.md \
      references/timestamps.md \
      references/workflow.md \
      $out/references/
    install -m644 docs/contract.md $out/docs/
    # tarball 里不会有，但 cp -r 会把本地构建残留带进来的话这里兜住
    find $out -name __pycache__ -type d -prune -exec rm -rf {} +
    # 和上游 installer 对齐：bin/install.js 的 copyRecursive 对每个 .py 都
    # `chmodSync(dst, 0o755)`，所以 `npx ffmpeg-skill` 装出来的副本里所有 .py 都是
    # 755。git 里只有 29 个文件记了 100755（scripts/ 下 28 个入口 + mcp/server.py），
    # 直接 cp -r 会让 _contract.py、_common/*.py、crop.py 这些停在 644 —— 同一个
    # skill 两伸装的权限就不一样。SKILL.md 一律用 `python3 scripts/x.py` 调（不靠 x
    # 位），但有些 harness / agent 会直接执行脚本，让两边一致更省事。
    find $out -name '*.py' -exec chmod 755 {} +

    runHook postInstall
  '';

  meta = {
    description = "Pinned payload of kajisho5/ffmpeg-skill (41 local FFmpeg tools, contract and references)";
    homepage = "https://github.com/kajisho5/ffmpeg-skill";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
})
