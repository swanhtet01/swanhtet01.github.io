import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { classifyShopAndroidBuildOutput } from './classify_shop_android_build_output.mjs'

const script = fileURLToPath(new URL('./classify_shop_android_build_output.mjs', import.meta.url))

test('classifies known Android release errors into fixed labels', () => {
  for (const [raw, expected] of [
    ['shop_android_release_signing_unavailable', 'expected_signing_guard'],
    ['shop_android_build_identity_mismatch', 'build_identity'],
    ['shop_android_build_identity_missing', 'build_identity'],
    ["Error: Couldn't resolve the package 'private'", 'dart_dependency'],
    ['Error: AOT compilation failed', 'dart_aot'],
    ['Could not resolve all files for configuration', 'dependency_fetch'],
    ['SDK location not found', 'android_sdk'],
    ['No space left on device', 'storage'],
    ['Gradle task assembleProductionRelease failed with exit code 1', 'gradle_other'],
    ['PRIVATE_UNRECOGNIZED_OUTPUT', 'unclassified'],
    ['', 'empty_output'],
  ]) {
    assert.equal(classifyShopAndroidBuildOutput(raw), expected)
  }
  assert.equal(
    classifyShopAndroidBuildOutput('BUILD FAILED\nError: AOT compilation failed'),
    'dart_aot',
  )
})

test('reports overlapping observed signals without selecting a purported cause', () => {
  assert.equal(
    classifyShopAndroidBuildOutput('Could not download a dependency\nNo space left on device\nBUILD FAILED'),
    'dependency_fetch,storage',
  )
  assert.equal(
    classifyShopAndroidBuildOutput('Error: AOT compilation failed\nNo space left on device\nBUILD FAILED'),
    'dart_aot,storage',
  )
})

test('CLI emits only one fixed category and never echoes raw build output', () => {
  const privateText = 'SYNTHETIC_PRIVATE_BUILD_DETAIL=fixture_value'
  const raw = `Error: AOT compilation failed\n${privateText}`
  const result = spawnSync(process.execPath, [script], {
    input: raw,
    encoding: 'utf8',
  })
  assert.equal(result.status, 0)
  assert.equal(result.stdout, 'shop_android_release_observed_signals=dart_aot\n')
  assert.equal(result.stderr, '')
  assert.ok(!`${result.stdout}${result.stderr}`.includes(privateText))
})

test('unrecognized private output is not printed by the CLI', () => {
  const result = spawnSync(process.execPath, [script], {
    input: 'PRIVATE_UNRECOGNIZED_OUTPUT',
    encoding: 'utf8',
  })
  assert.equal(result.status, 0)
  assert.equal(result.stdout, 'shop_android_release_observed_signals=unclassified\n')
  assert.equal(result.stderr, '')
})
