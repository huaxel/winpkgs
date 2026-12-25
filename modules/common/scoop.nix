# Packages installed through Scoop, and the buckets they come from. An entry
# names the app and optionally its bucket; the version is the locked bucket's
# (`scoop.manifests`) or the entry's own, and the installed one must equal it.
{
  lib,
  config,
  winpkgsKind,
  winpkgsInputs,
  ...
}:
let
  inherit (lib) mkOption types;
  sugar = import ./sugar.nix { inherit lib; };
  cfg = config.scoop;
  scope = sugar.scopeOfKind winpkgsKind;

  bucket = types.submodule {
    options = {
      name = mkOption {
        type = types.str;
        example = "extras";
        description = ''
          The bucket's name, as `scoop bucket add <name>` takes it.
        '';
      };
      source = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "https://github.com/ScoopInstaller/Extras";
        description = ''
          The bucket repository's URL. `null` loads one of Scoop's known
          buckets by name (`scoop bucket known` lists them).
        '';
      };
    };
  };

  distinct = f: ps: lib.unique (lib.filter (v: v != null) (map f ps));
  bucketSources = distinct (b: b.source);
  bucketsByName = lib.groupBy (b: b.name) cfg.buckets;
  buckets = lib.mapAttrsToList (name: bs: {
    inherit name;
    source =
      let
        sources = bucketSources bs;
      in
      if sources == [ ] then null else lib.head sources;
  }) bucketsByName;

  bucketConflicts = lib.concatLists (
    lib.mapAttrsToList (
      name: bs:
      lib.optional (lib.length (bucketSources bs) > 1) {
        assertion = false;
        message = "scoop.buckets: ${name} is given conflicting sources: ${lib.concatStringsSep ", " (bucketSources bs)}";
      }
    ) bucketsByName
  );

  scoopPackage = types.submodule {
    options = {
      name = mkOption {
        type = types.str;
        example = "neovim";
        description = ''
          The Scoop app name: the manifest file's name in its bucket, as
          `scoop install` takes it.
        '';
      };
      bucket = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "extras";
        description = ''
          The bucket to install the app from, when more than one carries the
          name. `scoop buckets` adds the bucket first when it is declared there.
          Used when the app is installed; an install already present is not
          moved between buckets. `null` lets Scoop search its buckets.
        '';
      };
      version = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "0.13.0";
        description = ''
          Pin the installed version: an install at another version is changed
          to this one with `scoop install <app>@<version>` (and `scoop reset`
          if Scoop leaves the old one current). `null` takes the version, and
          the manifest that installs it, from the locked bucket
          (`scoop.manifests`), and changes an install at any other to it; for an
          app no locked bucket has, or a nightly, present is enough.
        '';
      };
      scope = mkOption {
        type = types.nullOr (
          types.enum [
            "user"
            "machine"
          ]
        );
        default = null;
        description = ''
          Where to install it: `user` (Scoop's default root) or `machine`
          (`--global`, which needs elevation). Defaults to the scope of the
          configuration: `user` in a home configuration, `machine` in a
          system one; the other scope is an error, since that package belongs
          in the other configuration.
        '';
      };
    };
  };

  byName = lib.groupBy (p: p.name) cfg.packages;
  merged = lib.mapAttrsToList (
    name: ps:
    let
      buckets = distinct (p: p.bucket) ps;
      versions = distinct (p: p.version) ps;
      scopes = distinct (p: p.scope) ps;
    in
    {
      inherit name;
      bucket = if buckets == [ ] then null else lib.head buckets;
      version = if versions == [ ] then null else lib.head versions;
      scope = if scopes == [ ] then null else lib.head scopes;
    }
  ) byName;

  conflicts = lib.concatLists (
    lib.mapAttrsToList (
      name: ps:
      lib.optional (lib.length (distinct (p: p.version) ps) > 1) {
        assertion = false;
        message = "scoop.packages: ${name} is pinned to conflicting versions: ${
          lib.concatStringsSep ", " (distinct (p: p.version) ps)
        }";
      }
      ++ lib.optional (lib.length (distinct (p: p.bucket) ps) > 1) {
        assertion = false;
        message = "scoop.packages: ${name} is given conflicting buckets";
      }
      ++ lib.optional (lib.length (distinct (p: p.scope) ps) > 1) {
        assertion = false;
        message = "scoop.packages: ${name} is given conflicting scopes";
      }
    ) byName
  );

  # The locked manifest of an app, or null: from the bucket it names, else the
  # first of `main` and the declared buckets that has it. The version is the
  # manifest's, unless one is asked for: then only if it is the same.
  lock =
    p:
    let
      search = if p.bucket != null then [ p.bucket ] else [ "main" ] ++ map (b: b.name) cfg.buckets;
      file = b: "${cfg.manifests.${b}}/bucket/${p.name}.json";
      found = lib.findFirst (b: cfg.manifests ? ${b} && builtins.pathExists (file b)) null search;
      text = builtins.readFile (file found);
      inherit (builtins.fromJSON text) version;
    in
    if found == null || version == "nightly" then
      p // { manifest = null; } // lib.optionalAttrs (found != null) { bucket = found; }
    else if p.version != null && p.version != version then
      # Naming the bucket keeps Scoop from looking in the one an installed app
      # came from, which is winpkgs' own if it was locked before.
      p
      // {
        manifest = null;
        bucket = found;
      }
    else
      p
      // {
        inherit version;
        bucket = found;
        # It is installed from a bucket of winpkgs' own, so scripts it looks for
        # beside itself are named where they are.
        manifest = withoutDeclaredVariables (
          lib.replaceStrings [ "$bucketsdir\\\\$bucket" ] [ "$bucketsdir\\\\${found}" ] text
        );
      };
  # A variable the configuration sets is not for the app's installation to set
  # as well: whichever came last would win, and uninstalling would remove it.
  withoutDeclaredVariables =
    text:
    let
      manifest = builtins.fromJSON text;
      declared = lib.attrNames config.winpkgs.environment.variables;
      trim = m: if m ? env_set then m // { env_set = removeAttrs m.env_set declared; } else m;
      trimmed =
        trim manifest
        // lib.optionalAttrs (manifest ? architecture) {
          architecture = lib.mapAttrs (_: trim) manifest.architecture;
        };
    in
    if trimmed == manifest then text else builtins.toJSON trimmed;
  resolved = map lock merged;
  notInBucket = lib.filter (
    p:
    p.bucket != null
    && cfg.manifests ? ${p.bucket}
    && !(builtins.pathExists "${cfg.manifests.${p.bucket}}/bucket/${p.name}.json")
  ) merged;

  # The buckets the packages come from, where Scoop knows them by name: added
  # without being declared. `main` is there from the start.
  knownBuckets = [
    "extras"
    "versions"
    "nirsoft"
    "sysinternals"
    "php"
    "nerd-fonts"
    "nonportable"
    "java"
    "games"
  ];
  impliedBuckets = lib.filter (b: lib.elem b knownBuckets) (distinct (p: p.bucket) cfg.packages);

  # Scoop clones a bucket with git, so where Scoop is to install git, that
  # comes before the buckets and everything else after them.
  isGit = p: p.name == "git" && (p.bucket == null || p.bucket == "main");
  packageResource = p: {
    type = "winpkgs/scoop";
    id = p.name;
    inherit scope;
    properties = {
      inherit (p)
        name
        bucket
        version
        manifest
        ;
      scope = installerScope p;
    };
  };

  installerScope = p: if p.scope != null then p.scope else scope;
  wrongKind = lib.filter (p: p.scope != null && p.scope != scope) merged;
