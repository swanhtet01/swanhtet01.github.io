#!/usr/bin/env bash
set -euo pipefail

# This job installs an admitted APK; it does not compile native code.
# Release only the non-default NDK package from this ephemeral runner.
sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
test "$sdk_root" = /usr/local/lib/android/sdk
test -d "${ANDROID_AVD_HOME:-}"
ndk="$sdk_root/ndk/29.0.14206865"
test -d "$ndk" && test ! -L "$ndk"
test "$(realpath "$ndk")" = "$ndk"
grep -Eq '^Pkg\.Revision[[:space:]]*=[[:space:]]*29\.0\.14206865$' "$ndk/source.properties"

sdkmanager_bin="$(command -v sdkmanager)"
case "$(realpath "$sdkmanager_bin")" in
  "$sdk_root"/cmdline-tools/*/bin/sdkmanager) ;;
  *) exit 1 ;;
esac

before_mib="$(df -Pm "$ANDROID_AVD_HOME" | awk 'NR == 2 { print $4 }')"
ndk_mib="$(du -sm "$ndk" | awk '{ print $1 }')"
[[ "$before_mib" =~ ^[0-9]+$ && "$ndk_mib" =~ ^[0-9]+$ ]]
printf 'AVD free before: %s MiB; unused NDK: %s MiB\n' "$before_mib" "$ndk_mib"
test "$ndk_mib" -ge 500

sudo -n timeout 120 "$sdkmanager_bin" --uninstall 'ndk;29.0.14206865' --sdk_root="$sdk_root" >/dev/null
test ! -e "$ndk"
after_mib="$(df -Pm "$ANDROID_AVD_HOME" | awk 'NR == 2 { print $4 }')"
[[ "$after_mib" =~ ^[0-9]+$ ]]
printf 'AVD free after: %s MiB; minimum: 8000 MiB\n' "$after_mib"
test "$after_mib" -ge 8000
printf 'capacity-preflight-v1\n' > "$RUNNER_TEMP/shop-avd-capacity-ok"
