{
  lib,
  rustPlatform,
}:
rustPlatform.buildRustPackage {
  pname = "find-project-root";
  version = "0.1.0";

  # Keep target/ and other build leftovers out of the store.
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
    ];
  };

  # No dependencies, but the lock file keeps builds reproducible.
  cargoLock.lockFile = ./Cargo.lock;

  meta = {
    description = "向上查找项目根目录（.git/Cargo.toml/go.mod/package.json 等标记）";
    mainProgram = "find-project-root";
    platforms = lib.platforms.unix;
  };
}
