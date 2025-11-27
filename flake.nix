{
	description = "ClickHouse ODBC Bridge and Library Bridge";

	inputs = {
		nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
	};

	outputs = { self, nixpkgs }:
		let
			supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
			forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
		in {
			packages = forAllSystems (system:
				let
					pkgs = nixpkgs.legacyPackages.${system};

					# Only include bridge source code, not nix files
					# This ensures changes to flake.nix/bridges.nix don't trigger rebuilds
					bridgeSrc = pkgs.lib.fileset.toSource {
						root = ./.;
						fileset = pkgs.lib.fileset.unions [
							./programs/odbc-bridge
							./programs/library-bridge
							./src/Bridge
							./src/Common
							./src/BridgeHelper
						];
					};

					bridges = pkgs.callPackage ./nix/bridges.nix {
						inherit bridgeSrc;
					};
				in {
					clickhouse-odbc-bridge = bridges.odbc-bridge;
					clickhouse-library-bridge = bridges.library-bridge;
					default = bridges.odbc-bridge;
				}
			);
		};
}
