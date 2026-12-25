let
  f = builtins.getFlake "github:huaxel/winpkgs/${builtins.getEnv "WINPKGS_REV"}";
in
(f.lib.homeConfiguration { modules = [ "${f}/example/home.nix" ]; }).config.system.build.manifest
