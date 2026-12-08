{
  description = "BRASS - BReakpoint AnalySiS: rearrangement calling via local assembly (cancerit)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # Date-pinned CRAN/Bioconductor. Deliberately does *not* follow nixpkgs:
    # nixR brings the nixpkgs matching its R/Bioconductor snapshot.
    nixR.url = "github:TyberiusPrime/nixR";

    brass-src = {
      url = "github:cancerit/BRASS/v6.3.4";
      flake = false;
    };
    # annotation of the rearrangements (grass.pl), needs VAGrENT's data classes
    grass-src = {
      url = "github:cancerit/grass/v2.1.1";
      flake = false;
    };
    vagrent-src = {
      url = "github:cancerit/VAGrENT/v3.5.0";
      flake = false;
    };
    # bg2bw - brass.pl's final step (abs. copy number bedGraph -> bigWig)
    cgpbigwig-src = {
      url = "github:cancerit/cgpBigWig/1.7.0";
      flake = false;
    };
    libbigwig-src = {
      url = "github:dpryan79/libBigWig/0.4.7";
      flake = false;
    };
    # ssearch36 - used to score remapping against microbial/viral sequences
    fasta36-src = {
      url = "github:wrpearson/fasta36/v36.3.8i_14-Nov-2020";
      flake = false;
    };
    # BRASS's Rsupport/libInstall.R installs this fork, not the Bioconductor package
    copynumber-src = {
      url = "github:Irrationone/copynumber/87d2663fe6b11c03cf6006b4ee9ed70450eacb5a";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixR,
      brass-src,
      grass-src,
      vagrent-src,
      cgpbigwig-src,
      libbigwig-src,
      fasta36-src,
      copynumber-src,
    }:
    let
      # nixR only supports x86_64-linux; fasta36's sse2 build is x86 as well.
      systems = [ "x86_64-linux" ];
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f (
            import nixpkgs {
              inherit system;
              # blat (from the kent source tree) is free for non-commercial
              # use only.
              config.allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) [ "blat" ];
            }
          )
        );

      version = "6.3.4";

      # Final date of Bioconductor 3.22 / R 4.5.3 (latest snapshot nixR has).
      rDate = "2026-04-28";

      mkBrassR =
        {
          extraRPackages ? [ ],
        }:
        nixR.R_by_date {
          date = rDate;
          # library() calls in perl/share/Rscripts/*.R + Rsupport/libInstall.R
          r_pkg_names = [
            "copynumber"
            "data.table"
            "gam"
            "MASS"
            "mgcv"
            "poweRlaw"
            "RColorBrewer"
            "stringr"
            "VGAM"
          ]
          ++ extraRPackages;
          additional_packages = {
            "copynumber_1.17.0" = {
              src = copynumber-src;
              r = [
                "BiocGenerics"
                "S4Vectors"
                "IRanges"
                "GenomicRanges"
                "hash"
              ];
            };
          };
        };
    in
    {
      lib.mkBrassR = mkBrassR;

      packages = forAllSystems (
        pkgs:
        let
          inherit (pkgs) lib perlPackages;

          # ---- external tools not in nixpkgs ---------------------------------

          # nixpkgs' kent only builds src/utils; blat lives in src/blat.
          blat = pkgs.kent.overrideAttrs (old: {
            pname = "blat";
            buildPhase = ''
              runHook preBuild

              export MACHTYPE=$(uname -m)
              export CFLAGS="-fPIC"
              export MYSQLINC=$(mysql_config --include | sed -e 's/^-I//g')
              export MYSQLLIBS=$(mysql_config --libs)
              export DESTBINDIR=$HOME/bin
              mkdir -p $HOME/bin/$MACHTYPE

              cd ./src
              chmod +x ./checkUmask.sh
              ./checkUmask.sh

              make libs
              make -C jkOwnLib
              make -C blat

              runHook postBuild
            '';
            installPhase = ''
              runHook preInstall
              install -Dm755 -t $out/bin $(find $HOME/bin -type f -name blat)
              runHook postInstall
            '';
            meta = old.meta // {
              description = "BLAST-like alignment tool (from the kent source tree)";
              mainProgram = "blat";
            };
          });

          # BRASS ships velvet 1.2.10 and uses a 95-mer build as velvet[gh],
          # plus 31-mer builds as velvet31[gh] (same as its setup.sh).
          velvet = pkgs.stdenv.mkDerivation {
            pname = "velvet-brass";
            version = "1.2.10";
            src = "${brass-src}/distros/velvet_1.2.10.tgz";
            buildInputs = [ pkgs.zlib ];
            # old-style tentative definitions
            # 2012-era C: tentative definitions, and gzFile/AutoFile pointer
            # mixing that GCC >= 14 rejects by default.
            env.NIX_CFLAGS_COMPILE = "-fcommon -std=gnu17 -Wno-error=incompatible-pointer-types -Wno-error=implicit-function-declaration -Wno-error=int-conversion";
            dontConfigure = true;
            buildPhase = ''
              runHook preBuild
              # 'make clean' removes velvet*, so park the builds outside.
              mkdir -p ../velvet-bin
              make MAXKMERLENGTH=95 velveth velvetg
              mv velveth ../velvet-bin/velvet95h; mv velvetg ../velvet-bin/velvet95g
              make clean
              make velveth velvetg
              mv velveth ../velvet-bin/velvet31h; mv velvetg ../velvet-bin/velvet31g
              runHook postBuild
            '';
            installPhase = ''
              runHook preInstall
              install -Dm755 -t $out/bin ../velvet-bin/*
              ln -s velvet95h $out/bin/velveth
              ln -s velvet95g $out/bin/velvetg
              runHook postInstall
            '';
            meta = {
              description = "Velvet de novo assembler, MAXKMERLENGTH 95 + 31 builds as used by BRASS";
              homepage = "https://github.com/dzerbino/velvet";
              license = lib.licenses.gpl2Plus;
              platforms = lib.platforms.linux;
            };
          };

          fasta36 = pkgs.stdenv.mkDerivation {
            pname = "fasta36";
            version = "36.3.8i";
            src = fasta36-src;
            sourceRoot = "source/src";
            # the binary is written to ../bin
            postUnpack = "chmod -R u+w source";
            buildInputs = [ pkgs.zlib ];
            env.NIX_CFLAGS_COMPILE = "-fcommon";
            dontConfigure = true;
            makefile = "../make/Makefile.linux64_sse2";
            buildFlags = [ "ssearch36" ];
            enableParallelBuilding = true;
            installPhase = ''
              runHook preInstall
              install -Dm755 -t $out/bin ../bin/ssearch36
              runHook postInstall
            '';
            meta = {
              description = "FASTA sequence comparison package (only ssearch36 built)";
              homepage = "https://github.com/wrpearson/fasta36";
              license = lib.licenses.asl20;
              mainProgram = "ssearch36";
              platforms = [ "x86_64-linux" ];
            };
          };

          libBigWig = pkgs.stdenv.mkDerivation {
            pname = "libBigWig";
            version = "0.4.7";
            src = libbigwig-src;
            buildInputs = [ pkgs.curl ];
            dontConfigure = true;
            makeFlags = [ "prefix=${placeholder "out"}" ];
            preInstall = "mkdir -p $out/lib $out/include";
            meta = {
              description = "C library for handling bigWig files";
              homepage = "https://github.com/dpryan79/libBigWig";
              license = lib.licenses.mit;
              platforms = lib.platforms.linux;
            };
          };

          cgpBigWig = pkgs.stdenv.mkDerivation {
            pname = "cgpBigWig";
            version = "1.7.0";
            src = cgpbigwig-src;
            sourceRoot = "source/c";
            # the binaries are written to ../bin
            postUnpack = "chmod -R u+w source";
            buildInputs = [
              pkgs.htslib
              libBigWig
              pkgs.zlib
              pkgs.bzip2
              pkgs.xz
              pkgs.curl
              pkgs.libdeflate
            ];
            dontConfigure = true;
            makeFlags = [
              "HTSLOC=${pkgs.htslib}/include"
              "LFLAGS=-L${pkgs.htslib}/lib"
              "prefix=${libBigWig}"
              # upstream links a static libBigWig against curl's full static closure
              "LIBBWLIBS=-lBigWig -lcurl -lz -lm"
            ];
            preBuild = "mkdir -p ../bin";
            # libBigWig's API takes char**/uint32_t*; upstream passes const/int pointers.
            env.NIX_CFLAGS_COMPILE = "-Wno-error=incompatible-pointer-types";
            buildFlags = [
              "../bin/bg2bw"
              "../bin/bwcat"
              "../bin/bwjoin"
              "../bin/bam2bedgraph"
              "../bin/bam2bw"
              "../bin/bam2bwbases"
              "../bin/detectExtremeDepth"
            ];
            installPhase = ''
              runHook preInstall
              install -Dm755 -t $out/bin ../bin/*
              runHook postInstall
            '';
            meta = {
              description = "BigWig manipulation tools (bg2bw, bwcat, bam2bw, ...)";
              homepage = "https://github.com/cancerit/cgpBigWig";
              license = lib.licenses.agpl3Plus;
              platforms = lib.platforms.linux;
            };
          };

          # ---- biobambam2 (bamcollate2 / bamsort), not in nixpkgs ----------
          # (same as ../cgpPindel)

          libmaus2 = pkgs.stdenv.mkDerivation (finalAttrs: {
            pname = "libmaus2";
            version = "2.0.813";
            src = pkgs.fetchFromGitLab {
              owner = "german.tischler";
              repo = "libmaus2";
              rev = "${finalAttrs.version}-release-20221210220409";
              hash = "sha256-iP8ecrGbBzPdk4EAaSH+OZlqt2G+f3rnRnZOL/e4c8E=";
            };
            nativeBuildInputs = [
              pkgs.autoreconfHook
              pkgs.pkg-config
            ];
            buildInputs = [
              pkgs.zlib
              pkgs.boost
            ];
            # GCC >= 15 no longer pulls in <cstdint> transitively. GCC 16
            # defaults to C++20, where configure picks std::atomic<shared_ptr>,
            # which libmaus2 doesn't use correctly; C++17 => boost's version.
            env.CXXFLAGS = "-O2 -std=gnu++17 -include cstdint";
            enableParallelBuilding = true;
            meta = {
              description = "Collection of data structures and algorithms (biobambam2 backend)";
              homepage = "https://gitlab.com/german.tischler/libmaus2";
              license = lib.licenses.gpl3Plus;
              platforms = lib.platforms.linux;
            };
          });

          biobambam2 = pkgs.stdenv.mkDerivation (finalAttrs: {
            pname = "biobambam2";
            version = "2.0.185";
            src = pkgs.fetchFromGitLab {
              owner = "german.tischler";
              repo = "biobambam2";
              rev = "${finalAttrs.version}-release-20221211202123";
              hash = "sha256-ajkbIJ1tsOTncWUl6EJDG0eUQoN/QVyAT79EHoIHUvs=";
            };
            nativeBuildInputs = [
              pkgs.autoreconfHook
              pkgs.pkg-config
            ];
            buildInputs = [
              libmaus2
              pkgs.zlib
            ];
            configureFlags = [ "--with-libmaus2=${libmaus2}" ];
            env.CXXFLAGS = "-O2 -std=gnu++17 -include cstdint";
            enableParallelBuilding = true;
            meta = {
              description = "Tools for early stage alignment file processing";
              homepage = "https://gitlab.com/german.tischler/biobambam2";
              license = lib.licenses.gpl3Plus;
              platforms = lib.platforms.linux;
            };
          });

          # ---- Perl dependencies not in nixpkgs ----------------------------

          SetIntervalTree = perlPackages.buildPerlPackage {
            pname = "Set-IntervalTree";
            version = "0.12";
            src = pkgs.fetchurl {
              url = "mirror://cpan/authors/id/S/SL/SLOYD/Set-IntervalTree-0.12.tar.gz";
              hash = "sha256-b9QADkAilo4s5bg8B7GJIZ7xkl7Lcpd7Uqb312rbw0k=";
            };
            buildInputs = [ perlPackages.ExtUtilsCppGuess ];
            meta = {
              description = "Perform range-based lookups on sets of ranges";
              license = with lib.licenses; [
                artistic1
                gpl1Plus
              ];
            };
          };

          # provides Attribute::Abstract
          AttributeUtil = perlPackages.buildPerlPackage {
            pname = "Attribute-Util";
            version = "1.07";
            src = pkgs.fetchurl {
              url = "mirror://cpan/authors/id/D/DA/DANKOGAI/Attribute-Util-1.07.tar.gz";
              hash = "sha256-B3AnzzTyOqkYO3mYZK/l0T6gvsgT8H7Boyb5Vghq6fw=";
            };
            meta = {
              description = "Assorted general utility attributes (Abstract, Memoize, ...)";
              license = with lib.licenses; [
                artistic1
                gpl1Plus
              ];
            };
          };

          # provides Graph::Writer::Dot
          GraphReadWrite = perlPackages.buildPerlPackage {
            pname = "Graph-ReadWrite";
            version = "2.10";
            src = pkgs.fetchurl {
              url = "mirror://cpan/authors/id/N/NE/NEILB/Graph-ReadWrite-2.10.tar.gz";
              hash = "sha256-UWweqfrLmV28ONFzXViXSyOZhiVn5zG3KcjQvC7loUs=";
            };
            propagatedBuildInputs = with perlPackages; [
              Graph
              XMLParser
              XMLWriter
              ParseYapp
            ];
            meta = {
              description = "Modules for reading and writing directed graphs";
              license = with lib.licenses; [
                artistic1
                gpl1Plus
              ];
            };
          };

          MathCombinatorics = perlPackages.buildPerlPackage {
            pname = "Math-Combinatorics";
            version = "0.09";
            src = pkgs.fetchurl {
              url = "mirror://cpan/authors/id/A/AL/ALLENDAY/Math-Combinatorics-0.09.tar.gz";
              hash = "sha256-bvFaEAP+TX9J1UOAtdeZX1lQ15nkaq0oXXWKEuNtpkc=";
            };
            meta = {
              description = "Perform combinations and permutations on lists";
              license = with lib.licenses; [
                artistic1
                gpl1Plus
              ];
            };
          };

          # ---- cancerit Perl libraries -------------------------------------

          # Only the Perl library is needed (PCAP::Cli / Threaded / Bam / Bam::Bas).
          PCAP = perlPackages.buildPerlPackage {
            pname = "PCAP";
            version = "5.8.1";
            src = pkgs.fetchFromGitHub {
              owner = "cancerit";
              repo = "PCAP-core";
              rev = "5.8.1";
              hash = "sha256-5NyO7qC8SY4oetO7wSm1fKmDSABR7MdIeaw3PP9utgQ=";
            };
            propagatedBuildInputs = with perlPackages; [
              BioDBHTS
              BioPerl
              CaptureTiny
              ConstFast
              DataUUID
              FileWhich
              IPCSystemSimple
              JSON
              JSONXS
              SubExporterProgressive
              TermUI
              TryTiny
              YAML
            ];
            # The test-suite needs bwa/samtools/biobambam and network test data.
            doCheck = false;
            meta = {
              description = "NGS reference implementations and helper code for the ICGC/TCGA Pan-Cancer project";
              homepage = "https://github.com/cancerit/PCAP-core";
              license = lib.licenses.gpl2Plus;
            };
          };

          cgpVcf = perlPackages.buildPerlPackage {
            pname = "cgpVcf";
            version = "2.2.1";
            outputs = [ "out" ];
            src = pkgs.fetchFromGitHub {
              owner = "cancerit";
              repo = "cgpVcf";
              rev = "v2.2.1";
              hash = "sha256-tBpDRazWOh7NA9lmxbVpihk1RReJ7GxiJ8EccBzy4Ek=";
            };
            propagatedBuildInputs = with perlPackages; [
              ConstFast
              DataUUID
              DateTime
              IPCSystemSimple
              TestFatal
              pkgs.vcftools # provides Vcf.pm (already includes VAGrENT's vcfProcessLog patch)
            ];
            meta = {
              description = "Code for working with VCF files, CGP-style";
              homepage = "https://github.com/cancerit/cgpVcf";
              license = lib.licenses.agpl3Plus;
            };
          };

          vagrent = perlPackages.buildPerlPackage {
            pname = "VAGrENT";
            version = "3.5.0";
            outputs = [ "out" ];
            src = vagrent-src;
            buildInputs = [ perlPackages.FileShareDirInstall ];
            propagatedBuildInputs = with perlPackages; [
              AttributeUtil
              BioDBHTS
              BioPerl
              CaptureTiny
              ConfigIniFiles
              ConstFast
              FileShareDir
              FileType
              IPCSystemSimple
              LogLog4perl
              LWP
              SetIntervalTree
              SortKey
              TryTiny
              cgpVcf
            ];
            nativeCheckInputs = [ perlPackages.TextDiff ];
            meta = {
              description = "Variation Annotation GENeraTor - CGP variant consequence annotation";
              homepage = "https://github.com/cancerit/VAGrENT";
              license = lib.licenses.agpl3Plus;
            };
          };

          grass = perlPackages.buildPerlPackage {
            pname = "grass";
            version = "2.1.1";
            outputs = [ "out" ];
            src = grass-src;
            propagatedBuildInputs = with perlPackages; [
              AttributeUtil
              BioDBHTS
              BioPerl
              ConstFast
              SubExporterProgressive
              TryTiny
              PCAP
              cgpVcf
              vagrent
            ];
            nativeCheckInputs = [ perlPackages.TextDiff ];
            meta = {
              description = "Genome Rearrangements Annotation Software Suite (CGP)";
              homepage = "https://github.com/cancerit/grass";
              license = lib.licenses.agpl3Plus;
              mainProgram = "grass.pl";
            };
          };

          # ---- BRASS itself ------------------------------------------------

          R = mkBrassR { };

          # augment-bam, brass-group, filterout-bam (against the bundled cansam)
          brass-cpp = pkgs.stdenv.mkDerivation {
            pname = "brass-cpp";
            inherit version;
            src = brass-src;
            nativeBuildInputs = [
              pkgs.unzip
            ];
            buildInputs = [
              pkgs.zlib
              pkgs.boost
              pkgs.pstreams
            ];
            dontConfigure = true;
            buildPhase = ''
              runHook preBuild
              unzip -q distros/cansam.zip
              mv cansam-master cansam
              # GCC >= 15 no longer pulls in <cstdint> transitively.
              # 'lib' only: cansam's test programs no longer compile.
              make -C cansam CXXFLAGS="-O2 -include cstdint -I." lib
              # upstream generates this via 'perl -MBio::Brass', which needs
              # BRASS's Perl deps; it only carries the version string.
              echo '#define BRASS_VERSION "${version}"' > c++/version.inc
              make -C c++ CXXFLAGS="-O2 -include cstdint -I../cansam" augment-bam brass-group filterout-bam
              runHook postBuild
            '';
            installPhase = ''
              runHook preInstall
              install -Dm755 -t $out/bin c++/augment-bam c++/brass-group c++/filterout-bam
              runHook postInstall
            '';
            meta = {
              description = "BRASS C++ helpers (augment-bam, brass-group, filterout-bam)";
              homepage = "https://github.com/cancerit/BRASS";
              license = lib.licenses.agpl3Plus;
              platforms = lib.platforms.linux;
            };
          };

          runtimeTools = [
            brass-cpp
            R
            grass
            blat
            velvet
            fasta36
            cgpBigWig
            biobambam2 # bamcollate2, bamsort
            pkgs.exonerate # upstream: "central install of 2.2.0 is adequate"
            pkgs.bedtools
            pkgs.samtools
            pkgs.htslib # bgzip, tabix
            pkgs.coreutils
            pkgs.gnugrep
            pkgs.gzip
            pkgs.bash
          ];

          brass = perlPackages.buildPerlPackage {
            pname = "BRASS";
            inherit version;
            outputs = [ "out" ];
            src = brass-src;
            preConfigure = "cd perl";

            # Perl >= 5.39 dies on 'use Module LIST' for modules without an
            # import(); Path.pm has none and the function is called as a
            # class method anyway, so the import list was always a no-op.
            postPatch = ''
              substituteInPlace perl/bin/match_rg_patterns_to_library.pl \
                --replace-fail "use Sanger::CGP::Rearrangement::Path 'find_all_valid_paths';" \
                               "use Sanger::CGP::Rearrangement::Path;"
            '';

            nativeBuildInputs = [ pkgs.makeWrapper ];
            buildInputs = [ perlPackages.FileShareDirInstall ];
            propagatedBuildInputs = with perlPackages; [
              BioDBHTS
              BioPerl
              CaptureTiny
              ConstFast
              FileShareDir
              FileWhich
              Graph
              GraphReadWrite
              IPCRun
              IPCSystemSimple
              ListMoreUtils
              MathCombinatorics
              NumberFormat
              PerlIOgzip
              StatisticsBasic
              TemplateToolkit
              TryTiny
              PCAP
              cgpVcf
              grass
            ];
            nativeCheckInputs =
              with perlPackages;
              [
                TestFatal
                TextDiff
              ]
              ++ runtimeTools;

            postInstall = ''
              # Implement.pm::_which looks next to the running script first,
              # then on PATH.
              for f in $out/bin/*; do
                wrapProgram "$f" \
                  --prefix PERL5LIB : "$PERL5LIB:$out/${perlPackages.perl.libPrefix}" \
                  --prefix PATH : "$out/bin:${lib.makeBinPath runtimeTools}"
              done
            '';

            passthru = {
              inherit R runtimeTools;
            };

            meta = {
              description = "Rearrangement (structural variant) caller for paired tumour/normal NGS data";
              homepage = "https://github.com/cancerit/BRASS";
              license = lib.licenses.agpl3Plus;
              mainProgram = "brass.pl";
              platforms = [ "x86_64-linux" ];
            };
          };
        in
        {
          inherit
            blat
            velvet
            fasta36
            libBigWig
            cgpBigWig
            libmaus2
            biobambam2
            SetIntervalTree
            AttributeUtil
            GraphReadWrite
            MathCombinatorics
            PCAP
            cgpVcf
            vagrent
            grass
            R
            brass-cpp
            brass
            ;
          default = brass;
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.brass ];
        };
      });
    };
}
