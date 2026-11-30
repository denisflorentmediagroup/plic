#!/usr/bin/env bash
# set-push-keys.sh — Give the push gateway its two APNs keys through
# dialogs, then deploy it.
#
# Asks for the sandbox key (development builds) and the production key
# (App Store builds): each key's ID, then its .p8 file. The values go
# straight from the dialogs to `wrangler secret put` and are never written
# anywhere else or printed.
#
# Usage: ./scripts/set-push-keys.sh

set -euo pipefail
cd "$(dirname "$0")/../push-gateway"

trap 'say "Échec pendant l’envoi à Cloudflare. Rien n’a été affiché des clés ; relancez le script pour recommencer." stop' ERR

# Shows a dialog; prints the button pressed, or exits on Cancel.
ask() {
  osascript - "$@" <<'APPLESCRIPT'
on run argv
  set answer to display dialog (item 1 of argv) with title "Plic — clés de notification" default answer (item 2 of argv) buttons {"Annuler", "Continuer"} default button "Continuer" cancel button "Annuler"
  return text returned of answer
end run
APPLESCRIPT
}

say() {
  osascript - "$@" <<'APPLESCRIPT' >/dev/null
on run argv
  if item 2 of argv is "stop" then
    display dialog (item 1 of argv) with title "Plic — clés de notification" buttons {"OK"} default button "OK" with icon stop
  else
    display dialog (item 1 of argv) with title "Plic — clés de notification" buttons {"OK"} default button "OK" with icon note
  end if
end run
APPLESCRIPT
}

pick_file() {
  osascript - "$1" <<'APPLESCRIPT'
on run argv
  set chosen to choose file with prompt (item 1 of argv) default location (path to downloads folder)
  return POSIX path of chosen
end run
APPLESCRIPT
}

# Asks for one environment's key ID and .p8 file, checks them, and stores
# them as the gateway's secrets.
key_for() {
  local label="$1" prefix="$2" key_id file
  key_id=$(ask "Identifiant de la clé $label (10 caractères, affiché dans Certificates, Identifiers & Profiles › Keys) :" "") || exit 1
  key_id=$(printf %s "$key_id" | tr -d '[:space:]')
  if [[ ! "$key_id" =~ ^[A-Z0-9]{10}$ ]]; then
    say "« $key_id » n’est pas un identifiant de clé : il en faut un de 10 lettres majuscules et chiffres." stop
    exit 1
  fi
  file=$(pick_file "Choisissez le fichier .p8 de la clé $label ($key_id).") || exit 1
  if ! grep -q "BEGIN PRIVATE KEY" "$file"; then
    say "Ce fichier n’est pas une clé .p8." stop
    exit 1
  fi
  printf %s "$key_id" | npx --yes wrangler secret put "${prefix}_KEY_ID" >/dev/null
  npx --yes wrangler secret put "${prefix}_PRIVATE_KEY" < "$file" >/dev/null
}

say "Je vais vous demander les deux clés : d’abord celle de développement (sandbox), puis celle de production. Pour chacune, son identifiant, puis son fichier .p8." note

key_for "de développement (sandbox)" APNS_SANDBOX
key_for "de production" APNS_PRODUCTION

npx --yes wrangler deploy >/dev/null

# The single key the gateway used before; gone if already deleted.
for old in APNS_KEY_ID APNS_PRIVATE_KEY; do
  echo y | npx --yes wrangler secret delete "$old" >/dev/null 2>&1 || true
done

say "C’est fait : les deux clés sont en place et la passerelle est en ligne." note
echo "Push gateway deployed with both keys."
