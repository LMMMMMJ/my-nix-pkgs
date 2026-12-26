{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchurl,
  buildGo127Module,
  go_1_27,
  buildNpmPackage,
  fetchNpmDeps,
  nodejs_24,
  python3,
  gnumake,
  gzip,
  zstd,
  binutils,
  coreutils,
  openssh,
}:

let
  sources = lib.importJSON ./sources.json;
  inherit (sources) version;
  src = fetchFromGitHub {
    owner = "Lee-xeo";
    repo = "Claude-Cage";
    rev = sources.revision;
    hash = sources.sha256;
  };

  # The separate guest Tailscale module requires at least Go 1.27.3.
  go = go_1_27.overrideAttrs (_: {
    version = "1.27.4";
    src = fetchurl {
      url = "https://go.dev/dl/go1.27.4.src.tar.gz";
      hash = "sha256-c8+4VxrsDAEXdofbhxY9Rqog6XeWcncokaoXZU2aYJk=";
    };
  });
  buildGo = buildGo127Module.override { inherit go; };

  web = buildNpmPackage {
    pname = "claude-cage-web";
    inherit version src;
    nodejs = nodejs_24;
    npmRoot = "ui";
    buildPhase = ''
      runHook preBuild
      npm --prefix ui run build
      runHook postBuild
    '';
    npmDeps = fetchNpmDeps {
      inherit src;
      sourceRoot = "source/ui";
      hash = "sha256-osgu8mfwf+rtFNxzgWFF68NVB6pth9cTqTg4ZsgZ4VU=";
    };
    nativeBuildInputs = [ python3 ];
    postPatch = ''
      substituteInPlace ui/scripts/prepare-vnc.mjs \
        --replace-fail '"uv",' '"python3",' \
        --replace-fail '"run", "--no-project", "python", ' ""
    '';
    installPhase = ''
      runHook preInstall
      cp -R internal/desktopclient/web "$out"
      runHook postInstall
    '';
  };

  tailnet =
    arch:
    buildGo {
      pname = "claude-cage-tailnet-${arch}";
      inherit version src;
      modRoot = "tools/tailnet";
      vendorHash = "sha256-LKxrAa7uaNz1jtUxcI+QKEdSqbW4lnHV9HxrgHnl8G4=";
      env = {
        GOOS = "linux";
        GOARCH = arch;
        CGO_ENABLED = "0";
      };
      doCheck = false;
      buildPhase = ''
        runHook preBuild
        go build -trimpath -ldflags '-s -w' -o cage-tailnet .
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        cp cage-tailnet "$out"
        runHook postInstall
      '';
    };

  # Use the proxy core and corresponding notices from the same upstream release.
  coreFrom = stdenvNoCC.mkDerivation {
    pname = "claude-cage-release-core";
    inherit version;
    src = fetchurl {
      url = "https://github.com/Lee-xeo/Claude-Cage/releases/download/v${version}/Cage-${version}-linux-amd64.deb";
      sha256 = sources.linuxAmd64DebSha256;
    };
    nativeBuildInputs = [
      binutils
      zstd
    ];
    dontUnpack = true;
    dontStrip = true;
    installPhase = ''
      runHook preInstall
      ar p "$src" data.tar.zst | tar -I zstd -x ./usr/lib/claude-cage/mihomo ./usr/lib/claude-cage/licenses/mihomo
      install -Dm755 usr/lib/claude-cage/mihomo "$out/bin/mihomo"
      mkdir -p "$out/share/licenses"
      cp -R usr/lib/claude-cage/licenses/mihomo "$out/share/licenses/"
      runHook postInstall
    '';
  };
in
buildGo {
  pname = "claude-cage-server";
  inherit version src;
  patches = [
    ./recover-container-network.patch
    ./nix-sandbox-tests.patch
  ];
  postPatch = ''
    substituteInPlace internal/cage/guest_services_dependencies_test.go \
      --replace-fail "/usr/bin/env" "${lib.getExe' coreutils "env"}"
  '';
  nativeCheckInputs = [ openssh ];
  vendorHash = "sha256-mJZM/aXXSgdmsyQ0nYc0dHXNevTwv5QE7gbCYGywg3I=";
  nativeBuildInputs = [
    gnumake
    python3
    gzip
  ];
  env.CGO_ENABLED = "0";

  buildPhase = ''
    runHook preBuild
    cp -R ${web}/. internal/desktopclient/web/
    gzip -n -c ${tailnet "amd64"} > internal/tailnetassets/assets/cage-tailnet-linux-amd64.gz
    gzip -n -c ${tailnet "arm64"} > internal/tailnetassets/assets/cage-tailnet-linux-arm64.gz
    make assets
    make -o cage-ui -o assets -o tailnet-assets cage VERSION=${version}
    runHook postBuild
  '';

  checkPhase = ''
    runHook preCheck
    go test -v ./internal/cage ./internal/containerenv ./internal/workbench -run 'TestBrowserLanguage|Test.*AuthBrowser|TestGuestServicesInstallAccountBrowserKeyringTools|TestGuestAPTInstallStepsRefreshIndexesAndPreserveStdin|TestContainerRecoveryRequiresMissingWorkerAndVerifiedIsolation|TestComponentUpdateAfterControllerHandoff'
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 _output/bin/cage "$out/lib/claude-cage/cage"
    ln -s ${coreFrom}/bin/mihomo "$out/lib/claude-cage/mihomo"
    mkdir -p "$out/bin" "$out/share/licenses/claude-cage"
    ln -s ../lib/claude-cage/cage "$out/bin/claude-cage-server"
    cp LICENSE NOTICE THIRD_PARTY_LICENSES "$out/share/licenses/claude-cage/"
    ln -s ${coreFrom}/share/licenses/mihomo "$out/share/licenses/claude-cage/mihomo"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test "$("$out/bin/claude-cage-server" --version)" = ${lib.escapeShellArg version}
    "$out/bin/claude-cage-server" verify-web-assets
    "$out/lib/claude-cage/mihomo" -v
    runHook postInstallCheck
  '';

  passthru = {
    upstreamRevision = sources.revision;
    inherit web tailnet;
  };

  meta = {
    description = "Headless Claude Cage control server with the upstream web workbench";
    homepage = "https://github.com/Lee-xeo/Claude-Cage";
    license = with lib.licenses; [
      mit
      gpl3Only
    ];
    mainProgram = "claude-cage-server";
    platforms = [ "x86_64-linux" ];
  };
}
