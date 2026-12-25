# The text of a file nixpkgs' `pkgs.formats` would build, written by evaluation.
#
# `formats.json`, `yaml` and `toml` make a derivation that hands `value` to a
# converter. The value is there to read, so a file with the same content needs
# no build; that it is laid out differently is nothing its reader sees. Which
# converter it is, is told by the derivation's command being the one this
# nixpkgs' generator gives, exactly: a module that appends to it, or a generator
# that has changed, is not recognised and still has to be built.
{ lib, pkgs }:
let
  inherit (lib)
    attrNames
    concatMapStrings
    concatMapStringsSep
    filterAttrs
    isAttrs
    isFloat
    isList
    mapAttrsToList
    ;

  # JSON's escapes are YAML's and TOML's too. What JSON may leave as it is and
  # they may not -- DEL, the C1 controls, a byte order mark -- is escaped.
  special = map (n: "\\u${lib.fixedWidthString 4 "0" (lib.toLower (lib.toHexString n))}") (
    lib.range 127 159
    ++ [
      8232
      8233
      65279
    ]
  );
  string =
    s: lib.replaceStrings (map (e: builtins.fromJSON ''"${e}"'') special) special (builtins.toJSON s);

  # A float has a point in it: YAML 1.1 takes `1e+20` for a string.
  float =
    f:
    let
      s = builtins.toJSON f;
    in
    if lib.hasInfix "." s then
      s
    else if lib.hasInfix "e" s then
      lib.replaceStrings [ "e" ] [ ".0e" ] s
    else
      "${s}.0";

  scalar =
    v:
    if builtins.isString v then
      string v
    else if isFloat v then
      float v
    else
      builtins.toJSON v;
  isNested = v: (isAttrs v || isList v) && v != { } && v != [ ];

  json =
    indent: v:
    let
      deeper = "${indent}  ";
      block =
        open: close: items:
        "${open}\n${lib.concatStringsSep ",\n" items}\n${indent}${close}";
    in
    if !isNested v then
      scalar v
    else if isList v then
      block "[" "]" (map (x: deeper + json deeper x) v)
    else
      block "{" "}" (mapAttrsToList (k: x: "${deeper}${string k}: ${json deeper x}") v);

  yaml =
    indent: v:
    let
      item = x: if isNested x then "\n${yaml "${indent}  " x}" else " ${scalar x}\n";
    in
    if !isNested v then
      "${scalar v}\n"
    else if isList v then
      concatMapStrings (x: "${indent}-${item x}") v
    else
      concatMapStrings (k: "${indent}${string k}:${item v.${k}}") (attrNames v);

  tomlKey = k: if builtins.match "[A-Za-z0-9_-]+" k != null then k else string k;
  tomlInline =
    v:
    if isList v then
      "[${concatMapStringsSep ", " tomlInline v}]"
    else if isAttrs v then
      "{${lib.concatStringsSep ", " (mapAttrsToList (k: x: "${tomlKey k} = ${tomlInline x}") v)}}"
    else
      scalar v;
  # A table's own values come first: after a header they would be the header's.
  toml =
    path: v:
    let
      isTables = x: isList x && x != [ ] && lib.all isAttrs x;
      isTable = x: isAttrs x || isTables x;
      header = k: lib.concatMapStringsSep "." tomlKey (path ++ [ k ]);
    in
    concatMapStrings (k: "${tomlKey k} = ${tomlInline v.${k}}\n") (
      attrNames (filterAttrs (_: x: !isTable x) v)
    )
    + concatMapStrings (
      k:
      if isTables v.${k} then
        concatMapStrings (x: "\n[[${header k}]]\n${toml (path ++ [ k ]) x}") v.${k}
      else
        "\n[${header k}]\n${toml (path ++ [ k ]) v.${k}}"
    ) (attrNames (filterAttrs (_: isTable) v));

  # TOML has no null, and its document is a table; the build fails on either.
  hasNull =
    v:
    v == null || (isList v && lib.any hasNull v) || (isAttrs v && lib.any hasNull (lib.attrValues v));

  renderers = {
    json = v: "${json "" v}\n";
    yaml = yaml "";
    yaml_1_2 = yaml "";
    toml = v: if isAttrs v && !hasNull v then toml [ ] v else null;
  };
  known = lib.concatLists (
    mapAttrsToList (
      name: render:
      lib.optional (pkgs.formats ? ${name}) {
        inherit render;
        command = ((pkgs.formats.${name} { }).generate "x" { }).buildCommand;
      }
    ) renderers
  );

  # home-manager's Alacritty module has one string replaced in the result.
  replaced = "\nsubstituteInPlace \\$out --replace-quiet '([^']*)' '([^']*)' *\n?";
in
{
  # Its text, or null for anything that is not such a file.
  textOf =
    src:
    let
      command = src.buildCommand;
      hit = lib.findFirst (k: lib.hasPrefix k.command command) null known;
      rest = lib.removePrefix hit.command command;
      replacement = builtins.match replaced rest;
      # What the converter reads: derivations and paths as the strings they
      # become. A store path among them is refused when the closure is put
      # together, as in any other file.
      text = hit.render (
        builtins.fromJSON (builtins.unsafeDiscardStringContext (builtins.toJSON src.value))
      );
    in
    if !(lib.isDerivation src && src ? value && src ? buildCommand) || hit == null || text == null then
      null
    else if rest == "" then
      text
    else if replacement != null && lib.head replacement != "" then
      lib.replaceStrings [ (lib.head replacement) ] [ (lib.last replacement) ] text
    else
      null;
}
