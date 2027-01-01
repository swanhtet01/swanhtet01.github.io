# Private native signing readback proposal

Status: source candidate for independent review. Not wired into a workflow or
approved for distribution. Production package/version, signer fingerprint,
publisher identity and key custody are UNKNOWN until owner evidence supplies
them. No production credentials or approved values are supplied here.

## Existing gates remain authoritative

`mobile/shop_pos/android/app/build.gradle.kts` requires all four
`SHOP_ANDROID_*` Gradle properties and an existing keystore for release tasks.
`.github/workflows/shop-native-ci.yml` deliberately removes these inputs, tests
unsigned-release refusal, and retains debug Android/unsigned Windows packages.
`tools/verify_shop_native_release_preflight.mjs --strict` separately requires
approved native release metadata and the Windows implementation contract.
This proposal changes none of those paths and creates no workflow.

## Android post-build boundary

`tools/verify_shop_android_release_artifact.py` is an offline, read-only check
of an already assembled APK. It does not build, sign, install, upload or grant
release authority. Its CLI has no mock-inspector or signature-bypass switch.

The authorized caller must retain a same-run source/build/APK binding and have
an independent reviewer pin its exact SHA-256 through the existing private
admission route. A file's own `approved` flag is not accepted. A checksum typed
by an untrusted artifact producer is not authority. Current debug artifacts
cannot satisfy this production-release contract.

The JSON binding has exactly these fields (no default production values):

| Field | Meaning |
| --- | --- |
| `schema` | `supermega.shop.android-artifact-binding.v1` |
| `profile`, `buildType` | `production`, `release` |
| `sourceSha`, `sourceTree`, `nativeTree` | Full commit, root tree and `mobile/shop_pos` tree from the admitted clean build |
| `apkSha256`, `apkBytes` | Exact assembled and signed APK read back by that build |
| `applicationId` | Independently approved package ID; QA/local-pilot/default placeholder IDs refused |
| `versionCode`, `versionName` | Exact approved Android manifest values; initial placeholder code refused |
| `abis` | Sorted unique exact ABI list |
| `certificateSha256` | Approved signing certificate's raw DER SHA-256; never a private key |
| `tools` | Exact `java`, `apksignerJar`, `aapt2` file SHA-256 values from the admitted toolchain |

The trusted toolchain boundary is an isolated, single-writer build/inspection
host, with already reviewed complete JRE/SDK installations. Pinning these three
entry files alone does not authenticate their transitive native libraries or
defend against a hostile process running as the same user. No arbitrary tool
download, PATH-selected inspector, concurrent source writer or untrusted
inspection callback is admitted. Resolve tool paths to regular absolute files.

The verifier checks the actual clean Git commit/root/native tree, including
refusal of skip-worktree/assume-unchanged entries. It hashes the original APK,
copies it into private scratch, validates its ZIP inventory and Flutter ABI
members, and invokes the pinned SDK tools on that snapshot:

1. `java -jar apksigner.jar verify --verbose --print-certs`: require success,
   v2 or v3 verification and exactly the pinned single signer; Android Debug
   certificates are refused.
2. `aapt2 dump badging`: compare compiled package, version and ABI values.
3. `aapt2 dump xmltree --file AndroidManifest.xml`: refuse debuggable, test-only
   and synthetic/local-pilot capability metadata.

Tools, original APK and snapshot are checked around inspection; source and
binding are checked again before returning. No raw tool output, signer subject,
workspace path or secret enters the result. Each inspector is limited to 30
seconds; output over 4 MiB is refused. This is not an adversarial process/disk
quota sandbox. Temporary snapshots are removed on ordinary completion/refusal.

The APK signature does not prove which source built it. That claim depends on
the separately trusted same-run producer binding, not an app-supplied string or
arbitrary JSON report. The output is `verified-identity-only` with
`releaseArtifactAuthorized:false` and `promotionEligible:false`, always.
Existing PG17, release-metadata, backup, installed recovery and owner gates
remain separate requirements. There is no automatic promotion consumer.

After independent review, the existing owner-controlled packaging path can call:

```text
python3 tools/verify_shop_android_release_artifact.py
  --apk <exact-signed-apk> --source-root <clean-exact-source>
  --binding <reviewed-same-run-binding.json>
  --binding-sha256 <independently-pinned-binding-digest>
  --java <absolute-reviewed-java> --apksigner-jar <absolute-reviewed-jar>
  --aapt2 <absolute-reviewed-aapt2> --scratch <private-existing-scratch>
```

Offline tests use fictional source and inert ZIP members plus injected SDK
responses. They exercise the binding/refusal logic, not real signing. The real
positive check requires existing pinned Android SDK inspectors, a disposable
synthetic APK and an ephemeral QA keystore used only for that check, then
deleted. It must never be confused with approval of a production fingerprint.
No key generation is needed for the mocked contract suite.

## Separate Windows contract and missing tooling

Keep provider selection independent of this verifier. The release owner must
choose a verified legal publisher, installer format (MSIX or MSI under the
existing release metadata gate), update/rollback behavior and restricted
distribution destination. Entity eligibility is not implied by an account.
Local's provider research reports Microsoft Public Trust does not presently
list Myanmar entities; Private Trust is not broadly trusted by default.
Other providers still require eligibility/identity review and compliant key
custody. No provider or certificate purchase is selected by this proposal.

The smallest Windows packet binds exact source/root/native tree, every
distributed PE and final installer hash/size/version/architecture, verified
publisher/certificate identity, trusted code-signing chain and timestamp,
approved signing service or token/HSM custody reference, and explicit
update/rollback/distribution scope. Sign the exact bytes once through the
external owner-controlled facility; independently reverify all signed PEs and
the final installer, reject unsigned/debug/wrong-source/wrong-publisher or
replaced payloads, and retain the readback before any distribution decision.

Required tooling is an already authorized isolated Windows SDK SignTool and
format-specific MSIX/MSI inspection/packaging path, with certificate trust and
timestamp verification. Those tools and actual publisher custody are not
verified here. Branding must preserve or explicitly migrate storage-driving
identity; prove the legacy process closed before update, preserve original
stores and retain the separate database/preferences/backup migration holds.
Unsigned ZIPs and synthetic metadata never establish a Windows signature.

Provider research references (eligibility must be rechecked before selection):
- https://learn.microsoft.com/en-us/azure/artifact-signing/quickstart
- https://learn.microsoft.com/en-us/azure/artifact-signing/concept-trust-models
- https://www.sectigo.com/knowledge-base/detail/Banned-Country-List-1527076085907
- https://www.digicert.com/signing/code-signing-certificates
