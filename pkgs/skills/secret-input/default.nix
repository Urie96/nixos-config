# secret-input 的 skill 包：SKILL.md 来自 pkgs/capdrop 的源码，scripts/ 指向
# 包装过的 Node CLI。SKILL.md 里用 `<skill-dir>/scripts/secret-input` 调用，
# 包装器只负责把 nodejs 放进 PATH（宿主不需要自己装 Node）。
{
  lib,
  capdrop,
  nodejs,
  writeShellApplication,
  runCommand,
  mkSkill,
}:

let
  scripts = writeShellApplication {
    name = "secret-input";
    runtimeInputs = [ nodejs ];
    text = ''
      exec node ${capdrop.skillDir}/scripts/secret-input "$@"
    '';
  };

  skillSrc = runCommand "secret-input-skill-src" { } ''
    mkdir -p $out
    cp ${capdrop.skillDir}/SKILL.md $out/SKILL.md
  '';
in
mkSkill {
  name = "secret-input";
  src = skillSrc;
  scripts = scripts;

  meta = {
    description = "Agent skill: collect credentials via a browser form into a local CLI's environment";
    homepage = "https://github.com/Urie96/capdrop";
    platforms = lib.platforms.all;
    mainProgram = "secret-input";
  };
}
