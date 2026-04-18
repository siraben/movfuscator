# Build a Nixpkgs stdenv whose `cc` is movfuscator. Downstream packages can
# then be built with movcc by overriding their stdenv.
#
# Extending pkgsCross.gnu32 via .extend re-runs stdenv bootstrap and trips
# bootstrap-file invariants when cc is swapped, so we derive the stdenv
# directly with stdenvAdapters and apply it per-package via .override.
{
  pkgs,
  movfuscator,
}:

let
  inherit (pkgs) lib;
  glibc32 = pkgs.pkgsi686Linux.glibc;

  movccUnwrapped = pkgs.runCommand "movcc-unwrapped" {
    inherit movfuscator;
    passthru = {
      isGNU = false;
      isClang = false;
    };
  } ''
    mkdir -p $out/bin
    substitute ${./movcc-shim.sh} $out/bin/movcc-shim \
      --subst-var-by bash        ${pkgs.bash} \
      --subst-var-by movfuscator ${movfuscator}
    chmod +x $out/bin/movcc-shim
    for name in cc gcc; do ln -s movcc-shim $out/bin/$name; done
  '';

  movccCC = pkgs.wrapCCWith {
    cc = movccUnwrapped;
    bintools = pkgs.wrapBintoolsWith {
      bintools = pkgs.binutils-unwrapped;
      libc = glibc32;
    };
    libc = glibc32;
  };
in
{
  inherit movccUnwrapped movccCC;
  stdenv = pkgs.stdenvAdapters.overrideCC pkgs.stdenv movccCC;
}
