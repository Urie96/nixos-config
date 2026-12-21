{
  buildHomeAssistantComponent,
  home-assistant,
  fetchFromGitHub,
}:
buildHomeAssistantComponent rec {
  owner = "AlexxIT";
  domain = "sonoff";
  version = "3.13.3";

  src = fetchFromGitHub {
    inherit owner;
    repo = "SonoffLAN";
    rev = "v${version}";
    sha256 = "sha256-W0IdhnEVLkElp5thBwhOvCEdETQQKgPgpgA0/wUbeoc=";
  };

  dependencies = [ home-assistant.python3Packages.pycryptodome ];
}
