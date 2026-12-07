#!/usr/bin/env bash
# Smoke test for customdb.sh.
#
# Copies the given script into a disposable directory, drives a fixed command
# sequence through its interactive CLI over stdin, and writes the transcript
# to an output file. Timestamps, long hex identifiers and the temporary path
# are normalised so two transcripts from different runs or different builds
# can be compared with diff. The storage_usage row for the disposable project is
# dropped because it includes the size of customdb.sh, which differs between builds.
#
# Usage:
#   tests/smoke.sh <path/to/customdb.sh> <output-transcript>
#
# To check a refactor, run it against the previous release and the new file and
# diff the two transcripts; they should be identical.
set -u

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <path/to/customdb.sh> <output-transcript>" >&2
    exit 2
fi

src=$(readlink -f -- "$1") || exit 2
out=$(readlink -f -- "$2") || exit 2
[ -f "$src" ] || { echo "Error: script not found: $src" >&2; exit 2; }

work=$(mktemp -d) || exit 1
trap 'rm -rf -- "$work"' EXIT
cp -- "$src" "$work/customdb.sh" || exit 1
# Builds that ship the Python package keep it in lib/ next to the script.
if [ -d "$(dirname -- "$src")/lib" ]; then
    cp -R -- "$(dirname -- "$src")/lib" "$work/lib" || exit 1
fi

cat > "$work/commands.txt" <<'CMDS'
help --page=1
create_database alpha
use alpha
create_table people,pets
create_column people name,age,city
create_column pets name,owner
insert_into people name "Ana" age "31" city "Lisboa"
insert_into people name "Bruno" age "42" city "Porto"
insert_into people name "Carla" age "27" city "Faro"
insert_into pets name "Rex" owner "Ana"
show_tables
show_tables people
show_columns people,pets
select_from people
select_from people --where=city=Porto
select_from people --order-by=age --desc --limit=2
search people name "Carla"
update people name Bruno Bruno2
delete_record pets name Rex
index people on
index people status
index people rebuild
index people status
rename_column people city town
rename_table pets animals
drop_column people age
show_tables
describe alpha
create_database beta
use beta
create_table scratch
drop_table scratch
show_databases
use alpha
rename_database beta gamma
show_databases
drop_database gamma
dump_db
api_permissions read true
webhook_list
conn_list
addon_list
backup_configs
backup snap1 --force
backups
backup_restore snap1 --force
backup_delete snap1 --force
backups
export --format json
import --dry-run
storage_usage --summary
exit
CMDS

(
    cd -- "$work" || exit 1
    bash customdb.sh < "$work/commands.txt" 2>&1
) \
  | sed -E \
      -e 's/[0-9]{4}-[0-9]{2}-[0-9]{2}[T_ ][0-9:.-]+(Z|[+-][0-9:]+)?/<TS>/g' \
      -e 's/[0-9]{8}[-_][0-9]{6}/<TS>/g' \
      -e 's/[0-9a-f]{32,}/<HEX>/g' \
      -e "s#$work#<WORK>#g" \
      -e 's/[0-9.]+ KB +│ <TS>/<SIZE> │ <TS>/' \
      -e '/<WORK> .*B \(/d' \
  > "$out"

status=$?
echo "Transcript written to $out ($(wc -l < "$out") lines)"
exit "$status"
