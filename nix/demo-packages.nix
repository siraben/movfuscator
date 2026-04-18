# Demo packages: real upstream programs rebuilt entirely with movcc.
#
# Each one needs at least configureFlags = [ "--host=i686-pc-linux-gnu" ]
# because movcc emits i686 ELFs and autoconf would otherwise reject the
# compiler as "cannot run C programs" on an x86_64 build host.
{
  pkgs,
  movStdenv,
}:

let
  inherit (pkgs) lib;

  # i686 host triplet so autoconf doesn't try to run movcc-built binaries on
  # the x86_64 build host.
  crossHost = [ "--host=i686-pc-linux-gnu" ];
in
{
  # Minimal smoke test: compile a tiny hello.c entirely with movcc via the
  # wrapped stdenv. No autotools, no gnulib.
  hello-minimal = movStdenv.mkDerivation {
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

  hello = (pkgs.hello.override { stdenv = movStdenv; }).overrideAttrs (_: {
    configureFlags = crossHost;
  });

  which = (pkgs.which.override { stdenv = movStdenv; }).overrideAttrs (old: {
    configureFlags = crossHost;
    enableParallelBuilding = false;

    # which's configure probes a C++ compiler and preprocessor even though it
    # only compiles C. movcc is C-only — route everything through the C
    # compiler to pass the sanity check.
    preConfigure = ''
      export CXX=$CC
      export CXXCPP="$CC -E"
      export CPP="$CC -E"
    '';

    # lcc ships its own <limits.h> that lacks PATH_MAX.
    env = (old.env or { }) // {
      NIX_CFLAGS_COMPILE = "-DPATH_MAX=4096";
    };

    # which.c uses a C99 mid-block declaration that lcc (C89) rejects.
    patches = (old.patches or [ ]) ++ [ ./patches/which-hoist-c89-decl.patch ];
  });

  figlet = (pkgs.figlet.override { stdenv = movStdenv; }).overrideAttrs (old: {
    # figlet uses a plain Makefile, no configure.
    dontConfigure = true;

    # Disable TLF_FONTS: utf8.c (only compiled with TLF_FONTS) uses
    # u_char/arpa-inet/wchar which pull in glibc headers with 64-bit ull
    # constants that lcc rejects.
    makeFlags = [
      "prefix=$(out)"
      "CC=cc"
      "LD=cc"
      "XCFLAGS="
    ];

    # alloca is a gcc builtin (glibc's <alloca.h> expects __builtin_alloca,
    # which movcc lacks). Rewrite the one call site to malloc — the buffer
    # is short-lived and the leak is bounded per font open.
    patches = (old.patches or [ ]) ++ [ ./patches/figlet-alloca-to-malloc.patch ];

    # Test suite exercises TLF2 fonts, which we disabled above.
    doCheck = false;
    dontStrip = true;
  });

  sl = (pkgs.sl.override {
    stdenv = movStdenv;
    # 32-bit ncurses since movcc output is i686.
    ncurses = pkgs.pkgsi686Linux.ncurses;
  }).overrideAttrs (old: {
    # sl's Makefile has no configure step.
    dontConfigure = true;

    # sl.c has mid-block `int ...;` decls in add_sl/add_D51/add_C51 placed
    # after a small `if (NUMBER < 0) NUMBER = N;` guard. lcc (C89) rejects
    # these — hoist the decls above the guard.
    patches = (old.patches or [ ]) ++ [ ./patches/sl-hoist-c89-decls.patch ];

    # ncurses' curses.h emits `typedef bool NCURSES_BOOL;` and
    # `NCURSES_EXPORT(bool)` throughout. gcc's cpp unconditionally redefines
    # `bool` to the builtin `_Bool` via a system header before lcc sees the
    # token, so -Dbool=int gets overridden. Intercept at the lower level:
    # -D_Bool=int (lcc doesn't have `_Bool` either).
    makeFlags = (old.makeFlags or [ ]) ++ [ "CFLAGS=-D_Bool=int" ];
  });

  # Other packages attempted via parallel subagents but blocked by
  # fundamental lcc-vs-modern-toolchain walls — noted so the next person
  # doesn't repeat the work:
  #
  #   * bzip2 — glibc 2.42's <sys/types.h> chain pulls in <bits/byteswap.h>
  #     (0xff...ull 64-bit literals) and <linux/types.h> (__int128); lcc's
  #     C89 preprocessor rejects.
  #   * bc    — gcc 15's <stddef.h> defines max_align_t using __int128;
  #     lcc cannot parse it.
  #   * ed    — ~75 C99 mid-block declarations across 7 source files; lcc
  #     accepts decls only at top-of-block. Mechanical rewrite is out of
  #     scope for a Nix-level override.
}
