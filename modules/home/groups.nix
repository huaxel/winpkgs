# Local groups a user belongs to, declared in the home configuration and
# applied by the system. A home configuration never elevates, so it cannot
# change local group membership; the system configuration that lists this home
# in `winpkgs.homes` adds the user -- the part of `winpkgs.name` before the
# `@` -- to each group in `windows.localGroups.<group>.members`, elevated.
# `machinePackages` travel the same way, from the user's declaration to the
# machine's installer.
{
  lib,
  config,
  ...
}:
{
  options.winpkgs.groups = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = lib.literalExpression ''
      [
        "Hyper-V Administrators"
        "docker-users"
      ]
    '';
    description = ''
      Local groups this home's user is a member of. A home configuration never
      elevates, so the system configuration that lists this home in
      `winpkgs.homes` adds the user -- the part of `winpkgs.name` before the
      `@` -- to each group in `windows.localGroups.<group>.members`. Groups
      are named as `windows.localGroups` takes them: built-in groups by their
      English name or well-known SID (`Hyper-V Administrators`), any other by
      name or SID as the machine has it. Nothing here creates groups or
      accounts, and membership lands in the user's logon token at their next
      sign-in. A home whose `winpkgs.name` has no `<user>@<host>` form cannot
      name its user and is refused when it declares groups.
    '';
  };

  config.assertions =
    lib.optional (config.winpkgs.groups != [ ] && !(lib.hasInfix "@" config.winpkgs.name))
      {
        assertion = false;
        message = "winpkgs.groups: the home '${config.winpkgs.name}' declares groups, but its winpkgs.name has no `<user>@<host>` form, so the user cannot be known";
      };
}
