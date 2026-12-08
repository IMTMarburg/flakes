{
  description = "rtreefit - Bayesian branch timings for somatic phylogenies (Stan), in a date-pinned R via nixR";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Date-pinned CRAN/Bioconductor. Deliberately does *not* follow nixpkgs:
    # nixR brings the nixpkgs matching its R/Bioconductor snapshot.
    nixR.url = "github:TyberiusPrime/nixR";
    # GitHub only. The maintained fork (NickWilliamsSanger/rtreefit is
    # marked unsupported upstream).
    rtreefit-src = {
      url = "github:nangalialab/rtreefit/r1.2.1";
      flake = false;
    };
    # 'Depends' of rtreefit, GitHub only as well. HEAD (2.4.1) - the newest
    # tag (2.2.7) lags behind DESCRIPTION's version.
    rsimpop-src = {
      url = "github:nangalialab/rsimpop/2da4e6e7b3ddc75abd5c39104516a32d14bab878";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixR,
      rtreefit-src,
      rsimpop-src,
    }:
    let
      # nixR only supports x86_64-linux.
      systems = [ "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      # nixR version keys are split on '_', so no underscores in here.
      version = "1.2.1";
      rsimpopVersion = "2.4.1";

      # Final date of Bioconductor 3.22 / R 4.5.3 (latest snapshot nixR has).
      rDate = "2026-04-28";

      mkRtreefitR =
        {
          # Additional CRAN/Bioconductor packages for the same R,
          # e.g. [ "tidyverse" "ggtree" ]
          extraRPackages ? [ ],
        }:
        nixR.R_by_date {
          date = rDate;
          r_pkg_names = [
            "rtreefit"
            "rsimpop"
          ]
          ++ extraRPackages;
          additional_packages = {
            "rsimpop_${rsimpopVersion}" = {
              src = rsimpop-src;
              # DESCRIPTION Depends (no Imports / LinkingTo)
              r = [
                "phytools"
                "dplyr"
                "scales"
                "RColorBrewer"
                "truncdist"
                "data.table"
                "tidyr"
                "ggplot2"
              ];
            };
            "rtreefit_${version}" = {
              # 'configure' runs rstantools::rstan_config(), regenerating
              # src/stanExports_* from inst/stan against this rstan/StanHeaders.
              src = rtreefit-src;
              # DESCRIPTION Depends + Imports + LinkingTo
              r = [
                "ape"
                "rsimpop"
                "Rcpp"
                "rstan"
                "rstantools"
                "phytools"
                "BH"
                "RcppEigen"
                "RcppParallel"
                "StanHeaders"
              ];
            };
          };
        };
    in
    {
      lib.mkRtreefitR = mkRtreefitR;

      packages = forAllSystems (
        pkgs:
        let
          rtreefit = mkRtreefitR { };
        in
        {
          inherit rtreefit;
          default = rtreefit;
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.rtreefit ];
        };
      });
    };
}
