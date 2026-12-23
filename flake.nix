{
  description = "pizza_line - Pure Elixir state-machine model of a pizza kitchen coordinator";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
    in {
      devShells = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          beamPkgs = pkgs.beam.packages.erlang_29;
        in {
          default = pkgs.mkShell {
            packages = [
              beamPkgs.elixir_1_20
              beamPkgs.erlang
              beamPkgs.rebar3
              pkgs.git
            ];

            shellHook = ''
              export MIX_REBAR3="${beamPkgs.rebar3}/bin/rebar3"
            '';
          };
        }
      );
    };
}
