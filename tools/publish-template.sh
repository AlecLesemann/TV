#!/bin/bash
# Publishes SmartTV OS @VERSION@ on GitHub: the installer, and the files that TVs update from. Made by 'tools/tv release'.
# Needs SmartTV-OS-@VERSION@.iso, or its 3 parts, next to this script. Safe to run again: it finishes what is missing.
set -euo pipefail
V=@VERSION@ REPO=@REPO@ ISO=SmartTV-OS-@VERSION@.iso
cd "$(dirname "$(readlink -f "$0")")"
say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mStopped:\033[0m %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "run this without sudo. It asks for your password when it needs it."
missing=(); for p in gh xorriso; do command -v $p >/dev/null || missing+=("$p"); done
if [ ${#missing[@]} -gt 0 ]; then
  say "Installing ${missing[*]}"
  sudo apt-get update || true
  sudo apt-get install -y "${missing[@]}" || die "Ubuntu could not install the packages. Its message is above."
fi
t=$PWD/smarttv-publish; mkdir -p "$t"
say "Preparing the files"
if [ -f "$ISO" ]; then cp "$ISO" "$t/$ISO"; else cat "$ISO".part[123] > "$t/$ISO" || die "put the 3 parts of $ISO next to this script."; fi
base64 -d > "$t/SHA256SUMS" <<<'@SUMS@'
base64 -d > "$t/SHA256SUMS.gpg" <<<'@SIG@'
rm -f "$t"/tvos_*
xorriso -osirrox on -indev "$t/$ISO" -extract /tvos/root.erofs "$t/tvos_$V.root.erofs" \
  -extract "/tvos/esp/EFI/Linux/tvos_$V.efi" "$t/tvos_$V.efi" >"$t/log" 2>&1 || die "$ISO could not be read. Download it again."
(cd "$t" && sha256sum --quiet -c SHA256SUMS && echo '@ISOSUM@' "$ISO" | sha256sum --quiet -c -) || die "a file is damaged or incomplete. Download the parts again."
gh auth status -h github.com >/dev/null 2>&1 || { say "Signing in to GitHub"; gh auth login -h github.com -p https --web; }
[ "$(gh api "repos/$REPO" --jq .permissions.push)" = true ] || die "this GitHub account can't publish to $REPO. Run 'gh auth logout', then this again, and sign in with one that can."
# A draft until every file is there, so that no TV sees half an update.
gh release view "v$V" -R "$REPO" >/dev/null 2>&1 ||
  gh release create "v$V" -R "$REPO" --draft --target main --title "SmartTV OS $V" --notes "Installer: $ISO. The other files are for TVs that update themselves."
say "Uploading 2.6 GB. This can take a while."
for f in "$ISO" "tvos_$V.root.erofs" "tvos_$V.efi" SHA256SUMS SHA256SUMS.gpg; do
  echo "$f"; gh release upload "v$V" "$t/$f" -R "$REPO" --clobber || die "the upload was interrupted. Run this again."
done
id=$(gh release view "v$V" -R "$REPO" --json databaseId --jq .databaseId 2>/dev/null || gh api "repos/$REPO/releases" --jq "map(select(.tag_name == \"v$V\"))[0].id")
gh api -X PATCH "repos/$REPO/releases/$id" -F draft=false -F prerelease=false -f make_latest=true >/dev/null
rm -rf "${t:?}"
say "Published: https://github.com/$REPO/releases/latest"
