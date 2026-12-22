# Sourced after the adapter's argument checks. All generated JSON uses UTF-8.
v4_awk() {
  awk -v mode="$1" -v schema="$spec" -v fields="$2" -f "$SCRIPT_DIR/layout4.awk" "$3"
}

v4_get() {
  [ -f "$1" ] && [ ! -L "$1" ] || fail "Missing or linked: $1"
  values=$(v4_awk get "$2" "$1" 2>&1) || fail "$values"
}

v4_id() {
  od -An -N16 -tx1 /dev/urandom | tr -d ' \n'
}

v4_lock() {
  mkdir "$ROOT/.hello-lock" 2>/dev/null || fail 'Profile space is busy; retry later.'
  write_lock=$ROOT/.hello-lock
}

v4_init() {
  mkdir -p "$ROOT" || fail 'Cannot create profile directory.'
  v4_lock
  for item in "$ROOT"/* "$ROOT"/.[!.]* "$ROOT"/..?*; do
    [ "$item" != "$write_lock" ] || continue
    if [ -e "$item" ] || [ -L "$item" ]; then fail 'Nonempty directory. Bind an existing package.'; fi
  done
  v4_awk templates '' /dev/null > "$work/templates" || fail 'Invalid directory schema.'
  pkg=$(v4_id); subid=$(v4_id)
  [ "${#pkg}:${#subid}" = 32:32 ] || fail 'Cannot generate IDs.'
  ids="\"schema_version\":4,\"package_id\":\"$pkg\",\"subject_id\":\"$subid\""
  while IFS="$tab" read -r rel duty; do
    file=$ROOT/$rel
    case $rel in
      */) mkdir "$file" || fail "Cannot create: $rel" ;;
      *)
        mkdir -p "$ROOT/$(dirname "$rel")" || fail "Cannot create parent: $rel"
        (
          set -C
          case "$rel" in
            */manifest.json) printf '{%s}\n' "$ids" ;;
            */state.json) printf '{%s,"profile_version":1,"progress_version":1,"capture_mode":"prompt"}\n' "$ids" ;;
            *.json) printf '{}\n' ;;
            */主题覆盖矩阵.md) cat "$SCRIPT_DIR/../assets/profile-templates/target-package/主题覆盖矩阵.md" ;;
            *.md) title=${rel##*/}; printf '# %s\n\n%s\n' "${title%.md}" "$duty"
              if [ "$rel" = README.md ]; then
                printf '\n'; awk -F '\t' '/^[^/]+\// && $1 ~ /^[^/]+\/$/ {print "- " $1 " — " $2}' "$work/templates"
              fi ;;
          esac > "$file"
        ) || fail "Cannot create: $rel"
        ;;
    esac
    created="$created$comma\"$rel\""; comma=,
  done < "$work/templates"
}

