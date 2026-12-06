{
  lib,
  stdenv,
  fetchurl,
  binutils,
  zstd,
}:

let
  sources = lib.importJSON ./sources.json;
in
stdenv.mkDerivation {
  pname = "claude-cage-server";
  inherit (sources) version;
  src = fetchurl { inherit (sources) url sha256; };
  nativeBuildInputs = [
    binutils
    zstd
  ];
  dontUnpack = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    ar p "$src" data.tar.zst | tar --zstd -x
    app=usr/lib/claude-cage
    test "$(cat "$app/VERSION")" = ${lib.escapeShellArg sources.version}
    install -Dm755 "$app/cage" "$out/lib/claude-cage/cage"
    install -Dm755 "$app/mihomo" "$out/lib/claude-cage/mihomo"
    mkdir -p "$out/bin" "$out/share/licenses/claude-cage"
    ln -s ../lib/claude-cage/cage "$out/bin/claude-cage-server"
    cp -R "$app/licenses/." "$out/share/licenses/claude-cage/"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test "$("$out/bin/claude-cage-server" --version)" = ${lib.escapeShellArg sources.version}
    "$out/bin/claude-cage-server" verify-web-assets
    "$out/lib/claude-cage/mihomo" -v
    runHook postInstallCheck
  '';

  passthru.upstreamRevision = sources.revision;

  meta = {
    description = "Headless Claude Cage control server with the upstream web workbench";
    homepage = "https://github.com/Lee-xeo/Claude-Cage";
    license = with lib.licenses; [
      mit
      gpl3Only
    ];
    mainProgram = "claude-cage-server";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
