{
  description = "cgpPindel - Cancer Genome Project indel caller (modified pindel + Perl pipeline)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    cgppindel-src = {
      url = "github:cancerit/cgpPindel/v3.5.0";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      cgppindel-src,
    }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAllSystems (
        pkgs:
        let
          inherit (pkgs) lib perlPackages;

          # ---- biobambam2 (bamcollate2 / bamsort), not in nixpkgs ----------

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
              pkgs.boost # header-only use (atomic_shared_ptr)
            ];

            # - Written for older GCCs that pulled in <cstdint> transitively;
            #   GCC >= 15 no longer does.
            # - The sources build with -std=c++17, but configure probes for
            #   std::atomic<std::shared_ptr> using the compiler default (C++20
            #   since GCC 16), finds it, and the build then fails. Probing in
            #   C++17 too makes it fall back to boost::atomic_shared_ptr.
            # C++-only, so CXXFLAGS rather than NIX_CFLAGS_COMPILE.
            env.CXXFLAGS = "-O2 -std=c++17 -include cstdint";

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
              pkgs.boost # libmaus2's public headers include boost (see above)
            ];

            configureFlags = [ "--with-libmaus2=${libmaus2}" ];
            # same reasons as libmaus2
            env.CXXFLAGS = "-O2 -std=c++17 -include cstdint";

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

          # Only the Perl library is needed (PCAP::Cli / Threaded / Bam / Bam::Bas);
          # PCAP's own C tools and bwa wrappers are not used by cgpPindel.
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
            # Threaded.pm runs every job via `/usr/bin/time bash ...` and
            # reports failures via `tail | perl`: pin all of them to the store.
            postPatch = ''
              substituteInPlace lib/PCAP/Threaded.pm \
                --replace-fail '/usr/bin/time bash' '${lib.getExe pkgs.time} ${lib.getExe pkgs.bash}' \
                --replace-fail 'q(tail -n 10' 'q(${pkgs.coreutils}/bin/tail -n 10' \
                --replace-fail "| perl -ne" "| ${lib.getExe perlPackages.perl} -ne" \
                --replace-fail "q(perl -ne" "q(${lib.getExe perlPackages.perl} -ne"
            '';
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
            # no man pages => no devdoc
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
              # provides Vcf.pm
              pkgs.vcftools
            ];
            meta = {
              description = "Code for working with VCF files, CGP-style";
              homepage = "https://github.com/cancerit/cgpVcf";
              license = lib.licenses.agpl3Plus;
            };
          };

          # ---- cgpPindel itself --------------------------------------------

          perlDeps = with perlPackages; [
            BioDBHTS
            ConstFast
            FileWhich
            ListMoreUtils
            PerlIOgzip
            TryTiny
            SetIntervalTree
            PCAP
            cgpVcf
          ];

          runtimeTools = [
            pkgs.samtools
            pkgs.htslib # bgzip, tabix
            biobambam2 # bamcollate2, bamsort
            pkgs.gzip
            # pipelines run via `bash -c` (tee, wc, grep -P, ...)
            pkgs.bash
            pkgs.coreutils
            pkgs.gnugrep
            perlPackages.perl
          ];

          cgppindel = perlPackages.buildPerlPackage {
            pname = "cgpPindel";
            version = "3.5.0";

            src = cgppindel-src;
            preConfigure = "cd perl";

            nativeBuildInputs = [ pkgs.makeWrapper ];
            propagatedBuildInputs = perlDeps;
            nativeCheckInputs = with perlPackages; [ TestFatal ] ++ runtimeTools;

            postBuild = ''
              $CXX -O3 -o pindel ../c++/pindel.cpp
              $CXX -O3 -o filter_pindel_reads ../c++/filter_pindel_reads.cpp
            '';

            # The real scripts live in libexec/ under their own names, because
            # they write their $0 into the VCF headers (wrapProgram's
            # `.foo.pl-wrapped` would end up there). bin/ only has wrappers.
            # Implement.pm runs helpers from $FindBin::Bin (= libexec/) first,
            # and those inherit PERL5LIB/PATH from the outer wrapper.
            postInstall = ''
              libexec=$out/libexec/cgpPindel
              mkdir -p $libexec
              mv $out/bin/*.pl $libexec/
              install -Dm755 -t $libexec pindel filter_pindel_reads

              for f in $libexec/*; do
                makeWrapper "$f" "$out/bin/$(basename "$f")" \
                  --prefix PERL5LIB : "$PERL5LIB:$out/${perlPackages.perl.libPrefix}" \
                  --prefix PATH : "$libexec:${lib.makeBinPath runtimeTools}"
              done

              # FlagVcf rule sets, for `pindel.pl -f` / `-sf`.
              install -Dm644 -t $out/share/cgpPindel/rules rules/*.lst
            '';

            meta = {
              description = "Cancer Genome Project indel caller for somatic events in paired tumour/normal NGS data";
              homepage = "https://github.com/cancerit/cgpPindel";
              license = lib.licenses.agpl3Plus;
              mainProgram = "pindel.pl";
              platforms = [ "x86_64-linux" ];
            };
          };
        in
        {
          inherit
            libmaus2
            biobambam2
            SetIntervalTree
            PCAP
            cgpVcf
            cgppindel
            ;
          default = cgppindel;
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.cgppindel ];
        };
      });
    };
}
