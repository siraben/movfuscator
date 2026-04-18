{
  lib,
  stdenv,
  binutils,
  gcc,
  gcc_multi,
  gnumake,
  patch,
  pkgsi686Linux,
  lcc-src,
}:

let
  # On x86_64 we need 32-bit libc; on i686 plain gcc is fine.
  cc = if stdenv.hostPlatform.system == "x86_64-linux" then gcc_multi else gcc;
  glibc32 = pkgsi686Linux.glibc;
in
stdenv.mkDerivation (finalAttrs: {
  pname = "movfuscator";
  version = "0-unstable-2026-04-18";

  src = ../.;

  nativeBuildInputs = [
    cc
    gnumake
    patch
    binutils
  ];

  dontConfigure = true;

  # Rewrite absolute /usr paths in host.c to nix store paths so the built movcc
  # driver can locate cpp/as/ld and ld-linux.so.2 both during this build (for
  # crt*.o, softfloat) and after install.
  postPatch = ''
    substituteInPlace movfuscator/host.c \
      --replace-fail '"/usr/bin/cpp"'         '"${cc}/bin/cpp"' \
      --replace-fail '"/usr/bin/as"'          '"${cc}/bin/as"' \
      --replace-fail '"/usr/bin/ld"'          '"${cc}/bin/ld"' \
      --replace-fail '"/lib/ld-linux.so.2"'   '"${glibc32}/lib/ld-linux.so.2"' \
      --replace-fail '"-I/usr/include"'       '"-I${glibc32.dev}/include"' \
      --replace-fail '"-L" LCCDIR "/gcc/32",' '"-L" LCCDIR "/gcc/32", "-L${glibc32}/lib",'
  '';

  # GCC 15 defaults to newer C; lcc's source needs legacy C.
  env.CFLAGS = "-std=gnu89";

  buildPhase = ''
    runHook preBuild

    cp -r ${lcc-src} lcc
    chmod -R u+w lcc

    # Build directly into $out so LCCDIR baked into lcc.o is final.
    export BUILDDIR="$out/share/movfuscator/build"
    mkdir -p "$BUILDDIR/include"
    cp -p -R lcc/include/x86/linux/* "$BUILDDIR/include"

    GCCLN=$(gcc --print-search-dirs | grep install | head -1 | cut -d ' ' -f 2-)
    ln -sfn "$GCCLN" "$BUILDDIR/gcc"

    for p in bind makefile enode gen expr lcc; do
      case "$p" in
        bind|enode|gen|expr) target=lcc/src/$p.c ;;
        makefile)            target=lcc/makefile ;;
        lcc)                 target=lcc/etc/lcc.c ;;
      esac
      patch -N -r - "$target" movfuscator/$p.patch
    done

    common_cflags='-std=gnu89 -g -O0 -fno-strict-aliasing -fcommon'
    make -C lcc HOSTFILE=../movfuscator/host.c \
      CFLAGS="$common_cflags"' -DLCCDIR=\"'"$BUILDDIR"'/\"' lcc
    make -C lcc BUILDDIR="$BUILDDIR" CFLAGS="$common_cflags" all

    ln -sfn lcc "$BUILDDIR/movcc"

    # crt libraries, both default and unobfuscated-control-flow variants.
    for crt in crt0 crtf crtd; do
      "$BUILDDIR/movcc" movfuscator/$crt.c -o "$BUILDDIR/$crt.o"    -c -Wf--$crt -Wf--q
      "$BUILDDIR/movcc" movfuscator/$crt.c -o "$BUILDDIR/''${crt}_cf.o" -c -Wf--$crt -Wf--q -Wf--no-mov-flow
    done

    # softfloat libraries, both variants.
    mkdir -p movfuscator/lib
    for variant in "" "_cf"; do
      cc_arg="$BUILDDIR/movcc"
      [ -n "$variant" ] && cc_arg="$cc_arg -Wf--no-mov-flow"
      make -C softfloat clean
      make -C softfloat CC="$cc_arg" softfloat32.o softfloat64.o softfloatfull.o
      for f in softfloat32 softfloat64 softfloatfull; do
        cp softfloat/$f.o movfuscator/lib/$f$variant.o
      done
    done
    make -C softfloat clean

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/share/movfuscator"
    cp -r movfuscator "$out/share/movfuscator/movfuscator"
    ln -s ../share/movfuscator/build/lcc "$out/bin/movcc"

    runHook postInstall
  '';

  meta = {
    description = "Single-instruction (mov-only) C compiler";
    homepage = "https://github.com/xoreaxeaxeax/movfuscator";
    license = lib.licenses.unlicense;
    platforms = [
      "x86_64-linux"
      "i686-linux"
    ];
    mainProgram = "movcc";
  };
})