in
{
  options.winpkgs.backend = mkOption {
    type = types.enum [
      "winget"
      "scoop"
    ];
    default = "winget";
    description = ''
      Which package manager installs `home.packages` (home configuration) or
      `environment.systemPackages` (system configuration), and so what the
      `programs.*` modules add there, when both have the package. One that only
      one of them has is installed through that one. With `scoop`, packages go
      in the user's own Scoop directory without elevation, including those whose
      winget installer is machine-wide; Scoop itself must be installed already.
      Changing this moves what winpkgs installed from one to the other.
      `pkgs.winpkgs.viaScoop` and `viaWinget` choose for one package;
      `winget.packages` and `scoop.packages` are unaffected.
    '';
  };

  options.scoop = {
    manifests = mkOption {
      type = types.attrsOf types.path;
      default = winpkgsInputs.scoopBuckets;
      defaultText = lib.literalMD "winpkgs' `scoop-main`, `scoop-extras`, `scoop-versions` and `scoop-java` inputs";
      example = lib.literalExpression "{ mine = inputs.my-scoop-bucket; }";
      description = ''
        Bucket sources that say which version of an app is installed: bucket name
        to a tree with `bucket/<app>.json` in it. The app's manifest is taken
        from there into the configuration, and Scoop installs from that copy --
        that version, from that URL, checked against that hash. Updating is
        updating the flake input, and a rollback returns to the version before.
        Buckets set here are added to the defaults; `lib.mkForce { }` leaves
        versions to Scoop.
      '';
    };

    buckets = mkOption {
      type = types.listOf (types.coercedTo types.str (name: { inherit name; }) bucket);
      default = [ ];
      example = lib.literalExpression ''
        [
          "extras"
          {
            name = "my-bucket";
            source = "https://github.com/me/scoop-bucket";
          }
        ]
      '';
      description = ''
        Scoop buckets to add before packages from them are installed. A bare
        string is the name of one of Scoop's known buckets; an entry with a
        `source` adds a bucket from a repository URL. Listing a name more than
        once is fine; the entries are merged and must not disagree on `source`.
      '';
    };

    packages = mkOption {
      type = types.listOf (types.coercedTo types.str (name: { inherit name; }) scoopPackage);
      default = [ ];
      example = lib.literalExpression ''
        [
          "neovim"
          { name = "firefox"; bucket = "extras"; }
          { name = "nodejs"; version = "26.15.1"; }
        ]
      '';
      description = ''
        Packages to install with Scoop. A bare string is the app name. Listing a
        name more than once (e.g. from several modules) is fine; the entries are
        merged and must not disagree on `bucket`, `version` or `scope`. A bucket
        Scoop knows by name (`extras`, `versions`, `java`, ...) is added without
        being listed in `scoop.buckets`.
      '';
    };
  };

  config = {
    assertions =
      bucketConflicts
      ++ conflicts
      ++ map (p: {
        assertion = false;
        message = "scoop.packages: the locked bucket ${p.bucket} has no app named ${p.name} (scoop.manifests). Update the scoop-${p.bucket} input, or correct the name";
      }) notInBucket
      ++ [
        {
          assertion = wrongKind == [ ];
          message = "scoop.packages: ${lib.concatStringsSep ", " (map (p: p.name) wrongKind)}: scope `${
            sugar.scopeOfKind (if winpkgsKind == "system" then "home" else "system")
          }` belongs in the ${if winpkgsKind == "system" then "home" else "system"} configuration";
        }
      ];

    scoop.buckets = map (name: { inherit name; }) impliedBuckets;

    # Buckets come before the packages that install from them.
    winpkgs.resources =
      map packageResource (lib.filter isGit resolved)
      ++ map (b: {
        type = "winpkgs/scoopBucket";
        id = b.name;
        inherit scope;
        properties = { inherit (b) name source; };
      }) buckets
      ++ map packageResource (lib.filter (p: !isGit p) resolved);
  };
}
