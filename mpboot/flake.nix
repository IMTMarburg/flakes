{
  description = "MPBoot - fast phylogenetic maximum parsimony tree inference and bootstrap approximation";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Latest release.
    mpboot-src = {
      url = "github:diepthihoang/mpboot/v1.2";
      flake = false;
    };
    # Tip of the default branch: v1.2 + parsimony fixes for binary data and
    # for duplicate-sequence removal (not released yet).
    mpboot-unstable-src = {
      url = "github:diepthihoang/mpboot/28648696ff3fe8dc61e47dafd3195538476384b2";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      mpboot-src,
      mpboot-unstable-src,
    }:
    let
      # Hand-vectorised for x86 (SSE/AVX intrinsics via vectorclass).
      systems = [ "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      mkMpboot =
        pkgs:
        {
          src,
          version,
          # "avx" (upstream's recommended build, binary `mpboot-avx`) or
          # "sse4" (for CPUs without AVX, binary `mpboot`).
          simd ? "avx",
        }:
        pkgs.stdenv.mkDerivation {
          pname = "mpboot${pkgs.lib.optionalString (simd != "sse4") "-${simd}"}";
          inherit version src;

          nativeBuildInputs = [ pkgs.cmake ];
          buildInputs = [ pkgs.zlib ];

          # Use nixpkgs' zlib instead of the vendored zlib 1.2.7 (2012).
          postPatch = ''
            substituteInPlace gzstream.h \
              --replace-fail '#include "zlib-1.2.7/zlib.h"' '#include <zlib.h>'
            substituteInPlace CMakeLists.txt \
              --replace-fail 'add_subdirectory(zlib-1.2.7)' "" \
              --replace-fail ' zlibstatic ' ' z '

            # Passes a pllHardwareInfo** where pllHardwareInfo* is expected
            # (would scribble over the stack). Never called, but GCC >= 14
            # makes it a hard error; fix rather than silence it.
            substituteInPlace pllrepo/src/hardware.c \
              --replace-fail 'pll_probe_hardware (&hw);' 'pll_probe_hardware (hw);' \
              --replace-fail 'pll_probe_cpu (&hw);' 'pll_probe_cpu (hw);'
          '';

          cmakeFlags = [
            "-DIQTREE_FLAGS=${simd}"
            # cmake_minimum_required(VERSION 2.8) is rejected by CMake >= 4.
            "-DCMAKE_POLICY_VERSION_MINIMUM=3.5"
            # Pre-C++17 code (dynamic exception specifications, `throw(...)`).
            "-DCMAKE_CXX_STANDARD=14"
            "-DCMAKE_CXX_EXTENSIONS=ON"
            # K&R-style `void f();` prototypes, which C23 (GCC >= 15 default)
            # reads as `void f(void)`.
            "-DCMAKE_C_STANDARD=11"
          ];

          # Upstream's install rule wants examples/example.phy, which is not
          # in the repository.
          installPhase = ''
            runHook preInstall
            install -Dm755 -t $out/bin mpboot*
            runHook postInstall
          '';

          meta = {
            description = "Fast phylogenetic maximum parsimony tree inference and bootstrap approximation";
            homepage = "https://github.com/diepthihoang/mpboot";
            license = pkgs.lib.licenses.gpl2Plus;
            mainProgram = if simd == "sse4" then "mpboot" else "mpboot-${simd}";
            platforms = [ "x86_64-linux" ];
          };
        };
    in
    {
      lib.mkMpboot = mkMpboot;

      packages = forAllSystems (
        pkgs:
        let
          release = {
            src = mpboot-src;
            version = "1.2";
          };
          unstable = {
            src = mpboot-unstable-src;
            version = "1.2-unstable-2024-12-04";
          };
        in
        rec {
          mpboot = mkMpboot pkgs release;
          mpboot-sse4 = mkMpboot pkgs (release // { simd = "sse4"; });
          mpboot-unstable = mkMpboot pkgs unstable;
          mpboot-unstable-sse4 = mkMpboot pkgs (unstable // { simd = "sse4"; });
          default = mpboot;
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.mpboot ];
        };
      });
    };
}
