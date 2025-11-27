{ lib
, llvmPackages_19
, fetchFromGitHub
, cmake
, ninja
, python3
, perl
, nasm
, yasm
, bridgeSrc
}:

let
	stdenv = llvmPackages_19.stdenv;

	# Pin ClickHouse to the compatible version mentioned in README
	# Commit 54097d0e19c36977e3361b17e8dc897cd9e5aebc
	clickhouseSrc = fetchFromGitHub {
		owner = "ClickHouse";
		repo = "ClickHouse";
		rev = "54097d0e19c36977e3361b17e8dc897cd9e5aebc";
		hash = "sha256-8bEOVORAZRGM3GlTLWrxiAh9TxN2zNfgjX/5Vauz/W4=";
		fetchSubmodules = true;
		name = "clickhouse-54097d0e.tar.gz";
		postFetch = ''
			# Delete files that make the source too big (same as nixpkgs clickhouse)
			rm -rf $out/contrib/llvm-project/llvm/test
			rm -rf $out/contrib/llvm-project/clang/test
			rm -rf $out/contrib/croaring/benchmarks
			rm -rf $out/contrib/sysroot/linux-*
			rm -rf $out/contrib/liburing/man

			# Compress to not exceed the 2GB output limit
			tar -I 'gzip -n' \
				--sort=name \
				--mtime=1970-01-01 \
				--owner=0 --group=0 \
				--numeric-owner --mode=go=rX,u+rw,a-s \
				--transform='s@^@source/@S' \
				-cf temp -C "$out" .
			rm -r "$out"
			mv temp "$out"
		'';
	};

	# Common derivation for both bridges
	mkBridge = { pname, buildTargets, extraBuildInputs ? [] }: stdenv.mkDerivation (finalAttrs: {
		inherit pname;
		version = "24.3";  # Approximate version for this commit

		src = clickhouseSrc;

		# Replace built-in bridge code with improved versions from this repo
		postUnpack = ''
			sourceRoot="source"

			# Remove existing bridge code from ClickHouse
			rm -rf $sourceRoot/programs/odbc-bridge
			rm -rf $sourceRoot/programs/library-bridge
			rm -rf $sourceRoot/src/Bridge

			# Copy improved bridge code from this repo
			cp -r ${bridgeSrc}/programs/odbc-bridge $sourceRoot/programs/
			cp -r ${bridgeSrc}/programs/library-bridge $sourceRoot/programs/
			cp -r ${bridgeSrc}/src/Bridge $sourceRoot/src/

			# Copy BridgeProtocolVersion.h if present in this repo
			if [ -f ${bridgeSrc}/src/Common/BridgeProtocolVersion.h ]; then
				cp ${bridgeSrc}/src/Common/BridgeProtocolVersion.h $sourceRoot/src/Common/
			fi

			# Make copied files writable
			chmod -R u+w $sourceRoot/programs/odbc-bridge
			chmod -R u+w $sourceRoot/programs/library-bridge
			chmod -R u+w $sourceRoot/src/Bridge
		'';

		postPatch = ''
			patchShebangs src contrib utils

			# Patch Perl path for OpenSSL cmake if needed
			if [ -f contrib/openssl-cmake/CMakeLists.txt ]; then
				sed -i 's|/usr/bin/env perl|${lib.getExe perl}|g' contrib/openssl-cmake/CMakeLists.txt
			fi
		'';

		strictDeps = true;

		nativeBuildInputs = [
			cmake
			ninja
			python3
			perl
			llvmPackages_19.lld
		] ++ lib.optionals stdenv.hostPlatform.isx86_64 [
			nasm
			yasm
		];

		buildInputs = extraBuildInputs;

		cmakeFlags = [
			# Disable all main ClickHouse executables
			"-DENABLE_CLICKHOUSE_ALL=OFF"
			"-DENABLE_CLICKHOUSE_SERVER=OFF"
			"-DENABLE_CLICKHOUSE_CLIENT=OFF"
			"-DENABLE_CLICKHOUSE_LOCAL=OFF"
			"-DENABLE_CLICKHOUSE_BENCHMARK=OFF"
			"-DENABLE_CLICKHOUSE_KEEPER=OFF"
			"-DENABLE_CLICKHOUSE_KEEPER_CONVERTER=OFF"
			"-DENABLE_CLICKHOUSE_DISKS=OFF"
			"-DENABLE_CLICKHOUSE_FORMAT=OFF"
			"-DENABLE_CLICKHOUSE_OBFUSCATOR=OFF"
			"-DENABLE_CLICKHOUSE_COMPRESSOR=OFF"
			"-DENABLE_CLICKHOUSE_COPIER=OFF"
			"-DENABLE_CLICKHOUSE_EXTRACT_FROM_CONFIG=OFF"
			"-DENABLE_CLICKHOUSE_GIT_IMPORT=OFF"
			"-DENABLE_CLICKHOUSE_INSTALL=OFF"
			"-DENABLE_CLICKHOUSE_SU=OFF"
			"-DENABLE_CLICKHOUSE_STATIC_FILES_DISK_UPLOADER=OFF"

			# Enable the bridges
			"-DENABLE_CLICKHOUSE_ODBC_BRIDGE=ON"
			"-DENABLE_CLICKHOUSE_LIBRARY_BRIDGE=ON"

			# Disable tests and extras
			"-DENABLE_TESTS=OFF"

			# Disable compiler cache
			"-DCOMPILER_CACHE=disabled"

			# Enable ODBC support
			"-DENABLE_ODBC=ON"
		];

		env = {
			NIX_CFLAGS_COMPILE = lib.optionalString stdenv.hostPlatform.isx86_64 "-mcx16";
		};

		hardeningDisable = [ "fortify" ];

		# Build only the bridge targets
		buildPhase = ''
			runHook preBuild
			ninja ${lib.concatStringsSep " " buildTargets}
			runHook postBuild
		'';

		installPhase = ''
			runHook preInstall
			mkdir -p $out/bin
			for target in ${lib.concatStringsSep " " buildTargets}; do
				find . -name "$target" -type f -executable -exec cp {} $out/bin/ \;
			done
			runHook postInstall
		'';

		# Building ClickHouse libraries takes significant resources
		requiredSystemFeatures = [ "big-parallel" ];

		meta = with lib; {
			homepage = "https://clickhouse.com/";
			description = "ClickHouse Bridge for external database connectivity";
			license = licenses.asl20;
			platforms = filter (x: (systems.elaborate x).is64bit) platforms.linux;
			mainProgram = pname;
		};
	});

in {
	odbc-bridge = mkBridge {
		pname = "clickhouse-odbc-bridge";
		buildTargets = [ "clickhouse-odbc-bridge" ];
	};

	library-bridge = mkBridge {
		pname = "clickhouse-library-bridge";
		buildTargets = [ "clickhouse-library-bridge" ];
	};
}
