{
  lib,
  stdenv,
  rustPlatform,
  fetchFromGitHub,
  callPackage,
  runCommand,
  zig_0_16,
  zstd,
  pkg-config,
  git,
  versionCheckHook,
  cctools ? null,
  xcbuild ? null,
}:

let
  previewId = "2026-12-05-47171967debc";

  # 与官方 nix/package.nix 相同，预先提供 libghostty-vt 的 Zig 依赖。
  zigDeps = callPackage ./build.zig.zon.nix {
    name = "herdr-libghostty-vt-zig-cache";
    inherit zstd;
    linkFarm =
      name: entries:
      runCommand name { } ''
        mkdir -p "$out"
        ${lib.concatMapStringsSep "\n" (entry: ''
          cp -rL ${entry.path} "$out/${entry.name}"
        '') entries}
      '';
  };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "herdr";
  version = "0.9.5-preview.${previewId}";

  src = fetchFromGitHub {
    owner = "herdrdev";
    repo = "herdr";
    rev = "47171967debcccb0d1997e645df6247261b3cbaa";
    hash = "sha256-/d6+F42UJUE9KX0eTnCTJaJ5oelDofTupuSzmvg5szI=";
  };

  cargoHash = "sha256-hppCIcIEAbefGYz1PgHmGuwCcnsr5iS9WtjTA+gCI2M=";

  nativeBuildInputs = [
    git
    pkg-config
  ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [
    cctools
    xcbuild
  ];

  env = {
    HERDR_BUILD_CHANNEL = "preview";
    HERDR_BUILD_ID = previewId;
    HERDR_BUILD_COMMIT = finalAttrs.src.rev;
    LIBGHOSTTY_VT_OPTIMIZE = "ReleaseFast";
    LIBGHOSTTY_VT_SIMD = "true";
    LIBGHOSTTY_VT_ZIG_SYSTEM_DIR = zigDeps;
    ZIG = lib.getExe zig_0_16;
  };

  preBuild = ''
    export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global-cache"
    export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local-cache"
  '';

  # 运行终端解析库的原有测试，验证新的 Rust/Zig 和链接器组合。
  cargoTestFlags = [
    "--package=ghostty-vt"
    "--lib"
  ];
  # 这些图片文件测试硬编码 /var/tmp，Nix 构建用户不能写入该目录。
  checkFlags = [
    "--skip=pane_graphics_files::tests::"
    "--skip=native_source_tests::"
    "--skip=tests::kitty_file_image_survives_source_mutation_and_unlink"
  ];
  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;

  meta = {
    description = "Terminal workspace manager for AI coding agents";
    homepage = "https://herdr.dev";
    changelog = "https://github.com/herdrdev/herdr/releases/tag/preview-${previewId}";
    license = lib.licenses.asl20;
    mainProgram = "herdr";
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
  };
})
