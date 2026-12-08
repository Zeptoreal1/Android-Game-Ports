#!/usr/bin/env bash
# Read only. The binary must be identical to the approved QA7 draft. No fallback assets.
set -euo pipefail
repo=Zeptoreal1/Android-Game-Ports
sha=6df60f2b221d9bc6bbec9f5b10870a84b4267bed0a6aeddb63c56c7cb127fae9
cert=6436df1aa400ced72378447cf1ce7a485453b670b49d3688e5f49faca6dbae2a
tag=legacy-android-qa-48178645022
release=474446933
asset=852697587
apkname=VS-Impostor-Legacy-Unlocked-QA-Android-arm64.apk
[[ "$GITHUB_REPOSITORY" == "$repo" && "$GITHUB_REF" == refs/heads/impostor-legacy-android ]]
[[ "$(gh api "repos/$repo" --jq .private)" == true ]]
mkdir -p -- "$RUNNER_TEMP/qa7-fixed" qa7-evidence
base="$RUNNER_TEMP/qa7-fixed"; apk="$base/qa7.apk"
if ! gh api "repos/$repo/releases/$release" > "$base/release.json"; then
  echo "::error::Read-only GITHUB_TOKEN cannot see this exact draft (private drafts can require push access). No scope escalation or release changes performed."; exit 1
fi
jq -e --arg tag "$tag" --arg name "$apkname" --arg digest "sha256:$sha" '
  .id==474446933 and .draft==true and .tag_name==$tag and
  .target_commitish=="f76b32fd514ef5de34f1cd479d5d57e06bb4ac7b" and
  ([.assets[] | select(.id==852697587 and .name==$name and .state=="uploaded" and
        .size==1070800642 and .digest==$digest)] | length)==1
' "$base/release.json" > /dev/null
timeout 300 gh api -H 'Accept: application/octet-stream' "repos/$repo/releases/assets/$asset" > "$apk"
test "$(stat -c %s "$apk")" = 1070800642
printf '%s  %s\n' "$sha" "$apk" | sha256sum -c -
sdktool="$(find "$ANDROID_HOME/cmdline-tools" -type f -path '*/bin/sdkmanager' | sort -V | tail -1)"
test -x "$sdktool"
bt="$ANDROID_HOME/build-tools/36.0.0"
if [[ ! -x "$bt/apksigner" || ! -x "$bt/aapt" ]]; then timeout 240 "$sdktool" 'build-tools;36.0.0'; fi
"$bt/apksigner" verify --verbose --print-certs "$apk" > qa7-evidence/signer.txt
mapfile -t signers < <(sed -nE 's/^Signer #[0-9]+ certificate SHA-256 digest: ([0-9a-f]{64})$/\1/p' qa7-evidence/signer.txt)
[[ "${#signers[@]}" == 1 && "${signers[0]}" == "$cert" ]]
"$bt/aapt" dump badging "$apk" > "$base/badging.txt"
grep -E "^package: name='io\.vsimpostor\.legacy\.qa\.unlocked'([[:space:]]|$)" "$base/badging.txt" > qa7-evidence/package.txt
grep -E "^native-code:.*'arm64-v8a'" "$base/badging.txt" >> qa7-evidence/package.txt
printf '%s\n' "$sha" > qa7-evidence/apk.sha256
printf 'APK=%s\n' "$apk" >> "$GITHUB_ENV"
printf 'Verified QA7 signed APK; asset %s, %s bytes, SHA-256 %s.\n' "$asset" "$(stat -c %s "$apk")" "$sha"
