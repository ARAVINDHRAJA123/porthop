#!/bin/bash
# Engine tests against a simulated iPhone. No real device is touched.
set -euo pipefail
cd "$(dirname "$0")"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
./make_fake_phone.sh "$T/phone" >/dev/null
SPYWARE=1 ./make_fake_backup.py "$T/spybackup/0000-SPY"
./make_fake_backup.py "$T/backup/0000-TEST"; ENCRYPTED=1 ./make_fake_backup.py "$T/backup/0000-LOCKED"; ./encrypt_fake_backup.py "$T/backup/0000-TEST" "$T/backup/0000-SECURE" "correct horse"
cp EngineTests.swift "$T/main.swift"
swiftc -swift-version 5 -O ../Sources/Models.swift ../Sources/Device.swift ../Sources/Catalog.swift ../Sources/Exporter.swift ../Sources/Already.swift ../Sources/Thumbnails.swift ../Sources/Volumes.swift ../Sources/Backup.swift ../Sources/BackupHealth.swift ../Sources/Ask.swift ../Sources/Android.swift ../Sources/LocationScrubber.swift ../Sources/Updates.swift ../Sources/BackupReader.swift ../Sources/BackupCrypto.swift ../Sources/Spyware.swift ../Sources/ScreenStream.swift ../Sources/Music.swift ../Sources/Apps.swift ../Sources/Cleanup.swift ../Sources/Vault.swift ../Sources/TuneUp.swift ../Sources/Licence.swift ../Sources/WindowFit.swift ../Sources/WipeCheck.swift ../Sources/Trouble.swift "$T/main.swift" -lsqlite3 -o "$T/enginetest" 2>&1 | grep error || true
PORTHOP_WIPECHECK_DIR="$PWD/../wipecheck" FAKE_PHONE="$T/phone" "$T/enginetest" "$T" "$PWD/fake-tools"
# The Windows engine continues the vault the Mac engine just wrote: one drive works with both apps.
node ../windows/test/vault-compat.js "$T"
# The porthop command line, against the same simulated iPhone.
swiftc -swift-version 5 -O ../Sources/Models.swift ../Sources/Device.swift ../Sources/Catalog.swift ../Sources/Exporter.swift ../Sources/Already.swift ../Sources/Backup.swift ../Sources/BackupHealth.swift ../Sources/Android.swift ../Sources/LocationScrubber.swift ../Sources/Spyware.swift ../Sources/BackupReader.swift ../Sources/BackupCrypto.swift ../Sources/Apps.swift ../Sources/Music.swift ../Sources/Vault.swift ../Sources/TuneUp.swift ../Sources/Licence.swift ../CLI/main.swift -D UITEST -lsqlite3 -o "$T/porthop" 2>&1 | grep error || true
export FAKE_PHONE="$T/phone" PORTHOP_TOOLS_DIR="$PWD/fake-tools"
cli_fail=0
has() { case "$1" in *"$2"*) ;; *) echo "  porthop: missing $2"; cli_fail=1 ;; esac; }
has "$("$T/porthop" devices --json)" '"kind" : "ios"'
has "$("$T/porthop" groups)" $'smart_hidden\tHidden\t39 items'
has "$("$T/porthop" groups --json)" '"id" : "person:mum"'
set +e
first="$("$T/porthop" copy Hidden "$T/cli-out" --pattern "{year}/{month}" --names "{year}-{month}-{day} {hour}.{minute}.{second}" 2>/dev/null)"; code1=$?
again="$("$T/porthop" copy smart_hidden "$T/cli-out" --pattern "{year}/{month}" --names "{year}-{month}-{day} {hour}.{minute}.{second}" --json 2>/dev/null)"
"$T/porthop" copy "No Such Album" "$T/cli-out" >/dev/null 2>&1; code3=$?
set -e
has "$first" "Copied 38, already there 0, couldn't copy 1"; has "$again" '"skipped" : 38'
[ $code1 -eq 1 ] && [ $code3 -eq 2 ] || { echo "  porthop: exit codes $code1 $code3"; cli_fail=1; }
export PORTHOP_INDICATORS_DIR="$T/indicators-cli"
has "$("$T/porthop" indicators golden/spyware/indicators.stix2)" "17 indicators from 1 source"
set +e
spy="$("$T/porthop" check "$T/spybackup/0000-SPY" --json)"; code4=$?
"$T/porthop" check "$T/backup/0000-TEST" >/dev/null; code5=$?
music="$("$T/porthop" music "$T/cli-music" --json 2>/dev/null)"; code6=$?
# An encrypted backup's password is typed at a prompt or piped in, so it never shows in the process list.
printf 'correct horse\n' | "$T/porthop" check "$T/backup/0000-SECURE" >/dev/null 2>&1; code7=$?
locked="$("$T/porthop" check "$T/backup/0000-SECURE" 2>&1 </dev/null)"; code8=$?
printf 'wrong\n' | "$T/porthop" check "$T/backup/0000-SECURE" >/dev/null 2>&1; code9=$?
set -e
has "$spy" '"spyware" : "StalkTest"'; has "$("$T/porthop" verify "$T/backup/0000-TEST")" "Complete and checked"; has "$(printf 'correct horse\n' | "$T/porthop" verify "$T/backup/0000-SECURE" --json)" '"opened" : true'; has "$music" '"copied" : 5'; has "$("$T/porthop" apps)" $'com.example.notes	Tabs & Notes'; has "$locked" "pipe it in"
[ $code4 -eq 1 ] && [ $code5 -eq 0 ] && [ $code6 -eq 0 ] || { echo "  porthop: check/music exit codes $code4 $code5 $code6"; cli_fail=1; }
[ $code7 -eq 0 ] && [ $code8 -eq 2 ] && [ $code9 -eq 2 ] || { echo "  porthop: password exit codes $code7 $code8 $code9"; cli_fail=1; }
[ "$(find "$T/cli-out" -type f \( -name '*.JPG' -o -name '*.MOV' \) | wc -l | tr -d ' ')" = "38" ] || { echo "  porthop: wrong file count"; cli_fail=1; }
# PortHop Pro and the vault from the command line (a test licence key, checked against the test key, on a fixed build date).
export PORTHOP_LICENCE_KEY="$(tr -d '[:space:]' < golden/licence/test-key.pub)" PORTHOP_LICENCE_DIR="$T/lic" PORTHOP_BUILD_DATE=2026-12-11
key="$(python3 -c 'import json;print(json.load(open("golden/licence/cases.json"))["cases"][0]["key"])')"
set +e
"$T/porthop" vault "$T/cli-vault" >/dev/null 2>&1; code10=$?
"$T/porthop" licence PORTHOP-nonsense >/dev/null 2>&1; code11=$?
pro="$("$T/porthop" licence "$key")"; code12=$?
v1="$("$T/porthop" vault "$T/cli-vault" --json 2>/dev/null)"; code13=$?
v2="$("$T/porthop" vault "$T/cli-vault" --json 2>/dev/null)"
vs="$("$T/porthop" vault status "$T/cli-vault")"
"$T/porthop" vault verify "$T/cli-vault" >/dev/null; code14=$?
vx="$("$T/porthop" vault export "$T/cli-vault" "$T/cli-restore" --album "Goa Trip" --json)"; code15=$?
set -e
has "$pro" "PortHop Pro · updates until"; has "$v1" '"new" : 50'; has "$v1" '"onlyInICloud" : 1'; has "$v2" '"newFiles" : 0'; has "$vs" "56 files"; has "$vx" '"copied" : 3'
[ $code10 -eq 4 ] && [ $code11 -eq 2 ] && [ $code12 -eq 0 ] && [ $code13 -eq 0 ] && [ $code14 -eq 0 ] && [ $code15 -eq 0 ] || { echo "  porthop: vault/licence exit codes $code10 $code11 $code12 $code13 $code14 $code15"; cli_fail=1; }
# Trust: an unpaired device is asked to trust this Mac (the simulated one says yes on the first prompt).
touch "$T/unpaired"
pr1="$(FAKE_UNPAIRED="$T/unpaired" "$T/porthop" pair 2>&1)"; pr2="$("$T/porthop" pair 2>&1)"
has "$pr1" "Tap Trust on the device"; has "$pr1" "now trusts this Mac"; has "$pr2" "trusts this Mac."
if [ $cli_fail = 0 ]; then echo "PASS porthop command line"; else echo "FAIL porthop command line"; exit 1; fi