v4_inventory() {
  idx=$admin/索引/files.json
  (cd "$ROOT" && find . \( -path './.hello-lock' -o -path './09-档案管理/04-资料包管理/事务/pending' \) -prune -o ! -name . -print) > "$work/list" || fail 'Cannot walk profile.'
  : > "$work/paths"; : > "$work/hashes"
  while IFS= read -r line; do
    case $line in ./*) rel=${line#./} ;; *) fail 'Unsupported filename.' ;; esac
    case $rel in *"$tab"*|*'\'*|*'"'*) fail 'Unsupported filename.' ;; esac
    file=$ROOT/$rel
    [ ! -L "$file" ] || fail "Linked: $rel"
    if [ -d "$file" ]; then printf '%s/\n' "$rel" >> "$work/paths"; continue; fi
    [ -f "$file" ] || fail "Unsafe file: $rel"
    [ "$file" != "$idx" ] || continue
    printf '%s\n' "$rel" >> "$work/paths"
    case $rel in
      09-*.json) v4_awk check '' "$file" 2>/dev/null || fail "Invalid JSON: $rel" ;;
      05-*|08-*) ;;
      *.md)
        [ -s "$file" ] && iconv -f UTF-8 -t UTF-8 "$file" >/dev/null 2>&1 || fail "Invalid Markdown: $rel"
        if grep -q "$(printf '\r')" "$file"; then fail "CRLF: $rel"; fi ;;
    esac
    hash=$(sha256_file "$file") || fail "Cannot hash: $rel"
    [ "${#hash}" -eq 64 ] || fail "Invalid digest: $rel"
    printf '%s\t%s\n' "$hash" "$rel" >> "$work/hashes"
  done < "$work/list"
  issues=$(v4_awk paths '' "$work/paths" 2>&1) || fail "$issues"
  if [ -n "$created" ] || [ "$COMMAND" = rebuild-index ]; then
    mkdir -p "$admin/索引" || fail 'Cannot create index directory.'
    tmp=$(mktemp "$admin/索引/.index.XXXXXX") || fail 'Cannot write index.'
    awk -F '\t' 'BEGIN{printf "{\"schema_version\":4,\"files\":{"}
      {printf "%s\"%s\":\"%s\"", (NR>1?",":""),$2,$1} END{print "}}"}' "$work/hashes" > "$tmp" &&
      mv -f "$tmp" "$idx" || fail 'Cannot commit index.'
  else
    [ -f "$idx" ] || fail "Missing: $idx"
    issues=$(awk -v mode=compare -f "$SCRIPT_DIR/layout4.awk" "$idx" "$work/hashes" 2>&1) || fail "$issues"
  fi
  file_count=$(awk 'END{print NR}' "$work/hashes")
}

v4_cleanup() {
  if [ -n "$write_lock" ]; then rmdir "$write_lock"; fi
  if [ -n "$work" ]; then rm -f "$work/templates" "$work/list" "$work/hashes" "$work/paths"; rmdir "$work"; fi
  if [ -n "$tmp" ]; then rm -f "$tmp"; fi
  if [ -n "$guard" ]; then rmdir "$guard"; fi
}

v4_run() {
  spec=$SCRIPT_DIR/../assets/directory-schema.json
  local_dir=$SCRIPT_DIR/../.hello
  config=$local_dir/config.json
  tab=$(printf '\t'); tmp=; guard=; write_lock=; work=; created=; comma=; file_count=
  trap v4_cleanup EXIT
  [ ! -L "$local_dir" ] && [ ! -L "$config" ] || fail 'Linked installation config.'
  case $COMMAND in
    init|bind)
      require_confirmed
      mkdir -p "$local_dir" 2>/dev/null && mkdir "$local_dir/binding.lock" 2>/dev/null || fail 'Cannot write binding (busy or read-only).'
      guard=$local_dir/binding.lock ;;
    rebuild-index) require_confirmed ;;
  esac
  bound=
  if [ -e "$config" ]; then
    v4_get "$config" 'config_version package_id subject_id profile_root'
    {
      read -r version; read -r bound_pkg; read -r bound_sub; IFS= read -r bound
    } <<EOF
$values
EOF
    [ "$version" = 1 ] || fail 'Invalid config version.'
    case $bound in /*|[A-Za-z]:/*) ;; *) fail 'Invalid binding path.' ;; esac
  fi
  if [ "$ROOT_ARG_SET" = false ]; then ROOT_ARG=$bound; ROOT_ARG_SET=true; fi
  case $ROOT_ARG in
    [A-Za-z]:*) ROOT_ARG=$(cygpath -u "$ROOT_ARG") || fail 'Invalid root.' ;;
  esac
  [ ! -L "$ROOT_ARG" ] || fail 'Linked root.'
  resolve_root
  install=${SCRIPT_DIR%/*}
  case "$ROOT/" in "$install/"*) fail 'Profile inside installation.' ;; esac
  case "$install/" in "$ROOT/"*) fail 'Installation inside profile.' ;; esac
  native=$ROOT
  if command -v cygpath >/dev/null 2>&1; then native=$(cygpath -m "$ROOT"); fi
  case $native in *'"'*|*'\'*) fail 'Unsupported profile path.' ;; esac
  if [ -n "$bound" ] && [ "$COMMAND" != bind ] && [ "$bound" != "$native" ]; then fail 'Path differs from binding.'; fi
  admin=$ROOT/09-档案管理/04-资料包管理
  [ ! -L "$ROOT/09-档案管理" ] && [ ! -L "$admin" ] || fail 'Linked management path.'
  case $COMMAND in
    status|resolve-root) ;;
    *) work=$(mktemp -d "${TMPDIR:-/tmp}/hello-check.XXXXXX") || fail 'Cannot create temporary directory.' ;;
  esac
  if [ "$COMMAND" = init ] && [ -z "$bound" ]; then v4_init; fi
  if [ "$COMMAND" = rebuild-index ] && [ -z "$bound" ]; then fail 'Bind the package first.'; fi
  if [ "$COMMAND" = journal ]; then
    [ -n "$bound" ] || fail 'Bind first.'
    v4_lock
  elif [ -e "$admin/事务/pending" ]; then fail 'Interrupted journal; recover first.'; fi
  v4_get "$admin/manifest.json" 'schema_version package_id subject_id'
  { read -r version; read -r pkg; read -r subid; } <<EOF
$values
EOF
  [ "$version" = 4 ] || fail 'Invalid manifest.json version.'
  case "$pkg$subid" in *[!a-z0-9-]*) fail 'Invalid manifest.json IDs.' ;; esac
  if [ -n "$bound" ] && [ "$bound_pkg:$bound_sub" != "$pkg:$subid" ]; then fail 'Package or subject mismatch.'; fi
  v4_get "$admin/state.json" 'schema_version package_id subject_id capture_mode profile_version progress_version'
  { read -r version; read -r p; read -r s; read -r capture; read -r pv; read -r cv; } <<EOF
$values
EOF
  [ "$version:$p:$s" = "4:$pkg:$subid" ] && is_positive_decimal "$pv" && is_positive_decimal "$cv" || fail 'Invalid state.json'
  case "$capture" in prompt|explicit|auto-stage) ;; *) fail 'Invalid state.json capture mode.' ;; esac
  if [ "$COMMAND" = journal ]; then journal_run; return; fi
  if [ -n "$work" ]; then
    if [ "$COMMAND" = rebuild-index ]; then v4_lock; fi
    if [ -z "$write_lock" ] && [ -e "$ROOT/.hello-lock" ]; then fail 'Profile space is busy.'; fi
    v4_inventory
  fi
  if [ "$COMMAND" = init ] || [ "$COMMAND" = bind ]; then
    if [ "$native" != "$bound" ]; then
      tmp=$(mktemp "$local_dir/.config.XXXXXX") || fail 'Cannot write config.'
      printf '{"config_version":1,"profile_root":"%s","package_id":"%s","subject_id":"%s"}\n' "$native" "$pkg" "$subid" > "$tmp" &&
        mv -f "$tmp" "$config" || fail 'Cannot commit binding.'
    fi
  fi
  printf '{"ok":true,"command":"%s","root":"%s","schema_version":4,"package_id":"%s","subject_id":"%s","capture_mode":"%s","profile_version":%s,"progress_version":%s,"created":[%s]%s}\n' \
    "$COMMAND" "$native" "$pkg" "$subid" "$capture" "$pv" "$cv" "$created" "${file_count:+,\"file_count\":$file_count}"
}
