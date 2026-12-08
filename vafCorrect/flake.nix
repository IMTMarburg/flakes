{
  description = "vafCorrect (cgpVaf) - variant allele fraction correction / multi-sample pileup for CGP SNV and indel calls";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    vafcorrect-src = {
      url = "github:cancerit/vafCorrect/5.7.4";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      vafcorrect-src,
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

          # Provides Attribute::Abstract; not in nixpkgs.
          AttributeUtil = perlPackages.buildPerlPackage {
            pname = "Attribute-Util";
            version = "1.07";
            src = pkgs.fetchurl {
              url = "mirror://cpan/authors/id/D/DA/DANKOGAI/Attribute-Util-1.07.tar.gz";
              hash = "sha256-B3AnzzTyOqkYO3mYZK/l0T6gvsgT8H7Boyb5Vghq6fw=";
            };
            meta = {
              description = "Assorted general utility attributes (Abstract, Alias, Memoize, ...)";
              license = with lib.licenses; [
                artistic1
                gpl1Plus
              ];
            };
          };

          # Commands run via `bash -c` / `system`.
          runtimeTools = [
            pkgs.exonerate
            pkgs.htslib # bgzip, tabix
            pkgs.bash
            pkgs.coreutils # sort, date
            pkgs.gnugrep
            pkgs.gzip
            perlPackages.perl
          ];

          vafcorrect = perlPackages.buildPerlPackage {
            pname = "vafCorrect";
            version = "5.7.4";

            src = vafcorrect-src;
            preConfigure = "cd perl";

            nativeBuildInputs = [ pkgs.makeWrapper ];
            propagatedBuildInputs = with perlPackages; [
              AttributeUtil
              BioDBHTS
              BioPerl
              CaptureTiny
              ConfigIniFiles
              ConstFast
              FileRemove
              FileShareDir
              FileType
              IPCSystemSimple
              LogLog4perl
              LWP
              MathRound
              TryTiny
              pkgs.vcftools # Vcf.pm
            ];
            nativeCheckInputs = [
              perlPackages.TestFatal
              pkgs.samtools # seq_cache_populate.pl
            ]
            ++ runtimeTools;

            # The test CRAMs point at a reference on a Sanger developer's
            # machine (UR:/nfs/users/...); resolve it by MD5 from a local
            # cache instead, as upstream's opt-build-local.sh does.
            preCheck = ''
              mkdir -p $TMPDIR/refcache
              zcat t/testData/genome.fa.gz > $TMPDIR/genome.fa
              perl ${pkgs.samtools}/bin/seq_cache_populate.pl -root $TMPDIR/refcache $TMPDIR/genome.fa
              export REF_CACHE=$TMPDIR/refcache/%2s/%2s/%s
              export REF_PATH=$REF_CACHE
            '';

            # The real script lives in libexec/ under its own name, because it
            # writes its $0 into the VCF header (wrapProgram's
            # `.cgpVaf.pl-wrapped` would end up there). It loads
            # $Bin/../config/log4perl.vaf.conf, so config/ sits next to bin/.
            postInstall = ''
              libexec=$out/libexec/vafCorrect
              mkdir -p $libexec/bin
              mv $out/bin/cgpVaf.pl $libexec/bin/
              install -Dm644 -t $libexec/config config/log4perl.vaf.conf

              makeWrapper $libexec/bin/cgpVaf.pl $out/bin/cgpVaf.pl \
                --prefix PERL5LIB : "$PERL5LIB:$out/${perlPackages.perl.libPrefix}" \
                --prefix PATH : "${lib.makeBinPath runtimeTools}"
            '';

            meta = {
              description = "Variant allele fraction (VAF) calculation and correction for CGP SNV/indel calls across samples";
              homepage = "https://github.com/cancerit/vafCorrect";
              license = lib.licenses.agpl3Plus;
              mainProgram = "cgpVaf.pl";
              platforms = [ "x86_64-linux" ];
            };
          };
        in
        {
          inherit AttributeUtil vafcorrect;
          default = vafcorrect;
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.vafcorrect ];
        };
      });
    };
}
