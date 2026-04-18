{
  description = "The M/o/Vfuscator — single-instruction (mov-only) C compiler";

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

        movfuscator = pkgs.callPackage ./nix/movfuscator.nix { inherit lcc-src; };

        movStdenv = (import ./nix/movcc-stdenv.nix {
          inherit pkgs movfuscator;
        }).stdenv;

        demos = import ./nix/demo-packages.nix { inherit pkgs movStdenv; };
      in {
        packages = {
          default = movfuscator;
          inherit movfuscator;
          hello-mov-minimal = demos.hello-minimal;
          hello-mov         = demos.hello;
          which-mov         = demos.which;
          figlet-mov        = demos.figlet;
          sl-mov            = demos.sl;
        };

        # `nix flake check` runs the smoke test.
        checks.smoke-test = demos.hello-minimal;

        devShells.default = pkgs.mkShell {
          packages = with pkgs; [
            (if system == "x86_64-linux" then gcc_multi else gcc)
            gnumake
            patch
            git
          ];
        };
      });
}
