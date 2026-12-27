{
  lib,
  stdenvNoCC,
  fetchurl,
  python3,
  makeWrapper,
  herdr,
  herdr-core,
}:
stdenvNoCC.mkDerivation {
  pname = "herdr-migrate";
  version = "0-unstable-2026-12-27";
  src = fetchurl {
    url = "https://raw.githubusercontent.com/awslabs/cli-agent-orchestrator/119b3f5981cc8b723a4ccb795153c88dd2b3d3da/scripts/herdr_tui_to_app.py";
    hash = "sha256-GmER3lKrq+wmPMisXlpQjaclqRxe17KkyEJnVe/MG9o=";
  };
  dontUnpack = true;
  nativeBuildInputs = [
    makeWrapper
    python3
  ];
  dontBuild = true;
  doCheck = true;
  checkPhase = ''
    cp "$src" upstream.py
    cp ${./migrate.py} migrate.py
    python upstream.py --self-test
    PYTHONPATH="$PWD" python ${./test.py}
  '';
  installPhase = ''
    install -Dm644 "$src" "$out/lib/herdr-migrate/upstream.py"
    install -Dm644 ${./migrate.py} "$out/lib/herdr-migrate/migrate.py"
    makeWrapper ${python3}/bin/python3 "$out/bin/herdr-migrate" \
      --prefix PATH : ${
        lib.makeBinPath [
          herdr
          herdr-core
        ]
      } \
      --add-flags "-E -s $out/lib/herdr-migrate/migrate.py"
  '';
  meta = {
    description = "Rebuild Herdr TUI workspaces and resume idle agent sessions on Herdr Core";
    homepage = "https://github.com/awslabs/cli-agent-orchestrator/blob/main/docs/herdr-app.md";
    license = lib.licenses.asl20;
    platforms = lib.platforms.linux;
    mainProgram = "herdr-migrate";
  };
}
