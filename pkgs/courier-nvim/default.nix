{
  lib,
  vimUtils,
  vimPlugins,
  neovim-unwrapped,
  fetchFromGitHub,
  git,
}:
vimUtils.buildVimPlugin {
  pname = "courier-nvim";
  version = "0-unstable-2026-12-01";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "courier.nvim";
    rev = "3e213ee5301bf5c672858b2e75cf1ee94539ee3f";
    hash = "sha256-ypF77jhF0TcwtNLit+ez94zuLW69wrnPWxszhOxYQBQ=";
  };

  # ftdetect/ftplugin + lua; the module must load with only this plugin on rtp.
  nvimRequireCheck = "courier";

  # Upstream ships mini.test suites (parse, command builders, real child
  # processes). tests/minit.lua clones mini.nvim unless $MINI_PATH is set, so
  # point it at the packaged copy instead of the network.
  doCheck = true;
  nativeCheckInputs = [
    neovim-unwrapped
    git
  ];
  checkPhase = ''
    runHook preCheck

    export HOME="$TMPDIR"
    export MINI_PATH=${vimPlugins.mini-nvim}

    ${lib.getExe neovim-unwrapped} -l tests/minit.lua

    runHook postCheck
  '';

  # Upstream has no LICENSE file, so no meta.license.
  meta = {
    description = "Write a request in a file, deliver it, watch the response land in a side window";
    homepage = "https://github.com/Urie96/courier.nvim";
  };
}
