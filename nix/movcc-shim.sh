#!@bash@/bin/bash
# gcc-compatible shim around movcc.
#
# Nixpkgs' cc-wrapper and autotools spray many flags movcc's lcc driver would
# reject or, worse, misread. lcc treats unknown flags in link mode as ld
# options, so flags like -mno-omit-leaf-frame-pointer reach ld and break it
# (ld reads "-m no-omit-leaf-frame-pointer" as an emulation). -B is the worst
# offender: lcc reinterprets it as the path to rcc.
#
# Drop everything movcc can't possibly use; forward the rest.
args=()
skip_next=0
for a in "$@"; do
  if [ $skip_next -eq 1 ]; then skip_next=0; continue; fi
  case "$a" in
    -m*)                                      ;;  # -march/-mtune/-mno-*
    -O|-O[0-9]|-Os|-Og|-Oz)                   ;;
    -std=*|-ansi|-pedantic|-pedantic-errors)  ;;
    -W*|-w)                                   ;;  # -Wall, -Wl,..., -W*
    -f*)                                      ;;  # fortify, ssp, PIE/PIC, etc.
    -g|-g[0-3]|-ggdb*|-gdwarf*)               ;;
    -pipe|-pthread|-flto|-fuse-ld=*)          ;;
    -B*)                                      ;;  # see note above
    --sysroot=*)                              ;;
    -isystem|--sysroot|-idirafter|--param)
      skip_next=1                             ;;
    *) args+=("$a")                           ;;
  esac
done
exec @movfuscator@/bin/movcc "${args[@]}"
