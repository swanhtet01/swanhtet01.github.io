import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

// These are observed log signals, not a causal diagnosis. A failed build can
// emit several of them, and the generic Gradle footer adds no detail.
const knownSignals = [
  ['build_identity', /shop_android_build_identity_(?:missing|mismatch)|shop_android_(?:production|qa)_identity_mismatch/i],
  ['signing_configuration', /shop_android_release_keystore_unavailable/],
  ['dart_dependency', /Couldn't resolve the package|Not found: 'package:|Error when reading 'package:/i],
  ['dart_aot', /AOT compilation failed|Target aot_android[^\n]* failed/i],
  ['dependency_fetch', /Could not resolve all files for configuration|Could not resolve (?:project|com\.)|Could not download/i],
  ['android_sdk', /SDK location not found|Failed to find (?:Build Tools|Platform SDK)|Android SDK not found/i],
  ['storage', /No space left on device|There is not enough space on the disk/i],
  ['expected_signing_guard', /shop_android_release_signing_unavailable/],
  ['gradle_other', /Gradle task [^\n]* failed with exit code|BUILD FAILED/i],
]

export function classifyShopAndroidBuildOutput(raw) {
  if (!raw) return 'empty_output'
  const matches = knownSignals
    .filter(([label, pattern]) => label !== 'gradle_other' && pattern.test(raw))
    .map(([label]) => label)
  if (matches.length) return matches.join(',')
  return knownSignals.find(([label]) => label === 'gradle_other')?.[1].test(raw)
    ? 'gradle_other'
    : 'unclassified'
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const output = readFileSync(0, 'utf8')
    process.stdout.write(`shop_android_release_observed_signals=${classifyShopAndroidBuildOutput(output)}\n`)
  } catch {
    process.stdout.write('shop_android_release_observed_signals=classifier_error\n')
    process.exitCode = 1
  }
}
