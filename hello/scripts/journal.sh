# Native POSIX journal. The lock owns unpublished files, pending owns the redo set.
journal_clean() {
  if [ -n "$stage" ] && [ -d "$stage" ] && [ ! -L "$stage" ]; then
    rm -f "$stage"/[0-9]* "$stage/plan"
    rmdir "$stage"
  fi
  if [ -n "$write_lock" ]; then rm -f "$write_lock/publish"; fi
  for x in request changes copies deletes inventory oldlist sorted response errors; do rm -f "$work/$x"; done
  v4_cleanup
}

journal_check_path() {
  case "$1" in
    07-认知探索/0[3456]-*/X-*-对照.md|0[1-6]-*|08-应用成果/*/说明.md|09-档案管理/0[123]-*|09-档案管理/04-资料包管理/state.json|个人信息版图.md|个人全景档案.md|人生时间线.md) ;;
    *) fail 'Invalid transaction path.' ;;
  esac
  case "/$1/" in *'/../'*|*'/./'*|*'//'*|*'\'*|*':'*|*'"'*) fail 'Unsafe path.' ;; esac
  dir=$ROOT
  rest=$1
  while [ -n "$rest" ]; do
    dir=$dir/${rest%%/*}
    [ ! -L "$dir" ] || fail 'Linked transaction path.'
    case "$rest" in */*) rest=${rest#*/} ;; *) break ;; esac
  done
}

journal_hash() {
  if [ ! -e "$1" ]; then printf '%s' '-'; return; fi
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  sha256_file "$1"
}

