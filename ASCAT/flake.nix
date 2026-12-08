{
  description = "ASCAT - Allele-Specific Copy number Analysis of Tumours, in a date-pinned R via nixR";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Date-pinned CRAN/Bioconductor. Deliberately does *not* follow nixpkgs:
    # nixR brings the nixpkgs matching its R/Bioconductor snapshot.
    nixR.url = "github:TyberiusPrime/nixR";
    # ASCAT is neither on CRAN nor Bioconductor - GitHub only.
    ascat-src = {
      url = "github:VanLoo-lab/ascat/v3.2.0";
      flake = false;
    };
    # alleleCounter - needed by ascat.prepareHTS (BAM/CRAM -> LogR/BAF)
    allelecount-src = {
      url = "github:cancerit/alleleCount/v4.3.0";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixR,
      ascat-src,
      allelecount-src,
    }:
    let
      # nixR only supports x86_64-linux.
      systems = [ "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      # nixR version keys are split on '_', so no underscores in here.
      version = "3.2.0";

      # Final date of Bioconductor 3.22 / R 4.5.3.
      # (nixR's 2026-04-29+ dates reference R 4.6.0, which it does not define yet.)
      rDate = "2026-04-28";

      # From ASCAT/DESCRIPTION (Imports; base packages are filtered by nixR).
      ascatDeps = [
        "data.table"
        "doParallel"
        "foreach"
        "GenomicRanges"
        "IRanges"
        "RColorBrewer"
        "S4Vectors"
      ];

      mkAlleleCounter =
        pkgs:
        pkgs.stdenv.mkDerivation {
          pname = "allelecounter";
          version = "4.3.0";
          src = allelecount-src;
          sourceRoot = "source/c";
          # the unit tests write ../testData/test10X.cnts
          postUnpack = "chmod -R u+w source/testData";

          buildInputs = [
            pkgs.htslib
            pkgs.zlib
            pkgs.bzip2
            pkgs.xz
          ];

          dontConfigure = true;

          # Upstream's 'all' target compiles against a static libhts.a from
          # its own htslib build, and reads VERSION via perl. Link the shared
          # nixpkgs htslib instead and build only binary + unit tests.
          makeFlags = [
            "VERSION=4.3.0"
            "HTSLOC=${pkgs.htslib}/include"
            "LFLAGS=-L${pkgs.htslib}/lib"
            "prefix=${pkgs.htslib}"
          ];
          buildFlags = [
            "make_bin"
            "./bin/alleleCounter"
          ];

          doCheck = true;
          checkTarget = "test";

          installPhase = ''
            runHook preInstall
            install -Dm755 bin/alleleCounter $out/bin/alleleCounter
            runHook postInstall
          '';

          meta = {
            description = "Allele counts at given loci in BAM/CRAM files (for ASCAT, Battenberg)";
            homepage = "https://github.com/cancerit/alleleCount";
            license = pkgs.lib.licenses.agpl3Plus;
            mainProgram = "alleleCounter";
            platforms = [ "x86_64-linux" ];
          };
        };

      mkAscatR =
        pkgs:
        {
          # Additional CRAN/Bioconductor packages for the same R,
          # e.g. [ "tidyverse" "BSgenome.Hsapiens.UCSC.hg38" ]
          extraRPackages ? [ ],
        }:
        let
          R = nixR.R_by_date {
            date = rDate;
            r_pkg_names = [
              "ASCAT"
              # DESCRIPTION 'Suggests' - used by the vignettes / plotting helpers
              "ggplot2"
              "plyr"
            ]
            ++ extraRPackages;
            additional_packages = {
              "ASCAT_${version}" = {
                # the R package lives in a subdirectory of the repo
                src = "${ascat-src}/ASCAT";
                r = ascatDeps;
              };
            };
          };
          alleleCounter = mkAlleleCounter pkgs;
        in
        # R/Rscript with alleleCounter on PATH, so ascat.prepareHTS works
        # with its default allelecounter_exe = "alleleCounter".
        pkgs.symlinkJoin {
          name = "ascat-R-${version}";
          paths = [
            R
            alleleCounter
          ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            for exe in R Rscript; do
              wrapProgram $out/bin/$exe --prefix PATH : ${alleleCounter}/bin
            done
          '';
          passthru = { inherit R alleleCounter; };
        };
    in
    {
      lib.mkAscatR = mkAscatR;

      packages = forAllSystems (
        pkgs:
        let
          ascat = mkAscatR pkgs { };
        in
        {
          inherit ascat;
          inherit (ascat) alleleCounter;
          default = ascat;
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.ascat ];
        };
      });
    };
}
