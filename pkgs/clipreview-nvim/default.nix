{
  lib,
  vimUtils,
  neovim-unwrapped,
  fetchFromGitHub,
  git,
}:
vimUtils.buildVimPlugin {
  pname = "clipreview-nvim";
  version = "0-unstable-2026-12-07";

  src = fetchFromGitHub {
    owner = "Urie96";
    repo = "clipreview.nvim";
    rev = "e56e3ce9e5cbffff1f8b7eba9666d9cd15ae3482";
    hash = "sha256-pYLV2TOp4G+hwRaABeTzOty6BFnYFDmRkhTeOEy3Wyo=";
  };

  # `require("clipreview")` must work with only this plugin on the runtimepath.
  nvimRequireCheck = "clipreview";

  # Upstream ships a headless test suite (extmark anchoring, payload shape,
  # clipboard honesty, persistence). It shells out to real `git`.
  doCheck = true;
  nativeCheckInputs = [
    neovim-unwrapped
    git
  ];
  checkPhase = ''
    runHook preCheck

    # persist tests write under stdpath("state"); the build sandbox has no $HOME.
    export HOME="$TMPDIR"
    export XDG_STATE_HOME="$TMPDIR/state"

    ${lib.getExe neovim-unwrapped} --headless --clean \
      --cmd "set rtp+=$PWD" -l tests/run.lua

    runHook postCheck
  '';

  meta = {
    description = "Code review comments from Neovim to your clipboard, exported as one agent-ready markdown payload";
    homepage = "https://github.com/l3aro/clipreview.nvim";
    license = lib.licenses.mit;
  };
}
