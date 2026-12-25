# The system installs, on behalf of its homes, what they cannot install
# themselves. A home configuration never elevates, and some winget packages
# (Alacritty, LLVM -- most MSI and NSIS installers) only have a machine-wide
# installer. Such a package stays declared where it is wanted, in the home's
# `home.packages`; the overlay knows its scope; the home exports it as
# `winpkgs.machinePackages`; and the system configuration that lists the home
# here installs it, elevated. home-manager.useUserPackages is the NixOS
# precedent: the user's packages, installed by the system activation.
#
# Local group membership travels the same way: a home declares the groups its
# user wants in `winpkgs.groups` and this system configuration adds the user to
# them in `windows.localGroups`, elevated, because a home apply cannot.
{
  lib,
  config,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.winpkgs;
  isHome = h: (h.config.winpkgs.kind or null) == "home";
  homes = lib.filter isHome cfg.homes;

  # "<user>@<host>" -> "<user>"; the same reading home-manager.nix gives the
  # name. A name without the @ cannot say who the user is.
  userOf =
    name:
    let
      parts = lib.splitString "@" name;
    in
    if lib.length parts > 1 then lib.concatStringsSep "@" (lib.init parts) else name;

  named = h: h.config.winpkgs.name;
  groupHomes = lib.filter (h: h.config.winpkgs.groups != [ ]) homes;
  unnamed = lib.filter (h: !(lib.hasInfix "@" (named h))) groupHomes;

  # group name -> the users of the homes that declared it, in home order.
  membersByGroup = lib.foldl' (
    acc: h:
    lib.foldl' (
      a: group: a // { ${group} = (a.${group} or [ ]) ++ [ (userOf (named h)) ]; }
    ) acc h.config.winpkgs.groups
  ) { } groupHomes;
in
{
  options.winpkgs.homes = mkOption {
    type = types.listOf types.raw;
    default = [ ];
    example = lib.literalExpression ''[ self.windowsHomeConfigurations."me@desktop" ]'';
    description = ''
      The home configurations of this machine's users, as evaluated by
      `winpkgs.lib.homeConfiguration`. Each one's `winpkgs.machinePackages` --
      packages it declared in `home.packages` whose winget installer is
      machine-wide -- is installed by this system configuration, with machine
      scope; and each one's `winpkgs.groups` adds its user -- the part of
      `winpkgs.name` before the `@` -- to those groups in
      `windows.localGroups`, elevated. Apply the system before the home
      (`winpkgs system switch`, then `winpkgs home switch`), so the package is
      there when the home's configuration for it lands.
    '';
  };

  config = {
    assertions = [
      {
        assertion = lib.all isHome cfg.homes;
        message = "winpkgs.homes: every entry must be an evaluated home configuration (winpkgs.lib.homeConfiguration)";
      }
    ]
    ++ map (h: {
      assertion = false;
      message = "winpkgs.groups: the home '${named h}' declares groups, but its winpkgs.name has no `<user>@<host>` form, so the user cannot be known";
    }) unnamed;

    winget.packages = lib.concatMap (
      h: map (p: p // { scope = "machine"; }) h.config.winpkgs.machinePackages
    ) homes;

    windows.localGroups = lib.mapAttrs (_: users: {
      members = lib.unique users;
    }) membersByGroup;
  };
}