journal_plan() {
  [ -n "$TARGET_ARG" ] || fail 'Specify legacy directory with --target.'
  case "$TARGET_ARG" in [A-Za-z]:*) TARGET_ARG=$(cygpath -u "$TARGET_ARG") || fail 'Invalid old path.' ;; esac
  [ ! -L "$TARGET_ARG" ] || fail 'Linked legacy root.'
  old=$(cd "$TARGET_ARG" && pwd -P) || fail 'Missing legacy root.'
  for base in "$ROOT" "$install"; do
    case "$old/" in "$base/"*) fail 'Overlapping paths.' ;; esac
    case "$base/" in "$old/"*) fail 'Overlapping paths.' ;; esac
  done
  [ ! -L "$old/.hello-state" ] && [ -f "$old/.hello-state" ] &&
    grep -Eq '^schema_version=(1|2|3|target-draft-0\.1)[[:space:]]*$' "$old/.hello-state" || fail 'Unknown legacy layout.'
  (cd "$old" && find . ! -name . -print) > "$work/oldlist" || fail 'Cannot scan old package.'
  LC_ALL=C sort "$work/oldlist" > "$work/sorted" || fail 'Cannot sort.'
  while IFS= read -r entry; do
    case "$entry" in ./*) name=${entry#./} ;; *) fail 'Invalid filename.' ;; esac
    case "/$name/" in */.hello/*|*/.hello-lock/*|*/.hello-transaction/*|*/.hello-layout-transaction/*|*"$tab"*|*'\'*|*'"'*|*'/../'*) fail 'Unsafe legacy path.' ;; esac
    [ ! -L "$old/$name" ] || fail 'Linked legacy path.'
    if [ -d "$old/$name" ]; then continue; fi
    sum=$(journal_hash "$old/$name") || fail 'Invalid legacy file.'
    [ "${#sum}" = 64 ] || fail 'Invalid legacy digest.'
    printf '%s\t%s\n' "$sum" "$name" >> "$work/inventory" || fail 'Cannot save inventory.'
  done < "$work/sorted"
}

journal_complete() {
  [ -f "$pending/plan" ] && [ ! -L "$pending/plan" ] || fail 'Missing transaction.'
  {
    IFS= read -r owner
    [ "$owner" = "$pkg $subid" ] || fail 'Foreign transaction.'
    n=0
    while IFS="$tab" read -r before after name; do
      n=$((n+1))
      journal_check_path "$name"
      dest=$ROOT/$name
      actual=$(journal_hash "$dest") || fail 'Invalid destination.'
      [ "$actual" = "$before" ] || [ "$actual" = "$after" ] || fail "Conflict: $name"
      if [ "$after" = '-' ]; then
        case "$name" in "$archive"*) rm -f "$dest" || fail 'Rollback failed.' ;; *) fail 'Invalid rollback.' ;; esac
      else
        [ "$(journal_hash "$pending/$n")" = "$after" ] || fail "Damaged transaction: $name"
        if [ "$actual" != "$after" ]; then
          mkdir -p "${dest%/*}" && cp "$pending/$n" "$write_lock/publish" &&
            mv -f "$write_lock/publish" "$dest" || fail 'Cannot publish. Run recover.'
        fi
      fi
      [ "$SIMULATE_FAILURE" = false ] || fail 'Interrupted after first write. Run recover.'
    done
    [ "$n" -gt 0 ] || fail 'Empty transaction.'
  } < "$pending/plan"
  COMMAND=rebuild-index
  v4_inventory
  COMMAND=journal
  mv "$pending" "$stage" || fail 'Cannot finish transaction.'
}

journal_run() {
  stage=$write_lock/stage
  pending=$admin/事务/pending
  archive=05-原始资料/09-其他授权材料/旧包/年份待核实/
  trap journal_clean EXIT
  [ ! -L "$admin/事务" ] && [ ! -L "$pending" ] || fail 'Linked transaction.'
  [ -n "$INPUT" ] || fail 'Missing --input.'
  case "$INPUT" in [A-Za-z]:*) INPUT=$(cygpath -u "$INPUT") || fail 'Invalid input.' ;; esac
  [ -f "$INPUT" ] && [ ! -L "$INPUT" ] && cp "$INPUT" "$work/request" || fail 'Invalid request.'
  INPUT=$work/request
  v4_get "$INPUT" op
  op=$values
  case "$op" in plan|preview|resume|context|coverage|asof) ;; *) require_confirmed ;; esac
  if [ "$op" = recover ]; then
    journal_complete
    v4_get "$admin/state.json" 'profile_version progress_version'
    { read -r pv; read -r cv; } <<EOF
$values
EOF
    printf '{"ok":true,"command":"journal","op":"recover","profile_version":%s,"progress_version":%s}\n' "$pv" "$cv"
    return
  fi
  [ ! -e "$pending" ] || fail 'Interrupted journal; recover first.'
  v4_inventory
  old=; material_hash=; material=
  if [ "$op" = extract ] && [ -n "$TARGET_ARG" ]; then
    case "$TARGET_ARG" in [A-Za-z]:*) TARGET_ARG=$(cygpath -u "$TARGET_ARG") || fail 'Invalid original.' ;; esac
    [ -f "$TARGET_ARG" ] && [ ! -L "$TARGET_ARG" ] || fail 'Missing original.'
    material=$TARGET_ARG
    material_hash=$(journal_hash "$material") || fail 'Cannot verify original.'
  fi
  case "$op" in plan|import|rollback) journal_plan ;; esac
  mkdir "$stage" || fail 'Cannot prepare changes.'
  HELLO_MATERIAL="$material" LC_ALL=C awk -v materialHash="$material_hash" -v mode=journal -v schema="$spec" -v request="$INPUT" -v root="$ROOT" -v old="$old" \
      -v now="$(utc_now)" -v pkg="$pkg" -v subid="$subid" -v pv="$pv" -v cv="$cv" -v capture="$capture" \
      -v stage="$stage" -v archive="$archive" -v work="$work" -v hashes="$work/hashes" \
      -v matrixTemplate="$SCRIPT_DIR/../assets/profile-templates/target-package/主题覆盖矩阵.md" \
      -f "$SCRIPT_DIR/layout4.awk" -f "$SCRIPT_DIR/interview.awk" -f "$SCRIPT_DIR/history.awk" -f "$SCRIPT_DIR/extraction.awk" -f "$SCRIPT_DIR/journal.awk" /dev/null > "$work/response" 2> "$work/errors" || fail "$(cat "$work/errors")"
  if [ -s "$work/changes" ]; then
    printf '%s %s\n' "$pkg" "$subid" > "$stage/plan" || fail 'Cannot stage.'
    n=0
    while IFS= read -r name; do
      n=$((n+1))
      journal_check_path "$name"
      before=$(journal_hash "$ROOT/$name") || fail 'Invalid preimage.'
      after=$(journal_hash "$stage/$n") || fail 'Missing payload.'
      [ "${#after}" = 64 ] || fail 'Invalid payload.'
      printf '%s\t%s\t%s\n' "$before" "$after" "$name" >> "$stage/plan" || fail 'Cannot stage.'
    done < "$work/changes"
    if [ -s "$work/copies" ]; then
      while IFS="$tab" read -r name sum orig; do
        n=$((n+1))
        journal_check_path "$name"
        [ ! -e "$ROOT/$name" ] && cp "$old/$orig" "$stage/$n" &&
          [ "$(journal_hash "$stage/$n")" = "$sum" ] || fail 'Legacy data changed or destination exists.'
        printf '%s\t%s\t%s\n' '-' "$sum" "$name" >> "$stage/plan" || fail 'Cannot stage.'
      done < "$work/copies"
    fi
    if [ -s "$work/deletes" ]; then
      while IFS="$tab" read -r name sum; do
        journal_check_path "$name"
        [ "$(journal_hash "$ROOT/$name")" = "$sum" ] || fail 'Archive changed.'
        printf '%s\t%s\t%s\n' "$sum" '-' "$name" >> "$stage/plan" || fail 'Cannot stage.'
      done < "$work/deletes"
    fi
    mkdir -p "$admin/事务" && mv "$stage" "$pending" || fail 'Cannot start transaction.'
    journal_complete
  fi
  cat "$work/response"
}
