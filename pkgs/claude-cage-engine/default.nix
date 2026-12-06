{
  lib,
  stdenv,
  fetchurl,
  makeWrapper,
  bash,
  coreutils,
  iproute2,
  iptables,
  util-linux,
  gnugrep,
  gnused,
  procps,
}:

let
  sources = lib.importJSON ./sources.json;
  archives = map (artifact: fetchurl { inherit (artifact) url sha256; }) sources.artifacts.amd64;
  runtimePath = lib.makeBinPath [
    coreutils
    iproute2
    iptables
    util-linux
    gnugrep
    gnused
    procps
  ];
in
stdenv.mkDerivation {
  pname = "claude-cage-engine";
  version = sources.dockerVersion;
  dontUnpack = true;
  dontStrip = true;
  nativeBuildInputs = [
    makeWrapper
    bash
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin"
    for archive in ${lib.escapeShellArgs archives}; do
      tar -xzf "$archive" --strip-components=1 -C "$out/bin"
    done
    rm "$out/bin/dockerd-rootless-setuptool.sh"
    patchShebangs "$out/bin"
    wrapProgram "$out/bin/dockerd-rootless.sh" \
      --prefix PATH : "$out/bin:/run/wrappers/bin:${runtimePath}"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/docker" --version | grep -F 'Docker version ${sources.dockerVersion},'
    "$out/bin/dockerd" --version | grep -F 'Docker version ${sources.dockerVersion},'
    "$out/bin/rootlesskit" --version
    runHook postInstallCheck
  '';

  meta = {
    description = "Docker and RootlessKit runtime pinned by Claude Cage";
    homepage = "https://github.com/Lee-xeo/Claude-Cage";
    license = lib.licenses.asl20;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
