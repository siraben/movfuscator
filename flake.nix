{
  description = "The M/o/Vfuscator - single-instruction C compiler";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    lcc-src = {
      url = "git+https://github.com/drh/lcc?rev=3b3f01b4103cd7b519ae84bd1122c9b03233e687";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, flake-utils, lcc-src }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "i686-linux" ] (system:
      let
        pkgs = import nixpkgs { inherit system; };

        # gcc_multi provides 32-bit libc on x86_64; on i686 plain gcc is fine.
        gccPkg = if system == "x86_64-linux" then pkgs.gcc_multi else pkgs.gcc;

        # 32-bit glibc (provides ld-linux.so.2 and i386 libc).
        glibc32 = pkgs.pkgsi686Linux.glibc;

        movfuscator = pkgs.stdenv.mkDerivation {
          pname = "movfuscator";
          version = "unstable-2026-04-18";

          src = ./.;

          nativeBuildInputs = [ gccPkg pkgs.gnumake pkgs.patch pkgs.binutils ];

          dontConfigure = true;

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

            # Rewrite absolute /usr paths in host.c to nix store paths so the
            # built movcc driver can locate cpp/as/ld and ld-linux.so.2 both
            # during this build (for crt*.o, softfloat) and after install.
            substituteInPlace movfuscator/host.c \
              --replace-fail '"/usr/bin/cpp"'       '"${gccPkg}/bin/cpp"' \
              --replace-fail '"/usr/bin/as"'        '"${gccPkg}/bin/as"' \
              --replace-fail '"/usr/bin/ld"'        '"${gccPkg}/bin/ld"' \
              --replace-fail '"/lib/ld-linux.so.2"' '"${glibc32}/lib/ld-linux.so.2"' \
              --replace-fail '"-I/usr/include"'     '"-I${glibc32.dev}/include"' \
              --replace-fail '"-L" LCCDIR "/gcc/32",' '"-L" LCCDIR "/gcc/32", "-L${glibc32}/lib",'

            patch -N -r - lcc/src/bind.c movfuscator/bind.patch
            patch -N -r - lcc/makefile   movfuscator/makefile.patch
            patch -N -r - lcc/src/enode.c movfuscator/enode.patch
            patch -N -r - lcc/src/gen.c   movfuscator/gen.patch
            patch -N -r - lcc/src/expr.c  movfuscator/expr.patch
            patch -N -r - lcc/etc/lcc.c   movfuscator/lcc.patch

            # GCC 15 defaults to newer C — LCC's source needs legacy C.
            export CFLAGS="-std=gnu89"

            make -C lcc HOSTFILE=../movfuscator/host.c \
              CFLAGS='-std=gnu89 -g -O0 -fno-strict-aliasing -fcommon -DLCCDIR=\"'"$BUILDDIR"'/\"' lcc
            make -C lcc BUILDDIR="$BUILDDIR" CFLAGS='-std=gnu89 -g -O0 -fno-strict-aliasing -fcommon' all

            ln -sfn lcc "$BUILDDIR/movcc"

            "$BUILDDIR/movcc" movfuscator/crt0.c -o "$BUILDDIR/crt0.o" -c -Wf--crt0 -Wf--q
            "$BUILDDIR/movcc" movfuscator/crtf.c -o "$BUILDDIR/crtf.o" -c -Wf--crtf -Wf--q
            "$BUILDDIR/movcc" movfuscator/crtd.c -o "$BUILDDIR/crtd.o" -c -Wf--crtd -Wf--q

            "$BUILDDIR/movcc" movfuscator/crt0.c -o "$BUILDDIR/crt0_cf.o" -c -Wf--crt0 -Wf--q -Wf--no-mov-flow
            "$BUILDDIR/movcc" movfuscator/crtf.c -o "$BUILDDIR/crtf_cf.o" -c -Wf--crtf -Wf--q -Wf--no-mov-flow
            "$BUILDDIR/movcc" movfuscator/crtd.c -o "$BUILDDIR/crtd_cf.o" -c -Wf--crtd -Wf--q -Wf--no-mov-flow

            mkdir -p movfuscator/lib

            make -C softfloat clean
            make -C softfloat CC="$BUILDDIR/movcc" softfloat32.o softfloat64.o softfloatfull.o
            cp softfloat/softfloat32.o   movfuscator/lib/softfloat32.o
            cp softfloat/softfloat64.o   movfuscator/lib/softfloat64.o
            cp softfloat/softfloatfull.o movfuscator/lib/softfloatfull.o

            make -C softfloat clean
            make -C softfloat CC="$BUILDDIR/movcc -Wf--no-mov-flow" softfloat32.o softfloat64.o softfloatfull.o
            cp softfloat/softfloat32.o   movfuscator/lib/softfloat32_cf.o
            cp softfloat/softfloat64.o   movfuscator/lib/softfloat64_cf.o
            cp softfloat/softfloatfull.o movfuscator/lib/softfloatfull_cf.o

            make -C softfloat clean

            runHook postBuild
          '';

          installPhase = ''
            runHook preInstall

            mkdir -p "$out/bin"
            cp -r movfuscator "$out/share/movfuscator/movfuscator"
            ln -s ../share/movfuscator/build/lcc "$out/bin/movcc"

            runHook postInstall
          '';

          meta = with pkgs.lib; {
            description = "The single instruction C compiler (mov-only)";
            homepage = "https://github.com/xoreaxeaxeax/movfuscator";
            license = licenses.unlicense;
            platforms = [ "x86_64-linux" "i686-linux" ];
          };
        };
        # A gcc-compatible shim around movcc. Nixpkgs' cc-wrapper and autotools
        # pass many flags movcc's lcc driver would reject or, worse, misread
        # (e.g. -B). This shim drops the incompatible flags and forwards the
        # rest to movcc. It is installed as both `cc` and `gcc` so tooling
        # that dispatches on either name finds it.
        movccUnwrapped = pkgs.runCommand "movcc-unwrapped" {
          inherit movfuscator;
          passthru = { isGNU = false; isClang = false; };
        } ''
          mkdir -p $out/bin
          cat > $out/bin/movcc-shim <<'SHIM'
          #!${pkgs.bash}/bin/bash
          # Filter gcc-style argv down to something movcc accepts.
          # lcc's driver treats unknown flags in link mode as ld options, so
          # flags like "-mno-omit-leaf-frame-pointer" reach ld and break it
          # (ld reads "-m no-omit-leaf-frame-pointer" as an emulation). Drop
          # everything that movcc can't possibly use.
          args=()
          skip_next=0
          for a in "$@"; do
            if [ $skip_next -eq 1 ]; then skip_next=0; continue; fi
            case "$a" in
              -m*) ;;                             # all -m* (march/mtune/mno-*)
              -O|-O0|-O1|-O2|-O3|-Os|-Og|-Oz) ;;
              -std=*|-ansi|-pedantic|-pedantic-errors) ;;
              -W*|-w) ;;                          # -Wall, -Wl,..., -W*
              -f*) ;;                             # fortify, stack-protector, PIE/PIC, etc.
              -g|-g0|-g1|-g2|-g3|-ggdb*|-gdwarf*) ;;
              -pipe|-pthread|-flto|-fuse-ld=*) ;;
              # Nix cc-wrapper sprays -B<path> which lcc reinterprets as
              # "path to rcc" — drop it entirely.
              -B*) ;;
              -isystem|--sysroot|-idirafter|--param) skip_next=1 ;;
              --sysroot=*) ;;
              *) args+=("$a") ;;
            esac
          done
          exec ${movfuscator}/bin/movcc "''${args[@]}"
          SHIM
          chmod +x $out/bin/movcc-shim
          for name in cc gcc; do ln -s movcc-shim $out/bin/$name; done
        '';

        # Real cc-wrapper wrapping the shim. libc/bintools are pinned to
        # 32-bit since movcc's output is always i386.
        movccCC = pkgs.wrapCCWith {
          cc = movccUnwrapped;
          bintools = pkgs.wrapBintoolsWith {
            bintools = pkgs.binutils-unwrapped;
            libc = glibc32;
          };
          libc = glibc32;
        };

        # Stdenv whose cc is movfuscator. Extending pkgsCross.gnu32 via
        # .extend tries to re-run stdenv bootstrap (with bootstrap-file
        # invariants that break when swapping cc), so we derive the stdenv
        # directly and apply it per-package via .override.
        stdenvMov = pkgs.stdenvAdapters.overrideCC pkgs.stdenv movccCC;

        # Minimal sanity demo: compile a tiny hello.c entirely with movcc via
        # the wrapped stdenv. No autotools, no gnulib.
        helloMinimal = stdenvMov.mkDerivation {
          pname = "hello-mov-minimal";
          version = "0";
          src = pkgs.writeTextDir "hello.c" ''
            #include <stdio.h>
            int main(void) { puts("hello from the mov-only C compiler"); return 0; }
          '';
          dontConfigure = true;
          buildPhase = "cc -o hello hello.c";
          installPhase = "mkdir -p $out/bin && cp hello $out/bin/";
        };
      in {
        packages.default = movfuscator;
        packages.movfuscator = movfuscator;
        packages.movccUnwrapped = movccUnwrapped;
        packages.helloMinimal = helloMinimal;
        packages.hello-mov = (pkgs.hello.override { stdenv = stdenvMov; })
          .overrideAttrs (_: {
            # Movcc emits i686 ELFs; the autoconf runtime probes would
            # otherwise reject the compiler as "cannot run C programs"
            # since the build host is x86_64.
            configureFlags = [ "--host=i686-pc-linux-gnu" ];
          });

        devShells.default = pkgs.mkShell {
          packages = [ gccPkg pkgs.gnumake pkgs.patch pkgs.git ];
        };
      });
}
