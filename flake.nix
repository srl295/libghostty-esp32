{
  description = "libghostty on ESP32 with a 2.13-inch e-paper display";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    zls = {
      url = "github:zigtools/zls/0.16.0";
    };

    nixpkgs-esp-dev.url = "github:mirrexagon/nixpkgs-esp-dev";
  };

  outputs = {
    self,
    nixpkgs,
    zls,
    nixpkgs-esp-dev,
  }: let
    systems = [
      "aarch64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
    forAllSystems = nixpkgs.lib.genAttrs systems;
    pkgsFor = system: nixpkgs.legacyPackages.${system};
    zigXtensaSrc = {
      aarch64-darwin = {
        url = "https://github.com/kassane/zig-espressif-bootstrap/releases/download/0.16.0-xtensa/zig-relsafe-aarch64-macos-baseline.tar.xz";
        hash = "sha256-f1BYwjroIrlYXKBUAjZ2t+B+SOTR4mWmvTEEpVsCle8=";
      };
      aarch64-linux = {
        url = "https://github.com/kassane/zig-espressif-bootstrap/releases/download/0.16.0-xtensa/zig-relsafe-aarch64-linux-musl-baseline.tar.xz";
        hash = "sha256-UwT0PNMN/L3FVf3j4rZQG0g4Miukfdcdo0ER4IsC7vQ=";
      };
      x86_64-linux = {
        url = "https://github.com/kassane/zig-espressif-bootstrap/releases/download/0.16.0-xtensa/zig-relsafe-x86_64-linux-musl-baseline.tar.xz";
        hash = "sha256-nj3O+db21VLfZBoSrdyeRDppt8va2FSS7Gd6zVW33ps=";
      };
    };
  in {
    formatter = forAllSystems (system: (pkgsFor system).alejandra);

    devShells = forAllSystems (system: let
      pkgs = pkgsFor system;
      zlsPkg = zls.packages.${system}.zls;
      # Consume ESP-IDF from the overlay flake's own nixpkgs. Applying that
      # overlay to nixpkgs-unstable fails because python310 has been removed.
      esp-idf = nixpkgs-esp-dev.packages.${system}.esp-idf-xtensa;
      zigXtensa = let
        src = zigXtensaSrc.${system} or (throw "no zig-xtensa build for ${system}");
      in
        pkgs.stdenv.mkDerivation {
          pname = "zig-espressif";
          version = "0.16.0-xtensa";
          src = pkgs.fetchurl {
            inherit (src) url hash;
          };
          dontConfigure = true;
          dontBuild = true;
          dontFixup = true;
          installPhase = ''
            mkdir -p $out/{bin,lib,doc}
            cp zig $out/bin/zig
            cp -r lib/* $out/lib
            if [ -d doc ]; then cp -r doc/* $out/doc; fi
          '';
        };
    in {
      default = pkgs.mkShell {
        name = "libghostty-esp32";
        packages = [
          zigXtensa
          zlsPkg
          esp-idf
          pkgs.cmake
          pkgs.ninja
          pkgs.pkg-config
          pkgs.gnumake
          pkgs.clang-tools
          pkgs.picocom
        ];
        shellHook = ''
          echo "libghostty-esp32"
          echo "  zig $(zig version)"
          if command -v idf.py >/dev/null 2>&1; then
            echo "  $(idf.py --version 2>/dev/null | head -n1)"
          fi
        '';
      };
    });
  };
}
