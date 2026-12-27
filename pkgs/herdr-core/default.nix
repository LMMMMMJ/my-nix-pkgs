{
  lib,
  rustPlatform,
  fetchFromGitHub,
  callPackage,
  runCommand,
  zig_0_16,
  git,
  python3,
  pkg-config,
  zstd,
  versionCheckHook,
  stdenv,
}:
let
  ghostty = fetchFromGitHub {
    owner = "ghostty-org";
    repo = "ghostty";
    rev = "1e5cdb865807abc990181efb8ebfa9122955cce2";
    hash = "sha256-WaOzgEyVokKpzYpd+TA12i8qO/4TyQPhH+RWDfvjKe0=";
  };
  uucode = fetchFromGitHub {
    owner = "jacobsandlund";
    repo = "uucode";
    rev = "9d55524551411b493cca41ca06363625d90aff1e";
    hash = "sha256-KZbp/0dlJc5BdxM19ZOXH74WEjEilTvzie/BjT1aYvw=";
  };
  # The TUI and Core use the same Zig 0.16 dependencies except for the
  # uucode version used by Core's pinned Ghostty submodule.
  zigDeps = callPackage ../herdr/build.zig.zon.nix {
    name = "herdr-core-zig-cache";
    inherit zstd;
    linkFarm =
      name: entries:
      runCommand name { } ''
        mkdir -p "$out"
        ${lib.concatMapStringsSep "\n" (entry: "cp -rL ${entry.path} $out/${entry.name}") entries}
        cp -rL ${uucode} "$out/uucode-0.2.0-ZZjBPuuFVgC8YZ8eld4fOKsZANLIhTFMzULQxhkLi1C7"
      '';
  };
  vt = stdenv.mkDerivation {
    pname = "herdr-core-ghostty-vt";
    version = "1.3.2-dev";
    src = ghostty;
    nativeBuildInputs = [
      git
      pkg-config
    ];
    buildPhase = ''
      export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global-cache"
      ${lib.getExe zig_0_16} build -Demit-lib-vt -Dapp-runtime=none -Demit-themes=false \
        -Doptimize=ReleaseFast -Dcpu=baseline -Dsimd=false \
        -Dtarget=${stdenv.hostPlatform.parsed.cpu.name}-linux-gnu --system ${zigDeps}
    '';
    installPhase = ''
      mkdir -p "$out/lib"
      cp -a zig-out/lib/libghostty-vt.so* "$out/lib/"
    '';
  };
in
rustPlatform.buildRustPackage {
  pname = "herdr-core";
  version = "0.1.23";
  src = fetchFromGitHub {
    owner = "herdrdev";
    repo = "herdr-core";
    rev = "d21484342a1431b018f41e753b328ad049983649";
    hash = "sha256-UcipgNmSPre+lsTXe5OxCuPXl0Q8sCBuJgGfkye5nQ4=";
  };
  cargoHash = "sha256-vZqzquKU41j3NeEGdzJc/EvTSaz/JDXiHFRlQ9nE0Ls=";
  # Core uses the ELF build ID to detect a client/server mismatch.
  env.RUSTFLAGS = "-C link-arg=-Wl,--build-id=sha1";
  nativeCheckInputs = [ python3 ];
  preCheck = ''
    export HOME="$TMPDIR" HC_TEST_TMPDIR="$TMPDIR"
  '';
  buildInputs = [ vt ];
  # Link just the shared VT API. The Zig archive also bundles runtime
  # objects whose unwind tables conflict with the Rust executable.
  postPatch = ''
    # These two tests bypass the upstream HC_TEST_TMPDIR override.
    substituteInPlace crates/herdr-core/src/{remote/tests,platform/systemd}.rs \
      --replace-fail /var/tmp /tmp
    cat > crates/ghostty-vt/build.rs <<'RS'
    fn main() {
        println!("cargo:rustc-env=GHOSTTY_VERSION=${vt.version}");
        println!("cargo:rustc-link-lib=ghostty-vt");
    }
    RS
  '';
  cargoTestFlags = [
    "--workspace"
    "--lib"
  ];
  postInstall = ''
    ln -s herdr-core "$out/bin/hc"
  '';
  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;
  postInstallCheck = ''
    "$out/bin/hc" schema >/dev/null
  '';
  meta = {
    description = "Terminal runtime for the Herdr mobile and desktop apps";
    homepage = "https://github.com/herdrdev/herdr-core";
    license = lib.licenses.asl20;
    platforms = lib.platforms.linux;
    mainProgram = "hc";
  };
}
