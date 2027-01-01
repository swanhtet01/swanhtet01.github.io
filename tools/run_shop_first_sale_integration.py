#!/usr/bin/env python3
"""Guarded, one-shot first-sale integration runner; not release evidence."""
import argparse, hashlib, json, math, os, platform, re, selectors, shutil, signal, socket, stat, subprocess, sys, tempfile, threading, time, uuid, zipfile
import errno
from pathlib import Path
import xml.etree.ElementTree as ET

BASE="bf05334b602f3761cb42e071c4ad53e7df9367cf"
BASE_TREE="129a7fdaf10d26de7ceba2a07fedbdf85123565a"
# One reviewed verifier child plus runner-only admission; no generic allowance.
PUBLIC_PREDECESSOR="7f1a6a99f4fd918805eb86ebcb958def443b87bc"
PG17_IDENTITY_POSTIMAGES={
    "hq/research/postgres17-edb-source-authenticode-observation.json":
        "50a31e9c023d8c2b63e7e49e429d42b76e6303c2",
    "hq/research/postgres17-official-source-policy.json":
        "80a7dbe40a7ca1fc1daf136832019cc51112c109",
    "hq/research/postgres17-psycopg-3.3.4-pypi-release.json":
        "461ec82a8a5d127c2eafc5c4e307c642eb0e8997",
    "hq/research/postgres17-publisher-policy.json":
        "f7fb945870c2e958c6dca7c7e806d98878d6de56",
    "hq/research/postgres17-toolchain-profile.json":
        "e7dc3bd794ec1ecc9aa7f71825ab0bf65e793620",
    "tools/postgres17_windows_evidence_bootstrap.test.mjs":
        "b8e8eec466b587dfeed70f161f9d9e54cae2df11",
}
# Exact accepted bf05334b additions. Parent SHA/tree bind all other source;
# these independent mode/blob/byte pins also protect current working inputs.
VERIFIER_SOURCE_BINDINGS={
    'docs/SHOP-NATIVE-SIGNING-READBACK.md':
        ('571e8dd97537cf9e92df72715fb2d9ce58437419',7454,'5af4fb0caf19ab6cd62b5cf17e54b5223aff7028b40b0c192d70a9e01ca80a07'),
    'tools/verify_shop_android_release_artifact.py':
        ('fdfd4b7f52fdedbf1836c4c26d744785a0b9e6bf',13139,'6b20bd267ba2cf922a49d1fee2e1e6ffd3d28a5b80ae171c24a86c43defb1863'),
    'tools/verify_shop_android_release_artifact_test.py':
        ('21dd19cc7565de6a7a80feca49a6418a55526412',13168,'3763df22808e20899a6147227914ff4cf8dfadf153ea81cb72eda535355707b3'),
}
BASE_NATIVE_TREE="f8a322bf6af42ceafea21872ebe7da7d09598eb7"
EXPECTED_NATIVE_TREE="f8a322bf6af42ceafea21872ebe7da7d09598eb7"
DIAGNOSTIC_PREDECESSOR="07a6cf28b8489a1b91b653c95e918a5115c4ef3d"
BASE_REF="codex/shop-main-integration-20261022"
BASE_SHA="4977d4caafa6921e83c97c950a154d3bd8aaf584"
APP=Path("mobile/shop_pos")
TEST=APP/"integration_test/first_sale_persistence_test.dart"
TEST_SHA="09ceb7b8230029f393810c16d17be0ad103772c25c715d3d2f95f55399ad4300"
PUB=APP/"pubspec.yaml"
PUB_SHA="228f2c2b2d1478d0546a80dbedf4c4393dd8d6700f01ff350b6ebe58a68c1f8a"
LOCK=APP/"pubspec.lock"
LOCK_SHA="772540b8f7fee17c0e7a9f0185c0366775ce5d61f7c94a5ab894beeb69605ccb"
# The guarded runner executes the passing source widget regression before AVD setup.
SOURCE_WIDGET_ONLY=False
WIDGET_TEST=APP/"test/widget_test_support.dart"
WIDGET_TEST_SHA="74fa2b1f7a813dfc6bd55f325394176c9a3afadeb89556edbdd40b1838dbde03"
ENROLLMENT_STORE_TEST=APP/"test/shop_connected_site_enrollment_store_test.dart"
ENROLLMENT_STORE_TEST_SHA="738ef3439cc3dab250d1e78649b5d0ad65d2c90c21337242291be1950a13ef6a"
CART_HEIGHT_TEST=APP/"test/cart_panel_constrained_height_test.dart"
CART_HEIGHT_TEST_SHA="d4266dbb27df67650d87fba02d18ee11729df27f64fdd0e6cdbbbce388b68244"
SHOP_TODAY=APP/"lib/shop_today_screen.dart"
SHOP_TODAY_SHA="ef2439f1a3aeb2ebde9dbd24c3613dc2935756b0411943768b283c159304796a"
MAIN=APP/"lib/main.dart"
MAIN_SHA="a9ec2e795ee8643ebf4c1fe94a5ec9e4b66357b3bbd3a6ec04fffcd50023115d"
PRINTER_SERVICES=APP/"lib/printer_services.dart"
PRINTER_SERVICES_SHA="19186d4ec8c88a9b05a01f92a35fa3ff06685221f5c8c6108700618a2b6c1bdb"
RECENT_SALES=APP/"lib/recent_sales_screen.dart"
RECENT_SALES_SHA="ab0b2ac93f6334d380eed0f242898242d873f4171f12fe1d06c8fec6fae3d632"
CATALOG_SEARCH=APP/"lib/shop_catalog_search.dart"
CATALOG_SEARCH_SHA="90a2d179ebb579c5ed57d64989a24b46077409c734aba5ba2d079aefa236f78d"
STOCK_SCREEN=APP/"lib/stock_screen.dart"
STOCK_SCREEN_SHA="2a2498cd463ddf3f2f85d92cdd94026912e767dcb27e12326e7268e580586c53"
CATALOG_SEARCH_TEST=APP/"test/shop_catalog_search_test.dart"
CATALOG_SEARCH_TEST_SHA="89a4c8279337df8f25779a1eb5e233f44282596da5642508dc18df2e8f4e45ce"
SHOP_TODAY_CASH_SHIFT_TEST=APP/"test/shop_today_cash_shift_test.dart"
SHOP_TODAY_CASH_SHIFT_TEST_SHA="b2d4773881698efd8c0f0aeb23336613b7b41e9ad717f569237b8250c63e7837"
SHOP_DATABASE=APP/"lib/shop_database.dart"
SHOP_DATABASE_SHA="6244ae6732f42f51d797315b2fb0e9d015081683217f634936bd3865588c020f"
WORKFLOW=Path(".github/workflows/shop-first-sale-integration.yml")
WORKFLOW_SHA="44e5578ba445b7065186b1246d8e42fb4b21d23872ea2092e58c0d1aa006252f"
NATIVE_WORKFLOW=Path(".github/workflows/shop-native-ci.yml")
NATIVE_WORKFLOW_SHA="a3e14f285caf6fc766af82464e91ad04a28389b46f8240a57c83f6bff8bca714"
ANDROID_QA_RETRY_HELPER=Path("tools/retry_shop_android_qa_build.py")
ANDROID_QA_RETRY_HELPER_SHA="7129b8a7441c86804dfca21eb5fda494011f688c6d2dd07c55cfd1b7806bc77b"
BUILD_IDENTITY_GENERATOR=Path("tools/generate_shop_build_identity.mjs")
BUILD_IDENTITY_GENERATOR_SHA="64d48808d22315b758adb8aa9280779de89f612fb12a8eac98dc06f1d933ed80"
CURRENT_STATUS=Path("CURRENT.md")
CURRENT_STATUS_SHA="158307549fccd4fb0d6849ac9616baa17b243e59d0f81260a0a5616f34c5049c"
CAFE_SOURCE_BINDINGS={
    "mobile/shop_pos/lib/shop_cafe_order_screen.dart":
        "4c47f608a04f3b5afa34226b2698fcb78636005c05812c1a96b1b136fd71bd41",
    "mobile/shop_pos/lib/shop_cafe_order_store.dart":
        "62ca99652f22ea24be96211a8c4ede2afa6b4b29d7f940c8a353808e6f17c206",
    "mobile/shop_pos/test/shop_cafe_order_screen_test.dart":
        "4ce2211d7dce84594e294fa6bc31486a8592f7b5991b09bde9b48c568d954297",
    "mobile/shop_pos/test/shop_cafe_order_store_test.dart":
        "61db11e46ed48e5581315db25fe6834303e6db7a69ee82467e2f6ccfb63293b8",
    "mobile/shop_pos/test/visual_capture_test.dart":
        "9eb2f3f6e3bd4571b7965ffc13ef1a02a75077f41266cfc5b8e8bdd80a4ec1e8",
}
IMAGE="system-images;android-35;default;x86_64"
TABLET_DEVICE_ID="medium_tablet"
TABLET_DEVICE_NAME="Medium Tablet"
TABLET_DEVICE_OEM="Generic"
IMAGE_REVISION="2"
IMAGE_ABI="x86_64"
IMAGE_API_LEVEL="35"
IMAGE_EXTENSION_LEVEL="13"
IMAGE_LICENSE="android-sdk-license"
IMAGE_ARCHIVE="x86_64-35_r02.zip"
IMAGE_ARCHIVE_SIZE=782404023
IMAGE_ARCHIVE_SHA1="2d857d170c0d1b827149565da34b3383e5306f7f"
IMAGE_MANIFEST_URL="https://dl.google.com/android/repository/sys-img/android/sys-img2-4.xml"
IMAGE_MANIFEST_SIZE=192970
IMAGE_MANIFEST_SHA256="be0f15cea31e28c50862e718d8b288087a5b82d92022ef0e04b6451471f66243"
IMAGE_ARCHIVE_URL="https://dl.google.com/android/repository/sys-img/android/x86_64-35_r02.zip"
IMAGE_ARCHIVE_SHA256="6dd7de33e63ef105cf2fabea6badda1dbe7665c96d8908e5f6e1407e63ff4556"
IMAGE_EXPANDED_BYTES=1777735194
IMAGE_SHA256="8d7b29ad96c15adb663a5a8ced7f3ea40552019626f6a4420c54dc061f569970"
IMAGE_FILES = {
    "x86_64/NOTICE.txt": (5269365, "419fee21ab241b843823ff203d47485b72e2bbe65a1bc45049755918036b232d"),
    "x86_64/VerifiedBootParams.textproto": (356, "23273bc0eb2cf7b9f0792a14e9c6e9dcdf8a0111c0cab4c64c9b20633fec6cb6"),
    "x86_64/advancedFeatures.ini": (758, "b293a499caf9a3a2b0ba8e95fbc3d9113c8d3c33da27af59c6284e5f81119e5e"),
    "x86_64/build.prop": (4757, "ca6377120f658498f4e230829dfc862ece90dd6fd26ce608cc2d5e63830e16c8"),
    "x86_64/encryptionkey.img": (18874368, "522bd0b6a2c92e37de465059bb9487bb9597a9aae032b469a8ebe0b38146d8c3"),
    "x86_64/kernel-ranchu": (19137536, "a204606cf2f458540c5437e9ba804b5012acf0a2916d00f099a03e1e553e697e"),
    "x86_64/kernel_cmdline.txt": (32, "ec34f1f155caa37116a3396e454beefab1eed40b66d95027450a1e4dbb95b2ff"),
    "x86_64/ramdisk.img": (2141835, "60eb16b9c894514f3792c5bef9f58ea478bd1356f6e0fdb8045dca01ab903a30"),
    "x86_64/source.properties": (320, "98d57aac1a56bdff21e948a44332774d7f2127dc28fa413a85ad96bfb81cb7cb"),
    "x86_64/system.img": (1622147072, "8d7b29ad96c15adb663a5a8ced7f3ea40552019626f6a4420c54dc061f569970"),
    "x86_64/vendor.img": (110100480, "07a890bca988a65cd651edf340f1498d8ee3c2d0fe91659bc81425bcdd284750"),
    "x86_64/data/empty_data_disk": (107, "e4dc7c33a83013f3d9eb9b5a5693c912e83a9c7f978933b5c7600039dbfde903"),
    "x86_64/data/local.prop": (46, "49b05d093a46d35d85df01fb99133f077fcc725cc49efe1a1bedae884d24e20b"),
    "x86_64/data/misc/apns/apns-conf.xml": (6575, "c35b899f2b6296aee4a9742302651cce9eb64622669d4d8fe8d276ca11060eb6"),
    "x86_64/data/misc/emulator/version.txt": (112, "2f4ecb211f6b497d6011a75390fb0469ceaec4b816c10209198e43bafa57c695"),
    "x86_64/data/misc/emulator/config/radioconfig.xml": (1433, "534a81b662ad62fc70ec0ea22715670524a05a066afc9fdac8e7c0f5a7789cd7"),
    "x86_64/data/misc/modem_simulator/iccprofile_for_carrierapitests.xml": (16537, "dc4b5f5344f084fc44f89250bbcf2b12e452eb98c104e4ef3ec115366eb6ce32"),
    "x86_64/data/misc/modem_simulator/iccprofile_for_sim0.xml": (14647, "a2744726a306b18d7547251026201aa5c6a9e120aa1555992eeb8b0a3b4aa6d9"),
    "x86_64/data/misc/modem_simulator/iccprofile_for_sim_tel_alaska.xml": (14474, "462cc26ddaa9d6c470a2d9415771c80e323b526b1863f099accb298955b14db3"),
    "x86_64/data/misc/modem_simulator/etc/modem_simulator/files/numeric_operator.xml": (297, "c2557e604beea20b67642cdbb14ae7b792f804e4476b3f6cf47035690234f436"),
    "x86_64/data/misc/pixel_fold/display_settings.xml": (303, "2adca8f98a2c8ee0f780e10ca16587ac92641df5e93ab4437c3c47ad41b0041d"),
    "x86_64/data/misc/pixel_fold/extra_feature.xml": (829, "ba27b7a61457027e2a77917f8b07d716d3e918097901a14833749252b15aa38f"),
    "x86_64/data/misc/pixel_fold/devicestate/device_state_configuration.xml": (1644, "8bebf4943ed3fc50973ac428ab8c8c0d71700af81419f44fc95a59f52f873838"),
    "x86_64/data/misc/pixel_fold/displayconfig/display_layout_configuration.xml": (1311, "a64e2eca65bc2f9196215fb72a88c9035a584319f8b3da3606fff161be642be8"),
}
REPORT_PREFIX="SUPERMEGA_FIRST_SALE_REPORT:"
OUTPUT_LIMIT=8*1024*1024
FLUTTER_BUILD_QA_APK_SECONDS=360
FLUTTER_BUILD_RATE_LIMIT_BACKOFF_SECONDS=30
REPORT_KEYS={
 "scenario","locale","productSeeded","explicitTestTapCalls","textEntryCalls",
 "appMainToSaleCompletionMilliseconds","appMainToFinalDatabaseAssertionsMilliseconds",
 "appMainToSavedReceiptAssertionsMilliseconds","savedReceiptUiBoundToPersistedSale",
 "newConnectionSameOsProcess","osProcessRestartProven","restartCheckpointSha256",
 "merchantAcceptance","promotionEligible",
 "tabletEvidence"
}
RESTART_DRIVER_REPORT_KEYS={
 "scenario","locale","restartCheckpointSha256",
 "restartAssertionsCompleted","osProcessRestartProven",
 "merchantAcceptance","promotionEligible",
}
RUNNER_SOURCE_PATH="tools/run_shop_first_sale_integration.py"
SOURCE_ADMISSION_MAX_CHANGED_PATHS=256
TOOLS_IMPORTABLE_BINARY_SUFFIXES=(".pyc",".pyo",".so",".pyd")
SOURCE_ADMISSION_DENIED_PATHS={
    ".gitattributes",".gitmodules",WORKFLOW.as_posix(),
    NATIVE_WORKFLOW.as_posix(),ANDROID_QA_RETRY_HELPER.as_posix(),
    BUILD_IDENTITY_GENERATOR.as_posix(),CURRENT_STATUS.as_posix(),
}
ACCEPTANCE_LOCALE_ORDER=("en","my")
DIAGNOSTIC_LOCALE_ORDER=("my","en")
FIRST_SALE_STAGES=(
    "portrait_ready", "setup_start_tapped", "setup_confirm_tapped",
    "sell_tapped", "product_add_tapped", "product_save_tapped",
    "catalog_visible", "product_persisted", "product_selected",
    "portrait_basket_verified",
)
FIRST_SALE_STAGE_PREFIX=b"SUPERMEGA_FIRST_SALE_STAGE_V1:"
CASH_PATH_OBSERVATION_PREFIX=b"SUPERMEGA_CASH_PATH_OBSERVATION_V1:"
CASH_PATH_OBSERVATION_ORDER=(
    "imeBeforeEntry","dialogBeforeEntry","imeAfterEntry","dialogAfterEntry",
    "settle","imeAfterSettle","dialogAfterSettle","businessEffect",
)
CASH_PATH_OBSERVATION_KEYS=frozenset(CASH_PATH_OBSERVATION_ORDER)
BUSINESS_RESULT={
    "basis":"pinned_integration_assertions",
    "saleCount":1,"receiptCount":1,"paymentMethod":"cash",
    "totalMmk":2500,"cashTenderedMmk":2500,"cashChangeMmk":0,
    "stockBefore":3,"stockAfter":2,"stockMovementCount":2,"outboxCount":2,
    "stockQuantityDelta":-1,"savedReceiptUiBoundToPersistedSale":True,
    "newConnectionSameOsProcess":True,"osProcessRestartProven":True,
}
SHOP_QA_PACKAGE="dev.supermega.supermega_shop.qa"
SHOP_QA_COMPONENT=(SHOP_QA_PACKAGE+
                   "/dev.supermega.supermega_shop.MainActivity")
RESTART_MARKER_PREFIX=b"SUPERMEGA_FIRST_SALE_RESTART_V1:"
RESTART_STAGE_PREFIX=b"SUPERMEGA_FIRST_SALE_RESTART_STAGE_V1:"
RESTART_STAGES=(
    "target_main_entered","test_entry","checkpoint_found",
    "database_verified","app_started",
    "sell_tapped","sales_opened","receipt_opened","receipt_checked",
    "database_rechecked","complete",
)
RESTART_MARKER_SCHEMA="supermega.shop.first-sale-os-restart.v1"
RESTART_MARKER_KEYS=frozenset((
    "schema","locale","checkpointSha256","processChanged","saleCount",
    "receiptCount","stockMovementCount","outboxCount","stockAfter",
    "savedReceiptUiBoundToPersistedSale"))
RESTART_LOGCAT_LIMIT=64*1024
RESTART_VM_SERVICE_LINE=re.compile(
    rb"^The Dart VM service is listening on http://127\.0\.0\.1:([1-9][0-9]{0,4})/([A-Za-z0-9_-]{8,128}={0,2})/$")
# The generated integrationDriver keeps its own six-minute test timeout. Once
# the trusted app marker is observed, give that driver time to report plus a
# bounded cleanup/reporting grace; this does not extend the driver's test budget.
FLUTTER_DRIVE_POST_MARKER_REPORT_SECONDS=6*60+30
EMU_URL="https://dl.google.com/android/repository/emulator-linux_x64-16970787.zip"
EMU_SIZE=350068887
EMU_SHA="a4405349d8a9c52136ab7861e5331dc40e85574bd91cb8889a298a2ff4c52e26"
EMU_VERSION="37.3.10"
EMU_BUILD_ID="16970787"
EMU_METADATA_PATH="source.properties"
EMU_METADATA_SIZE=103
EMU_METADATA_LIMIT=4096
EMU_METADATA_SHA256="399a3ad857aa3ba1d2983745f82d6c438221481c220c3bba0aec577adb313a03"
EMU_METADATA_FIELDS={
    "Pkg.UserSrc":"false",
    "Pkg.Revision":"37.3.10",
    "Pkg.Path":"emulator",
    "Pkg.Desc":"Android Emulator",
    "Pkg.BuildId":"16970787",
}
EMU_SOURCE_PROPERTIES=(
    b"Pkg.UserSrc=false\n"
    b"Pkg.Revision=37.3.10\n"
    b"Pkg.Path=emulator\n"
    b"Pkg.Desc=Android Emulator\n"
    b"Pkg.BuildId=16970787"
)
PULSE="1:16.1+dfsg1-2ubuntu10.1"
PULSE_QUERY_FORMAT="-f="+"$"+"{db:Status-Abbrev}\t"+"$"+"{Version}"
RUN_PROGRESS={"currentLocale":None,"phase":"not_started","attemptedLocales":[],"completedLocales":[],"completedLocaleEvidence":[],"cleanupProven":True,"cleanupFailureStages":[]}
KVM_ACL_CLOSE_STATES=frozenset((
    "already_original","unexpected_acl","device_changed","acl_read_failed",
    "reconcile_command_failed","reconcile_identity_changed",
    "reconcile_acl_read_failed","reconcile_mismatch","restored_original",
    "own_revoke_command_failed","own_revoke_identity_changed",
    "own_revoke_acl_read_failed","own_revoke_mismatch",
    "own_revoked_acl_unresolved","mutation_uncertain",
))
KVM_ACL_TRANSITION_STAGES=frozenset((
    "open_original","open_granted","pre_locale","regrant","post_locale","close",
))
KVM_ACL_TRANSITION_STATES=frozenset(("original","granted","unexpected"))
KVM_ACL_DIFFERENCES=frozenset((
    "exact","format_only_original","format_only_granted",
    "owner_identity_changed","group_identity_changed","flags_changed",
    "owner_permissions_changed","group_permissions_changed","mask_changed",
    "named_entry_changed","own_grant_removed",
    "own_grant_permissions_changed","other_named_entry_added",
    "other_named_entry_removed","other_named_entry_permissions_changed",
    "other_permissions_changed","multiple_changed",
    "unclassified",
))
KVM_ACL_TRANSITION_LIMIT=12
KVM_ACL_PHASES=(
    "before_launch","after_boot_device_admission","after_flutter",
    "before_owned_teardown","after_owned_teardown",
)
KVM_ACL_PHASE_CATEGORIES=frozenset((
    "original","granted","unexpected","device_changed","acl_read_failed",
))
KVM_ACL_PHASE_OBSERVATION_LIMIT=10
CANCEL_PENDING=False

OWNED_CLEANUP_STAGES=frozenset((
    "child_process_group_stop","emulator_process_group_stop",
    "adb_server_stop","adb_server_port_still_open","adb_server_port_check",
    "vm_service_forward_remove",
    "emulator_fixed_port_check",
    "emulator_stderr_collector_stop",
    "kvm_acl_close","build_identity_restore","task_directory_retained",
    "task_directory_handle_close","task_parent_handle_close",
    "checkout_clean_check","unknown_cleanup",
))
PRIMARY_FAILURE_CODES=frozenset((
    "child_failed","child_timeout","child_output_limit","runner_cancelled",
))
ADB_SERVER_PORT_BASE=15000
ADB_SERVER_PORT_RUN_SLOTS=5000
# Setup deliberately aliases English: English's bind refuses an unexpected ADB
# listener started during setup. Burmese gets a distinct post-English port.
ADB_SERVER_PORT_CONTEXT_OFFSETS={"setup":0,"en":0,"my":1}
EMULATOR_FIXED_PORTS=(("console",5554),("transport",5555))
EMULATOR_FIXED_PORT_STATES=frozenset((
    "available","cooldown_without_listener","occupied","uninspectable"))
# The next locale needs both emulator ports bindable; listener-free TCP cooldown
# can outlast the former 10-second wait. Keep the wait bounded and fail closed.
EMULATOR_FIXED_PORT_RELEASE_SECONDS=75
EMULATOR_FIXED_PORT_RELEASE_POLL_SECONDS=.1
PROC_NET_TCP_LIMIT=1024*1024
LOCALE_ACCELERATION_STATES=frozenset((
    "ready","missing","wrong_kind","access_denied","uninspectable"))
# The pinned emulator is 37.3.10; indirect SwiftShader was deprecated in 36.4.9.
# Keep this exact software backend fail-closed rather than selecting host/auto.
EMULATOR_GPU_ARGS=("-gpu","swiftshader")
EMULATOR_STDERR_CAPTURE_LIMIT=64*1024
EMULATOR_STDERR_JOIN_SECONDS=5
EMULATOR_STDERR_MARKERS=(
    ("socket_bind_conflict",(
        b"address already in use",b"cannot bind to port",b"could not bind to port",
    )),
    ("avd_lock_conflict",(
        b"another emulator instance is running",
        b"running multiple emulators with the same avd",
        b"avd is already running",
    )),
    ("acceleration_unavailable",(
        b"kvm acceleration is not available",b"does not have permission to use kvm",
        b"/dev/kvm: permission denied",
        b"emulation currently requires hardware acceleration",
    )),
    ("disk_exhausted",(b"no space left on device",)),
    ("system_image_unavailable",(
        b"cannot find avd system path",b"unknown avd name",b"broken avd system path",
    )),
    ("userdata_initialization_failed",(
        b"failed to create userdata",b"could not create userdata",
    )),
    ("graphics_initialization_failed",(
        b"failed to initialize vulkan",b"could not initialize egl display",
        b"swiftshader initialization failed",
    )),
)
EMULATOR_STDERR_SIGNAL_ORDER=tuple(label for label,_markers in EMULATOR_STDERR_MARKERS)
EMULATOR_STDERR_MAX_MARKER=max(
    len(marker) for _label,markers in EMULATOR_STDERR_MARKERS for marker in markers)

class EmulatorStderrCollector:
    """Drain one owned emulator's merged output and retain fixed hints only."""
    def __init__(self,stream):
        need(callable(getattr(stream,"read",None)) and
             callable(getattr(stream,"close",None)),
             "emulator_stderr_stream_invalid")
        self.stream=stream
        self.thread=None
        self.started=False
        self.done=False
        self.error=False
        self.observed=False
        self.truncated=False
        self.total=0
        self.tail=b""
        self.signals=set()

    def _consume(self,chunk):
        if type(chunk) is not bytes or not chunk:
            if chunk not in (b"",): self.error=True
            return
        self.observed=True
        self.total=min(EMULATOR_STDERR_CAPTURE_LIMIT+1,self.total+len(chunk))
        if self.total>EMULATOR_STDERR_CAPTURE_LIMIT: self.truncated=True
        combined=(self.tail+chunk).lower()
        for label,markers in EMULATOR_STDERR_MARKERS:
            if any(marker in combined for marker in markers): self.signals.add(label)
        self.tail=combined[-(EMULATOR_STDERR_MAX_MARKER-1):]

    def _drain(self):
        try:
            while True:
                chunk=self.stream.read(65536)
                if chunk==b"": break
                self._consume(chunk)
                if self.error: break
        except BaseException:
            self.error=True
        finally:
            self.tail=b""
            self.done=True

    def start(self):
        if self.started or self.thread is not None: return False
        try:
            self.thread=threading.Thread(
                target=self._drain,name="shop-emulator-stderr",daemon=True)
            self.thread.start()
        except BaseException as error:
            if self.thread is not None and self.thread.is_alive(): self.started=True
            if is_runner_cancellation(error): raise
            self.error=True
            return False
        self.started=True
        return True

    def finish(self,timeout=EMULATOR_STDERR_JOIN_SECONDS):
        if (not self.started or self.thread is None or
            type(timeout) not in (int,float) or not math.isfinite(timeout) or
            timeout<=0 or timeout>EMULATOR_STDERR_JOIN_SECONDS):
            return False,None
        self.thread.join(timeout)
        if self.thread.is_alive() or not self.done or self.error:
            return False,None
        state=("truncated" if self.truncated else
               "complete" if self.observed else "empty")
        signals=[label for label in EMULATOR_STDERR_SIGNAL_ORDER if label in self.signals]
        return True,{
            "schema":"supermega.emulator_exit_diagnostic.v2",
            "captureScope":"stdout_stderr",
            "captureState":state,
            "signals":signals or (["empty"] if state=="empty" else ["unclassified"]),
            "rawOutputIncluded":False,
        }

    def close_finished_stream(self):
        if self.thread is None or self.thread.is_alive() or not self.done: return False
        try:
            if not getattr(self.stream,"closed",False): self.stream.close()
        except BaseException as error:
            if is_runner_cancellation(error): raise
            return False
        return True

def record_cleanup_failure(stage, *, process_uncertain=False):
    if type(stage) is not str or stage not in OWNED_CLEANUP_STAGES:
        stage="unknown_cleanup"
    stages=RUN_PROGRESS.get("cleanupFailureStages")
    if type(stages) is not list:
        stages=[]
        RUN_PROGRESS["cleanupFailureStages"]=stages
    if stage not in stages: stages.append(stage)
    RUN_PROGRESS["cleanupProven"]=False
    if process_uncertain:
        RUN_PROGRESS["ownedChildCleanupUncertain"]=True

def record_kvm_acl_close_state(value):
    need(type(value) is str and value in KVM_ACL_CLOSE_STATES,
         "kvm_acl_close_state_invalid")
    RUN_PROGRESS["kvmAclCloseState"]=value

def record_kvm_acl_phase_observation(locale,phase,category,difference):
    need(locale in ACCEPTANCE_LOCALE_ORDER and phase in KVM_ACL_PHASES and
         category in KVM_ACL_PHASE_CATEGORIES and
         difference in KVM_ACL_DIFFERENCES,
         "kvm_acl_phase_observation_invalid")
    observations=RUN_PROGRESS.get("kvmAclPhaseObservations")
    if observations is None:
        observations=[]; RUN_PROGRESS["kvmAclPhaseObservations"]=observations
    need(type(observations) is list and
         len(observations)<KVM_ACL_PHASE_OBSERVATION_LIMIT,
         "kvm_acl_phase_observation_limit")
    phase_index=KVM_ACL_PHASES.index(phase)
    locale_observations=[
        item for item in observations
        if type(item) is dict and item.get("locale")==locale
    ]
    if locale_observations:
        prior_phase=locale_observations[-1].get("phase")
        need(prior_phase in KVM_ACL_PHASES and
             phase_index>KVM_ACL_PHASES.index(prior_phase),
             "kvm_acl_phase_order_invalid")
    observations.append({
        "locale":locale,"phase":phase,"category":category,
        "difference":difference,"rawDetailIncluded":False,
    })

def validate_kvm_acl_phase_observations(locale,require_complete):
    need(locale in ACCEPTANCE_LOCALE_ORDER and type(require_complete) is bool,
         "kvm_acl_phase_observation_invalid")
    observations=RUN_PROGRESS.get("kvmAclPhaseObservations",[])
    need(type(observations) is list,"kvm_acl_phase_observation_invalid")
    phases=tuple(
        item.get("phase") for item in observations
        if type(item) is dict and item.get("locale")==locale
    )
    need(not require_complete or phases==KVM_ACL_PHASES,
         "kvm_acl_phase_sequence_incomplete")
    return phases

def record_kvm_acl_transition(stage,locale,state,difference):
    need(type(stage) is str and stage in KVM_ACL_TRANSITION_STAGES and
         (locale is None or locale in ACCEPTANCE_LOCALE_ORDER) and
         state in KVM_ACL_TRANSITION_STATES and
         difference in KVM_ACL_DIFFERENCES,"kvm_acl_transition_invalid")
    observations=RUN_PROGRESS.get("kvmAclTransitions")
    if observations is None:
        observations=[]; RUN_PROGRESS["kvmAclTransitions"]=observations
    need(type(observations) is list and len(observations)<KVM_ACL_TRANSITION_LIMIT,
         "kvm_acl_transition_limit")
    observations.append({"stage":stage,"locale":locale,"state":state,
                         "difference":difference,"rawDetailIncluded":False})

def adb_server_port(run_id,locale):
    need(type(run_id) is str and
         re.fullmatch(r"[1-9][0-9]{0,19}",run_id) is not None,
         "adb_server_run_id_invalid")
    need(type(locale) is str and locale in ADB_SERVER_PORT_CONTEXT_OFFSETS,
         "adb_server_locale_invalid")
    port=(ADB_SERVER_PORT_BASE+
          (int(run_id)%ADB_SERVER_PORT_RUN_SLOTS)*2+
          ADB_SERVER_PORT_CONTEXT_OFFSETS[locale])
    need(ADB_SERVER_PORT_BASE<=port<25000,"adb_server_port_invalid")
    return port

def run_adb_server_port_mapping_tests():
    cases=0
    run_id="46356988856"
    observed={locale:adb_server_port(run_id,locale)
              for locale in ADB_SERVER_PORT_CONTEXT_OFFSETS}
    need(observed=={"setup":22712,"en":22712,"my":22713} and
         observed["setup"]==observed["en"] and
         observed["en"]!=observed["my"],
         "offline_adb_server_locale_port_mapping")
    cases+=1
    repeated={locale:adb_server_port(run_id,locale)
              for locale in ADB_SERVER_PORT_CONTEXT_OFFSETS}
    adjacent={locale:adb_server_port("46356988857",locale)
              for locale in ADB_SERVER_PORT_CONTEXT_OFFSETS}
    need(repeated==observed and set(observed.values()).isdisjoint(adjacent.values()),
         "offline_adb_server_port_mapping_determinism")
    cases+=1
    for invalid in (None,"","0","01","-1","1x","1"*21):
        try: adb_server_port(invalid,"en")
        except Refuse as error:
            need(str(error)=="adb_server_run_id_invalid",
                 "offline_adb_server_run_id_error")
        else: need(False,"offline_adb_server_run_id_accepted")
    cases+=1
    for invalid in (None,"","EN","mm","setup "):
        try: adb_server_port(run_id,invalid)
        except Refuse as error:
            need(str(error)=="adb_server_locale_invalid",
                 "offline_adb_server_locale_error")
        else: need(False,"offline_adb_server_locale_accepted")
    cases+=1
    need(adb_server_port("4999","en")==24998 and
         adb_server_port("4999","my")==24999 and
         adb_server_port("5000","setup")==ADB_SERVER_PORT_BASE,
         "offline_adb_server_port_bounds")
    cases+=1
    return cases

def adb_server_port_closed(port):
    try:
        connection=socket.create_connection(("127.0.0.1",port),timeout=.5)
    except ConnectionRefusedError:
        return True
    except BaseException:
        record_cleanup_failure("adb_server_port_check")
        return False
    try:
        connection.close()
    except BaseException:
        record_cleanup_failure("adb_server_port_check")
        return False
    record_cleanup_failure("adb_server_port_still_open")
    return False

def run_adb_server_port_check_tests():
    saved_connect=socket.create_connection
    saved_progress=dict(RUN_PROGRESS)
    saved_progress["cleanupFailureStages"]=list(
        RUN_PROGRESS.get("cleanupFailureStages",[]))
    cases=0
    class FakeSocket:
        def __init__(self): self.closed=False
        def close(self): self.closed=True
    try:
        fixtures=(
            (ConnectionRefusedError("private-refused"),True,[]),
            (TimeoutError("private-timeout"),False,["adb_server_port_check"]),
            (PermissionError("private-permission"),False,["adb_server_port_check"]),
            (OSError(errno.EHOSTUNREACH,"private-host"),False,["adb_server_port_check"]),
            (ConnectionResetError("private-reset"),False,["adb_server_port_check"]),
            (KeyboardInterrupt("private-interrupt"),False,["adb_server_port_check"]),
        )
        for failure,expected_closed,expected_stages in fixtures:
            RUN_PROGRESS.clear()
            RUN_PROGRESS.update({"cleanupProven":True,"cleanupFailureStages":[]})
            observed=[]
            def fail_connect(address,timeout):
                observed.append((address,timeout))
                raise failure
            socket.create_connection=fail_connect
            closed=adb_server_port_closed(15000)
            need(closed is expected_closed and
                 observed==[(("127.0.0.1",15000),.5)] and
                 RUN_PROGRESS["cleanupFailureStages"]==expected_stages and
                 RUN_PROGRESS["cleanupProven"] is expected_closed and
                 "private-" not in json.dumps(RUN_PROGRESS),
                 "offline_adb_server_port_error_classification")
            cases+=1
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update({"cleanupProven":True,"cleanupFailureStages":[]})
        observed=[]
        fake_socket=FakeSocket()
        def open_connect(address,timeout):
            observed.append((address,timeout))
            return fake_socket
        socket.create_connection=open_connect
        closed=adb_server_port_closed(15000)
        need(closed is False and fake_socket.closed and
             observed==[(("127.0.0.1",15000),.5)] and
             RUN_PROGRESS["cleanupFailureStages"]==["adb_server_port_still_open"] and
             RUN_PROGRESS["cleanupProven"] is False,
             "offline_adb_server_port_open_classification")
        cases+=1
    finally:
        socket.create_connection=saved_connect
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update(saved_progress)
    return cases

def parse_proc_net_tcp_port_states(raw):
    """Return bounded TCP state codes grouped by local port."""
    need(type(raw) is bytes and 0<len(raw)<=PROC_NET_TCP_LIMIT,
         "proc_net_tcp_invalid")
    try: lines=raw.decode("ascii","strict").splitlines()
    except UnicodeError: raise Refuse("proc_net_tcp_invalid") from None
    need(lines and "local_address" in lines[0].split() and
         "st" in lines[0].split(),"proc_net_tcp_invalid")
    port_states={}
    for line in lines[1:]:
        if not line.strip(): continue
        fields=line.split()
        local=fields[1].split(":",1) if len(fields)>=2 else []
        need(len(fields)>=4 and len(local)==2 and
             re.fullmatch(r"[0-9]+:",fields[0]) is not None and
             re.fullmatch(r"(?:[0-9A-Fa-f]{8}|[0-9A-Fa-f]{32})",
                          local[0]) is not None and
             re.fullmatch(r"[0-9A-Fa-f]{4}",local[1]) is not None and
             re.fullmatch(r"[0-9A-Fa-f]{2}",fields[3]) is not None,
             "proc_net_tcp_invalid")
        port=int(local[1],16)
        need(0<=port<=65535,"proc_net_tcp_invalid")
        port_states.setdefault(port,set()).add(fields[3].upper())
    return port_states

def fixed_port_state_from_tcp_states(states):
    need(type(states) is set and
         all(type(state) is str and re.fullmatch(r"[0-9A-F]{2}",state)
             is not None for state in states),
         "proc_net_tcp_state_set_invalid")
    if states=={"06"}: return "cooldown_without_listener" # TIME_WAIT only.
    if not states: return "uninspectable"
    # LISTEN, any active/closing state, an unknown state, or a mixed state set
    # remains a collision. Do not prove release from absence of LISTEN alone.
    return "occupied"

def fixed_port_collision_state(port):
    """Distinguish a live listener from non-listening TCP cooldown state."""
    if type(port) is not int or not 1<=port<=65535: return "uninspectable"
    states=set()
    try:
        for path in ("/proc/net/tcp","/proc/net/tcp6"):
            with open(path,"rb") as stream:
                raw=stream.read(PROC_NET_TCP_LIMIT+1)
            states.update(parse_proc_net_tcp_port_states(raw).get(port,set()))
    except (OSError,Refuse):
        return "uninspectable"
    return fixed_port_state_from_tcp_states(states)

def emulator_fixed_port_observation():
    states={}; sockets=[]; close_failed=False
    for label,port in EMULATOR_FIXED_PORTS:
        state="uninspectable"; probe=None
        try:
            probe=socket.socket(socket.AF_INET,socket.SOCK_STREAM)
            sockets.append(probe)
            probe.bind(("127.0.0.1",port))
            state="available"
        except OSError as error:
            state=(fixed_port_collision_state(port)
                   if error.errno==errno.EADDRINUSE else "uninspectable")
        except BaseException:
            state="uninspectable"
        states[label]=state
    for probe in reversed(sockets):
        try: probe.close()
        except BaseException: close_failed=True
    if close_failed:
        states={label:"uninspectable" for label,_port in EMULATOR_FIXED_PORTS}
    return {**states,"rawDetailIncluded":False}

def emulator_fixed_ports_available(observation):
    expected={label for label,_port in EMULATOR_FIXED_PORTS}
    return (type(observation) is dict and
            set(observation)==expected|{"rawDetailIncluded"} and
            observation.get("rawDetailIncluded") is False and
            all(type(observation.get(label)) is str and
                observation[label] in EMULATOR_FIXED_PORT_STATES
                for label in expected) and
            all(observation[label]=="available" for label in expected))

def emulator_fixed_ports_released(observation):
    expected={label for label,_port in EMULATOR_FIXED_PORTS}
    return (type(observation) is dict and
            set(observation)==expected|{"rawDetailIncluded"} and
            observation.get("rawDetailIncluded") is False and
            all(observation.get(label) in
                ("available","cooldown_without_listener") for label in expected))

def emulator_fixed_port_observation_sequence(locale_order):
    try: locale_order=tuple(locale_order)
    except TypeError: raise Refuse("locale_order_invalid") from None
    need(locale_order in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER),
         "locale_order_invalid")
    return tuple((locale,phase) for locale in locale_order
                 for phase in ("before_launch","after_teardown"))

def _validate_emulator_fixed_port_observation_position(
        locale,phase,locale_order):
    need(locale in ("en","my") and phase in ("before_launch","after_teardown"),
         "emulator_fixed_port_context_invalid")
    expected=emulator_fixed_port_observation_sequence(locale_order)
    observations=RUN_PROGRESS.get("emulatorFixedPorts")
    if observations is None:
        observations=[]; RUN_PROGRESS["emulatorFixedPorts"]=observations
    need(type(observations) is list,"emulator_fixed_port_observation_limit")
    count=len(observations)
    need(count<len(expected),"emulator_fixed_port_observation_limit")
    need((locale,phase)==expected[count],
         "emulator_fixed_port_observation_order")

def _record_emulator_fixed_port_observation(
        locale,phase,observation,locale_order):
    _validate_emulator_fixed_port_observation_position(
        locale,phase,locale_order)
    observations=RUN_PROGRESS.get("emulatorFixedPorts")
    if observations is None:
        observations=[]; RUN_PROGRESS["emulatorFixedPorts"]=observations
    need(set(observation)=={"console","transport","rawDetailIncluded"} and
         observation["console"] in EMULATOR_FIXED_PORT_STATES and
         observation["transport"] in EMULATOR_FIXED_PORT_STATES and
         observation["rawDetailIncluded"] is False,
         "emulator_fixed_port_observation_invalid")
    observations.append({"locale":locale,"phase":phase,**observation})
    return observation

def record_emulator_fixed_port_observation(
        locale,phase,locale_order=ACCEPTANCE_LOCALE_ORDER):
    _validate_emulator_fixed_port_observation_position(
        locale,phase,locale_order)
    return _record_emulator_fixed_port_observation(
        locale,phase,emulator_fixed_port_observation(),locale_order)

def check_emulator_fixed_ports(
        locale,phase,locale_order=ACCEPTANCE_LOCALE_ORDER):
    observation=record_emulator_fixed_port_observation(
        locale,phase,locale_order)
    available=emulator_fixed_ports_available(observation)
    if phase=="before_launch":
        need(available,"emulator_fixed_ports_unavailable")
    elif not emulator_fixed_ports_released(observation):
        record_cleanup_failure("emulator_fixed_port_check")
    return available if phase=="before_launch" else emulator_fixed_ports_released(observation)

def wait_for_emulator_fixed_ports_release(
        locale,locale_order=ACCEPTANCE_LOCALE_ORDER,
        timeout=EMULATOR_FIXED_PORT_RELEASE_SECONDS):
    """Bound the bind-release race without discovering or signaling an owner."""
    sequence=emulator_fixed_port_observation_sequence(locale_order)
    locale_order=tuple(locale for locale,phase in sequence
                       if phase=="before_launch")
    need(locale in locale_order and type(timeout) in (int,float) and
         math.isfinite(timeout) and 0<timeout<=EMULATOR_FIXED_PORT_RELEASE_SECONDS,
         "emulator_fixed_port_wait_invalid")
    # A listener-free TIME_WAIT state is safe after the final locale, but the
    # next emulator needs both fixed ports to be immediately bindable. Keep
    # waiting for full availability whenever another locale follows.
    require_available=locale!=locale_order[-1]
    _validate_emulator_fixed_port_observation_position(
        locale,"after_teardown",locale_order)
    deadline=time.monotonic()+timeout
    while True:
        observation=emulator_fixed_port_observation()
        ready=(emulator_fixed_ports_available(observation)
               if require_available else
               emulator_fixed_ports_released(observation))
        if ready: break
        remaining=deadline-time.monotonic()
        if remaining<=0: break
        time.sleep(min(EMULATOR_FIXED_PORT_RELEASE_POLL_SECONDS,remaining))
    _record_emulator_fixed_port_observation(
        locale,"after_teardown",observation,locale_order)
    ready=(emulator_fixed_ports_available(observation)
           if require_available else emulator_fixed_ports_released(observation))
    if not ready: record_cleanup_failure("emulator_fixed_port_check")
    return ready

def run_emulator_fixed_port_tests():
    saved_socket=socket.socket
    saved_observation=emulator_fixed_port_observation
    saved_collision_state=fixed_port_collision_state
    saved_monotonic=time.monotonic
    saved_sleep=time.sleep
    saved_progress=json.loads(json.dumps(RUN_PROGRESS))
    cases=0
    class FakeSocket:
        def __init__(self,config,created,events,index):
            self.bind_error=config.get("bindError")
            self.close_error=config.get("closeError")
            self.created=created; self.events=events; self.index=index; self.closed=False
        def bind(self,address):
            need(address in (("127.0.0.1",5554),("127.0.0.1",5555)) and
                 (self.index%2==0 or not self.created[self.index-1].closed),
                 "offline_emulator_fixed_port_hold_invalid")
            self.events.append(("bind",address))
            if self.bind_error is not None: raise self.bind_error
        def close(self):
            self.events.append(("close",None)); self.closed=True
            if self.close_error is not None: raise self.close_error
    def install(configs):
        queue=list(configs); created=[]; events=[]
        collisions=[config.get("collisionState","occupied") for config in configs
                    if type(config) is dict and
                    isinstance(config.get("bindError"),OSError) and
                    config["bindError"].errno==errno.EADDRINUSE]
        def factory(family,kind):
            need(family==socket.AF_INET and kind==socket.SOCK_STREAM and queue,
                 "offline_emulator_fixed_port_socket_invalid")
            config=queue.pop(0)
            if isinstance(config,BaseException): raise config
            probe=FakeSocket(config,created,events,len(created))
            created.append(probe); return probe
        socket.socket=factory
        def collision_fixture(port):
            need(port in (5554,5555) and collisions,
                 "offline_emulator_fixed_port_collision_fixture_invalid")
            return collisions.pop(0)
        globals()["fixed_port_collision_state"]=collision_fixture
        return queue,created,events
    def reset_progress():
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update({"cleanupProven":True,"cleanupFailureStages":[]})
    try:
        proc_header=(b"  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt\n")
        listen_row=(b"   0: 0100007F:15B3 00000000:0000 0A 00000000:00000000 00:00000000 00000000\n")
        wait_row=(b"   1: 0100007F:15B2 0100007F:C001 06 00000000:00000000 03:00000001 00000000\n")
        need(parse_proc_net_tcp_port_states(proc_header+listen_row+wait_row)=={
               5555:{"0A"},5554:{"06"}},
             "offline_proc_net_tcp_state_classification_invalid")
        cases+=1
        for raw in (b"",b"PRIVATE",proc_header+b"malformed\n",
                    b"x"*(PROC_NET_TCP_LIMIT+1)):
            try: parse_proc_net_tcp_port_states(raw)
            except Refuse as error:
                need(str(error)=="proc_net_tcp_invalid",
                     "offline_proc_net_tcp_wrong_reason")
            else: raise Refuse("offline_proc_net_tcp_expected_refusal")
            cases+=1
        for states,expected in (
          (set(),"uninspectable"),
          ({"06"},"cooldown_without_listener"),
          ({"0A"},"occupied"),
          ({"01"},"occupied"),
          ({"08"},"occupied"),
          ({"06","01"},"occupied"),
          ({"FF"},"occupied"),
        ):
            need(fixed_port_state_from_tcp_states(states)==expected,
                 "offline_proc_net_tcp_state_refusal_invalid")
            cases+=1

        queue,created,events=install(({},{}))
        observation=emulator_fixed_port_observation()
        need(not queue and len(created)==2 and all(item.closed for item in created) and
             events[:2]==[("bind",("127.0.0.1",5554)),
                         ("bind",("127.0.0.1",5555))] and
             observation=={"console":"available","transport":"available",
                           "rawDetailIncluded":False} and
             emulator_fixed_ports_available(observation),
             "offline_emulator_fixed_port_available_invalid")
        cases+=1

        queue,_created,_events=install((
            {"bindError":OSError(errno.EADDRINUSE,"PRIVATE_COOLDOWN_DETAIL"),
             "collisionState":"cooldown_without_listener"},{}))
        observation=emulator_fixed_port_observation()
        need(not queue and observation=={
               "console":"cooldown_without_listener","transport":"available",
               "rawDetailIncluded":False} and
             not emulator_fixed_ports_available(observation) and
             emulator_fixed_ports_released(observation) and
             "PRIVATE_COOLDOWN_DETAIL" not in json.dumps(observation),
             "offline_emulator_fixed_port_cooldown_invalid")
        cases+=1

        for index,label in enumerate(("console","transport")):
            configs=[{},{}]
            configs[index]={"bindError":OSError(
                errno.EADDRINUSE,"PRIVATE_FIXED_PORT_DETAIL")}
            queue,_created,_events=install(configs)
            observation=emulator_fixed_port_observation()
            other="transport" if label=="console" else "console"
            need(not queue and observation[label]=="occupied" and
                 observation[other]=="available" and
                 not emulator_fixed_ports_available(observation) and
                 "PRIVATE_FIXED_PORT_DETAIL" not in json.dumps(observation),
                 "offline_emulator_fixed_port_occupied_invalid")
            cases+=1

        queue,_created,_events=install((
            {"bindError":PermissionError(errno.EACCES,"PRIVATE_BIND_DETAIL")},{}))
        observation=emulator_fixed_port_observation()
        need(not queue and observation["console"]=="uninspectable" and
             observation["transport"]=="available" and
             "PRIVATE_BIND_DETAIL" not in json.dumps(observation),
             "offline_emulator_fixed_port_error_redaction_invalid")
        cases+=1

        queue,_created,_events=install((
            {"closeError":OSError(errno.EIO,"PRIVATE_CLOSE_DETAIL")},{}))
        observation=emulator_fixed_port_observation()
        need(not queue and observation=={
              "console":"uninspectable","transport":"uninspectable",
              "rawDetailIncluded":False} and
             "PRIVATE_CLOSE_DETAIL" not in json.dumps(observation),
             "offline_emulator_fixed_port_close_invalid")
        cases+=1

        queue,_created,_events=install((
            OSError(errno.EMFILE,"PRIVATE_SOCKET_DETAIL"),{}))
        observation=emulator_fixed_port_observation()
        need(not queue and observation["console"]=="uninspectable" and
             observation["transport"]=="available" and
             "PRIVATE_SOCKET_DETAIL" not in json.dumps(observation),
             "offline_emulator_fixed_port_create_invalid")
        cases+=1

        reset_progress(); queue,_created,_events=install(({},{}))
        need(check_emulator_fixed_ports("en","before_launch") is True and not queue,
             "offline_emulator_fixed_port_before_available_invalid")
        cases+=1

        reset_progress(); queue,_created,_events=install((
            {"bindError":OSError(errno.EADDRINUSE,"PRIVATE_BEFORE_DETAIL")},{}))
        try: check_emulator_fixed_ports("en","before_launch")
        except Refuse as error:
            need(str(error)=="emulator_fixed_ports_unavailable" and not queue and
                 RUN_PROGRESS["cleanupFailureStages"]==[] and
                 RUN_PROGRESS["emulatorFixedPorts"]==[{
                   "locale":"en","phase":"before_launch","console":"occupied",
                   "transport":"available","rawDetailIncluded":False}] and
                 "PRIVATE_BEFORE_DETAIL" not in json.dumps(RUN_PROGRESS),
                 "offline_emulator_fixed_port_before_refusal_invalid")
        else: raise Refuse("offline_emulator_fixed_port_before_expected_refusal")
        cases+=1

        reset_progress(); queue,_created,_events=install(({}, {},
            {"bindError":OSError(errno.EADDRINUSE,"PRIVATE_AFTER_DETAIL")},{}))
        need(check_emulator_fixed_ports("en","before_launch") is True and
             check_emulator_fixed_ports("en","after_teardown") is False and
             not queue and RUN_PROGRESS["cleanupProven"] is False and
             RUN_PROGRESS["cleanupFailureStages"]==["emulator_fixed_port_check"] and
             len(RUN_PROGRESS["emulatorFixedPorts"])==2 and
             "PRIVATE_AFTER_DETAIL" not in json.dumps(RUN_PROGRESS),
             "offline_emulator_fixed_port_after_refusal_invalid")
        cases+=1

        reset_progress(); queue,_created,_events=install(({}, {}, {}, {}, {}, {}, {}, {}))
        for locale,phase in (("en","before_launch"),("en","after_teardown"),
                             ("my","before_launch"),("my","after_teardown")):
            need(check_emulator_fixed_ports(locale,phase) is True,
                 "offline_emulator_fixed_port_order_control_invalid")
        need(not queue and len(RUN_PROGRESS["emulatorFixedPorts"])==4,
             "offline_emulator_fixed_port_record_count_invalid")
        try: check_emulator_fixed_ports("my","after_teardown")
        except Refuse as error:
            need(str(error)=="emulator_fixed_port_observation_limit",
                 "offline_emulator_fixed_port_limit_wrong_reason")
        else: raise Refuse("offline_emulator_fixed_port_limit_expected_refusal")
        cases+=1

        reset_progress(); queue,_created,_events=install(({}, {}, {}, {}, {}, {}, {}, {}))
        for locale,phase in (("my","before_launch"),("my","after_teardown"),
                             ("en","before_launch"),("en","after_teardown")):
            need(check_emulator_fixed_ports(
                   locale,phase,DIAGNOSTIC_LOCALE_ORDER) is True,
                 "offline_emulator_fixed_port_diagnostic_order_control_invalid")
        need(not queue and
             [(item["locale"],item["phase"])
              for item in RUN_PROGRESS["emulatorFixedPorts"]]==[
                ("my","before_launch"),("my","after_teardown"),
                ("en","before_launch"),("en","after_teardown")],
             "offline_emulator_fixed_port_diagnostic_record_invalid")
        cases+=1

        reset_progress(); queue,_created,_events=install(({},{}))
        try: check_emulator_fixed_ports(
            "en","before_launch",DIAGNOSTIC_LOCALE_ORDER)
        except Refuse as error:
            need(str(error)=="emulator_fixed_port_observation_order" and
                 len(queue)==2 and RUN_PROGRESS["emulatorFixedPorts"]==[],
                 "offline_emulator_fixed_port_diagnostic_wrong_order_invalid")
        else:
            raise Refuse(
                "offline_emulator_fixed_port_diagnostic_wrong_order_expected_refusal")
        cases+=1

        reset_progress(); clock=[100.0]; sleeps=[]
        RUN_PROGRESS["emulatorFixedPorts"]=[{
          "locale":"my","phase":"before_launch",
          "console":"available","transport":"available",
          "rawDetailIncluded":False}]
        observations=[
          {"console":"available","transport":"occupied",
           "rawDetailIncluded":False},
          {"console":"available","transport":"available",
           "rawDetailIncluded":False},
        ]
        def delayed_release_observation():
            need(observations,
                 "offline_emulator_fixed_port_release_probe_overflow")
            return observations.pop(0)
        def advance_clock(seconds):
            need(type(seconds) in (int,float) and
                 0<seconds<=EMULATOR_FIXED_PORT_RELEASE_POLL_SECONDS,
                 "offline_emulator_fixed_port_release_sleep_invalid")
            sleeps.append(seconds); clock[0]+=seconds
        globals()["emulator_fixed_port_observation"]=delayed_release_observation
        time.monotonic=lambda:clock[0]
        time.sleep=advance_clock
        need(wait_for_emulator_fixed_ports_release(
               "my",DIAGNOSTIC_LOCALE_ORDER,timeout=.2) is True and
             not observations and len(sleeps)==1 and
             RUN_PROGRESS["cleanupFailureStages"]==[] and
             RUN_PROGRESS["cleanupProven"] is True and
             RUN_PROGRESS["emulatorFixedPorts"][-1]=={
               "locale":"my","phase":"after_teardown",
               "console":"available","transport":"available",
               "rawDetailIncluded":False},
             "offline_emulator_fixed_port_delayed_release_invalid")
        cases+=1

        reset_progress(); clock[:]=[150.0]; sleeps.clear()
        RUN_PROGRESS["emulatorFixedPorts"]=[{
          "locale":"en","phase":"before_launch",
          "console":"available","transport":"available",
          "rawDetailIncluded":False}]
        observations=[
          {"console":"available","transport":"cooldown_without_listener",
           "rawDetailIncluded":False},
          {"console":"available","transport":"available",
           "rawDetailIncluded":False},
        ]
        globals()["emulator_fixed_port_observation"]=delayed_release_observation
        need(wait_for_emulator_fixed_ports_release(
               "en",timeout=.2) is True and not observations and
             len(sleeps)==1 and RUN_PROGRESS["cleanupFailureStages"]==[] and
             RUN_PROGRESS["emulatorFixedPorts"][-1]=={
               "locale":"en","phase":"after_teardown",
               "console":"available","transport":"available",
               "rawDetailIncluded":False},
             "offline_emulator_fixed_port_cooldown_then_available_invalid")
        cases+=1

        reset_progress(); clock[:]=[180.0]; sleeps.clear()
        RUN_PROGRESS["emulatorFixedPorts"]=[{
          "locale":"en","phase":"before_launch",
          "console":"available","transport":"available",
          "rawDetailIncluded":False}]
        def extended_cooldown_observation():
            return {"console":"available",
                    "transport":("cooldown_without_listener"
                                 if clock[0]<191.0 else "available"),
                    "rawDetailIncluded":False}
        globals()["emulator_fixed_port_observation"]=extended_cooldown_observation
        need(wait_for_emulator_fixed_ports_release("en",timeout=12) is True and
             clock[0]>=191.0 and len(sleeps)>100 and
             RUN_PROGRESS["cleanupFailureStages"]==[] and
             RUN_PROGRESS["emulatorFixedPorts"][-1]=={
               "locale":"en","phase":"after_teardown",
               "console":"available","transport":"available",
               "rawDetailIncluded":False},
             "offline_emulator_fixed_port_extended_cooldown_invalid")
        cases+=1

        reset_progress(); clock[:]=[200.0]; sleeps.clear()
        RUN_PROGRESS["emulatorFixedPorts"]=[{
          "locale":"en","phase":"before_launch",
          "console":"available","transport":"available",
          "rawDetailIncluded":False}]
        terminal={"console":"available","transport":"occupied",
                  "rawDetailIncluded":False}
        globals()["emulator_fixed_port_observation"]=lambda:dict(terminal)
        need(wait_for_emulator_fixed_ports_release("en",timeout=.2) is False and
             len(sleeps)==2 and
             RUN_PROGRESS["cleanupFailureStages"]==[
               "emulator_fixed_port_check"] and
             RUN_PROGRESS["cleanupProven"] is False and
             RUN_PROGRESS["emulatorFixedPorts"][-1]=={
               "locale":"en","phase":"after_teardown",**terminal},
             "offline_emulator_fixed_port_persistent_occupied_invalid")
        cases+=1

        reset_progress(); clock[:]=[300.0]; sleeps.clear()
        RUN_PROGRESS["emulatorFixedPorts"]=[{
          "locale":"en","phase":"before_launch",
          "console":"available","transport":"available",
          "rawDetailIncluded":False}]
        terminal={"console":"uninspectable","transport":"available",
                  "rawDetailIncluded":False}
        globals()["emulator_fixed_port_observation"]=lambda:dict(terminal)
        need(wait_for_emulator_fixed_ports_release("en",timeout=.1) is False and
             len(sleeps)==1 and
             RUN_PROGRESS["cleanupFailureStages"]==[
               "emulator_fixed_port_check"] and
             RUN_PROGRESS["cleanupProven"] is False and
             RUN_PROGRESS["emulatorFixedPorts"][-1]=={
               "locale":"en","phase":"after_teardown",**terminal},
             "offline_emulator_fixed_port_persistent_uninspectable_invalid")
        cases+=1

        reset_progress(); clock[:]=[350.0]
        RUN_PROGRESS["emulatorFixedPorts"]=[{
          "locale":"en","phase":"before_launch",
          "console":"available","transport":"available",
          "rawDetailIncluded":False}]
        terminal={"console":"available","transport":"occupied",
                  "rawDetailIncluded":False}
        globals()["emulator_fixed_port_observation"]=lambda:dict(terminal)
        def cancel_wait(_seconds): raise Refuse("runner_cancelled")
        time.sleep=cancel_wait
        try: wait_for_emulator_fixed_ports_release("en",timeout=.2)
        except BaseException as cleanup_error:
            primary_error=record_cleanup_exception(
                None,cleanup_error,"emulator_fixed_port_check")
            wrapped=cleanup_failure_refusal(primary_error)
            need(str(wrapped)=="owned_cleanup_unproven" and
                 wrapped.primary_failure=={
                   "kind":"runner_refusal","reasonCode":"runner_cancelled"} and
                 wrapped.cleanup_failure_stages==("emulator_fixed_port_check",),
                 "offline_emulator_fixed_port_cancellation_preservation_invalid")
        else:
            raise Refuse(
                "offline_emulator_fixed_port_cancellation_expected_refusal")
        cases+=1

        for invalid in (None,0,-1,float("inf"),
                        EMULATOR_FIXED_PORT_RELEASE_SECONDS+.01):
            reset_progress(); clock[:]=[400.0]
            try: wait_for_emulator_fixed_ports_release("en",timeout=invalid)
            except Refuse as error:
                need(str(error)=="emulator_fixed_port_wait_invalid" and
                     "emulatorFixedPorts" not in RUN_PROGRESS,
                     "offline_emulator_fixed_port_wait_bound_wrong_reason")
            else:
                raise Refuse(
                    "offline_emulator_fixed_port_wait_bound_expected_refusal")
        cases+=1

        source=Path(__file__).read_text("utf-8")
        locale_source=source[source.rindex("def run_locale("):
                             source.rindex("def bounded_time(")]
        finalize_start=source.index("\ndef finalize_owned_emulator(")+1
        finalize_source=source[finalize_start:
                               source.index("\nTABLET_ROTATION_PREFIX=",finalize_start)]
        need(locale_source.index('operation="adb_start_server"')<
             locale_source.index(
               'check_emulator_fixed_ports(locale,"before_launch",locale_order)')<
             locale_source.index("proc=subprocess.Popen") and
             locale_source.index("finalize_owned_emulator(")<
             locale_source.index('[str(adb),"kill-server"]')<
             locale_source.index("if not adb_server_port_closed(port)")<
             locale_source.index(
               'wait_for_emulator_fixed_ports_release(locale,locale_order)') and
             'primary_error=record_cleanup_exception(\n' in locale_source and
             'primary_error,cleanup_error,"emulator_fixed_port_check")' in
               locale_source and
             'stop_group(proc,"emulator_process_group_stop")' in finalize_source,
             "offline_emulator_fixed_port_lifecycle_order_invalid")
        cases+=1
        return cases
    finally:
        socket.socket=saved_socket
        globals()["emulator_fixed_port_observation"]=saved_observation
        globals()["fixed_port_collision_state"]=saved_collision_state
        time.monotonic=saved_monotonic
        time.sleep=saved_sleep
        RUN_PROGRESS.clear(); RUN_PROGRESS.update(saved_progress)

def mark_cleanup_proven():
    if RUN_PROGRESS.get("cleanupFailureStages"):
        RUN_PROGRESS["cleanupProven"]=False
        return False
    RUN_PROGRESS["cleanupProven"]=True
    return True

INTERNAL_FAILURE_PHASES=frozenset((
 "not_started","host_preflight","capacity_preflight","task_create","task_environment",
 "flutter_version","dependency_resolution","source_widget_preflight",
 "identity_prepare","identity_generate",
 "android_toolchain_validation","libpulse_query","libpulse_install","emulator_install",
 "emulator_sdk_registration",
 "image_manifest","image_license","image_install","image_validation","post_sdk_capacity",
 "kvm_admission","acceleration_check","avd_prepare","test_running","locale_complete",
))
def set_phase(value):
    RUN_PROGRESS["phase"]=value if value in INTERNAL_FAILURE_PHASES else "unknown"

def internal_failure_evidence(error,phase=None):
    phase=RUN_PROGRESS.get("phase") if phase is None else phase
    if type(phase) is not str or phase not in INTERNAL_FAILURE_PHASES:
        phase="unknown"
    categories=(
        (OSError,"OSError"),(UnicodeError,"UnicodeError"),(ValueError,"ValueError"),
        (TypeError,"TypeError"),(KeyError,"KeyError"),(IndexError,"IndexError"),
        (AttributeError,"AttributeError"),(RuntimeError,"RuntimeError"),
        (ImportError,"ImportError"),(MemoryError,"MemoryError"),
        (OverflowError,"OverflowError"),(AssertionError,"AssertionError"),
        (EOFError,"EOFError"),(StopIteration,"StopIteration"),
    )
    category=next((label for cls,label in categories if isinstance(error,cls)),"Other")
    code=getattr(error,"errno",None) if isinstance(error,OSError) else None
    if type(code) is not int or not 1<=code<=4095:
        code=None
    return {"phase":phase,"exceptionCategory":category,"errno":code}
FALSE={"authority":False,"fullReleaseCandidate":False,"installedQa":False,"osProcessRestartProven":False,
       "pgAcceptance":False,"hardwareAcceptance":False,"merchantAcceptance":False,
       "promotionEligible":False}

FLUTTER_WIDGET_OPERATIONS=frozenset((
    "flutter_task_rail_preflight","flutter_widget_preflight",
))
CHILD_DIAGNOSTIC_OPERATIONS=frozenset((
    "sdkmanager_install_emulator","avdmanager_list_devices","avd_create","adb_start_server",
    "emulator_process","adb_wait_for_device","adb_boot_probe","adb_devices",
    "emulator_acceleration_check",
    "adb_set_font_scale","adb_read_display_size","adb_read_display_density",
    "adb_read_font_scale","flutter_drive",
    "adb_read_ignore_orientation","adb_read_fixed_rotation",
    "adb_allow_orientation_requests","adb_unfix_user_rotation",
    "adb_lock_user_rotation","adb_read_user_rotation",
    "flutter_build_qa_apk","adb_installed_apk_size",
    "adb_pull_installed_apk",
    "dart_format_check","flutter_cart_height_preflight",*FLUTTER_WIDGET_OPERATIONS,
))
class Refuse(Exception):
    def __init__(self, reason, *, child_failure=None, child_diagnostics=None,
                 primary_failure=None, cleanup_failure_stages=()):
        super().__init__(reason)
        self.child_failure=child_failure
        self.child_diagnostics=child_diagnostics
        self.primary_failure=primary_failure
        self.cleanup_failure_stages=tuple(cleanup_failure_stages)

def is_runner_cancellation(error):
    return isinstance(error,Refuse) and str(error)=="runner_cancelled"

def preserve_cleanup_cancellation(primary_error,cleanup_error):
    if primary_error is None and is_runner_cancellation(cleanup_error):
        return cleanup_error
    return primary_error

def record_cleanup_exception(primary_error,cleanup_error,stage):
    record_cleanup_failure(stage)
    return preserve_cleanup_cancellation(primary_error,cleanup_error)

def primary_failure_facts(error, *, operation=None, child_exit_code=None):
    if isinstance(error,Refuse) and error.primary_failure is not None:
        return dict(error.primary_failure)
    if child_exit_code is not None:
        facts={"kind":"child_exit","exitCode":child_exit_code}
        if operation in CHILD_DIAGNOSTIC_OPERATIONS: facts["operation"]=operation
        return facts
    if error is None:
        return {"kind":"no_prior_failure"}
    if isinstance(error,subprocess.TimeoutExpired) or (
        isinstance(error,Refuse) and str(error)=="child_timeout"
    ):
        facts={"kind":"child_timeout"}
        if operation in CHILD_DIAGNOSTIC_OPERATIONS: facts["operation"]=operation
        return facts
    if isinstance(error,Refuse):
        reason=str(error)
        return {"kind":"runner_refusal",
                "reasonCode":reason if reason in PRIMARY_FAILURE_CODES else "runner_refusal"}
    evidence=internal_failure_evidence(error)
    return {"kind":"internal_failure","phase":evidence["phase"],
            "exceptionCategory":evidence["exceptionCategory"],"errno":evidence["errno"]}

def cleanup_failure_refusal(error=None, *, operation=None, child_exit_code=None,
                            child_diagnostics=None):
    if isinstance(error,Refuse) and error.primary_failure is not None:
        primary=dict(error.primary_failure)
    else:
        primary=primary_failure_facts(error,operation=operation,
                                      child_exit_code=child_exit_code)
    stages=[]
    if isinstance(error,Refuse):
        stages.extend(error.cleanup_failure_stages)
    stages.extend(RUN_PROGRESS.get("cleanupFailureStages",[]))
    safe_stages=[]
    for stage in stages:
        if type(stage) is str and stage in OWNED_CLEANUP_STAGES and stage not in safe_stages:
            safe_stages.append(stage)
    if not safe_stages:
        record_cleanup_failure("unknown_cleanup")
        safe_stages=["unknown_cleanup"]
    RUN_PROGRESS["cleanupFailureStages"]=safe_stages
    RUN_PROGRESS["cleanupProven"]=False
    child=error.child_failure if isinstance(error,Refuse) else None
    diagnostics=(error.child_diagnostics if isinstance(error,Refuse) else None)
    if diagnostics is None: diagnostics=child_diagnostics
    return Refuse("owned_cleanup_unproven",child_failure=child,
                  child_diagnostics=diagnostics,primary_failure=primary,
                  cleanup_failure_stages=safe_stages)

TASK_DIRECTORY_STATES=frozenset((
    "absent","same_owned_directory","identity_changed","uninspectable",
))
TASK_DIRECTORY_CLEANUP_MAX_DEPTH=64
TASK_DIRECTORY_CLEANUP_MAX_ENTRIES=200000
TASK_DIRECTORY_CLEANUP_MAX_LOGICAL_BYTES=64*1024**3
TASK_DIRECTORY_CLEANUP_SECONDS=120
TASK_DIRECTORY_CLEANUP_FAILURE_CLASSES=frozenset((
    "deadline","entry_limit","size_limit","identity_or_boundary","mount",
    "readback","prior_cleanup_failure","other"))
def task_directory_state(task,parent,task_identity,parent_identity):
    if not (isinstance(task,Path) and isinstance(parent,Path) and
            task.is_absolute() and parent.is_absolute() and task.parent==parent and
            type(task_identity) is tuple and len(task_identity)==2 and
            type(parent_identity) is tuple and len(parent_identity)==2 and
            all(type(value) is int for value in (*task_identity,*parent_identity))):
        return "uninspectable"
    try:
        parent_info=os.stat(parent,follow_symlinks=False)
    except OSError:
        return "uninspectable"
    if (not stat.S_ISDIR(parent_info.st_mode) or
        (parent_info.st_dev,parent_info.st_ino)!=parent_identity):
        return "identity_changed"
    try:
        task_info=os.stat(task,follow_symlinks=False)
    except FileNotFoundError:
        return "absent"
    except OSError:
        return "uninspectable"
    if (not stat.S_ISDIR(task_info.st_mode) or
        (task_info.st_dev,task_info.st_ino)!=task_identity or
        task_info.st_dev!=parent_info.st_dev):
        return "identity_changed"
    return "same_owned_directory"

def task_directory_owned_state(task,parent,task_handle,task_identity,parent_identity):
    state=task_directory_state(task,parent,task_identity,parent_identity)
    if state!="same_owned_directory": return state
    if type(task_handle) is not int or task_handle<0: return "uninspectable"
    try:
        owned_info=os.fstat(task_handle)
    except OSError:
        return "uninspectable"
    if (not stat.S_ISDIR(owned_info.st_mode) or
        (owned_info.st_dev,owned_info.st_ino)!=task_identity or
        owned_info.st_nlink<=0):
        return "identity_changed"
    return "same_owned_directory"

def task_directory_cleanup_failure_class(error):
    reason=str(error) if isinstance(error,Refuse) else ""
    if reason=="task_directory_cleanup_deadline": return "deadline"
    if reason=="task_directory_cleanup_entry_limit": return "entry_limit"
    if reason=="task_directory_cleanup_size_limit": return "size_limit"
    if reason=="task_directory_cleanup_prior_failure": return "prior_cleanup_failure"
    if "mount" in reason: return "mount"
    if any(token in reason for token in (
        "identity","changed","boundary","arguments","precondition")):
        return "identity_or_boundary"
    if any(token in reason for token in (
        "readback","entry_remains","not_empty","absence_unproven")):
        return "readback"
    return "other"

def task_directory_retention_evidence(residual_state,failure=None):
    need(residual_state in TASK_DIRECTORY_STATES,
         "task_directory_retention_state_invalid")
    result={"status":"retained_for_ephemeral_runner_teardown",
            "residualState":residual_state,"rawDetailIncluded":False}
    if failure is not None:
        failure_class=task_directory_cleanup_failure_class(failure)
        need(failure_class in TASK_DIRECTORY_CLEANUP_FAILURE_CLASSES,
             "task_directory_cleanup_failure_class_invalid")
        result["failureClass"]=failure_class
    return result

def run_task_directory_cleanup_failure_evidence_tests():
    cases=0
    fixtures=(
      (Refuse("task_directory_cleanup_deadline"),"deadline"),
      (Refuse("task_directory_cleanup_entry_limit"),"entry_limit"),
      (Refuse("task_directory_cleanup_size_limit"),"size_limit"),
      (Refuse("task_directory_cleanup_child_identity_invalid"),"identity_or_boundary"),
      (Refuse("task_directory_cleanup_parent_mount_invalid"),"mount"),
      (Refuse("task_directory_cleanup_readback_unproven"),"readback"),
      (Refuse("task_directory_cleanup_prior_failure"),"prior_cleanup_failure"),
      (OSError(errno.EIO,"PRIVATE_CLEANUP_DETAIL"),"other"),
    )
    for error,expected in fixtures:
        evidence=task_directory_retention_evidence(
            "same_owned_directory",error)
        need(evidence=={
          "status":"retained_for_ephemeral_runner_teardown",
          "residualState":"same_owned_directory","rawDetailIncluded":False,
          "failureClass":expected} and
          "PRIVATE" not in json.dumps(evidence),
          "offline_task_directory_cleanup_failure_evidence_invalid")
        cases+=1
    return cases

def task_directory_removed_evidence():
    return {"status":"removed","residualState":"absent",
            "rawDetailIncluded":False}

def _task_directory_cleanup_absent(directory_fd,name):
    try:
        os.stat(name,dir_fd=directory_fd,follow_symlinks=False)
    except FileNotFoundError:
        return
    except OSError:
        raise Refuse("task_directory_cleanup_readback_unproven") from None
    raise Refuse("task_directory_cleanup_entry_remains")

def directory_mount_id(directory_fd):
    need(type(directory_fd) is int and directory_fd>=0,
         "task_directory_cleanup_mount_identity_invalid")
    try:
        with open(f"/proc/self/fdinfo/{directory_fd}","rb") as stream:
            data=stream.read(4097)
    except OSError:
        raise Refuse("task_directory_cleanup_mount_identity_unavailable") from None
    need(0<len(data)<=4096,
         "task_directory_cleanup_mount_identity_unavailable")
    matches=re.findall(rb"(?m)^mnt_id:\s*([1-9][0-9]{0,19})\s*$",data)
    need(len(matches)==1,
         "task_directory_cleanup_mount_identity_unavailable")
    value=int(matches[0])
    need(0<value<=2**63-1,
         "task_directory_cleanup_mount_identity_invalid")
    return value

def _remove_owned_directory_entries(directory_fd,root_device,root_mount_id,
                                    deadline,counter,depth):
    need(type(directory_fd) is int and directory_fd>=0 and
         type(root_device) is int and type(root_mount_id) is int and
         0<root_mount_id<=2**63-1 and type(deadline) in (int,float) and
         type(counter) is list and len(counter)==2 and
         all(type(value) is int and value>=0 for value in counter) and
         type(depth) is int and 0<=depth<=TASK_DIRECTORY_CLEANUP_MAX_DEPTH,
         "task_directory_cleanup_arguments_invalid")
    need(time.monotonic()<deadline,"task_directory_cleanup_deadline")
    directory_info=os.fstat(directory_fd)
    need(stat.S_ISDIR(directory_info.st_mode) and
         directory_info.st_dev==root_device and directory_info.st_nlink>0 and
         directory_mount_id(directory_fd)==root_mount_id,
         "task_directory_cleanup_directory_identity_invalid")
    with os.scandir(directory_fd) as iterator:
        entries=[]
        for entry in iterator:
            need(time.monotonic()<deadline,"task_directory_cleanup_deadline")
            counter[0]+=1
            need(counter[0]<=TASK_DIRECTORY_CLEANUP_MAX_ENTRIES,
                 "task_directory_cleanup_entry_limit")
            need(type(entry.name) is str and entry.name not in ("",".","..") and
                 "/" not in entry.name and "\x00" not in entry.name,
                 "task_directory_cleanup_name_invalid")
            entry_info=os.stat(
                entry.name,dir_fd=directory_fd,follow_symlinks=False)
            counter[1]+=max(0,entry_info.st_size)
            need(counter[1]<=TASK_DIRECTORY_CLEANUP_MAX_LOGICAL_BYTES,
                 "task_directory_cleanup_size_limit")
            entries.append((entry.name,(entry_info.st_dev,entry_info.st_ino),
                            entry_info.st_mode))
    for name,entry_identity,entry_mode in entries:
        need(time.monotonic()<deadline,"task_directory_cleanup_deadline")
        named_info=os.stat(name,dir_fd=directory_fd,follow_symlinks=False)
        need((named_info.st_dev,named_info.st_ino)==entry_identity and
             named_info.st_mode==entry_mode,
             "task_directory_cleanup_entry_changed")
        if stat.S_ISDIR(named_info.st_mode):
            need(depth<TASK_DIRECTORY_CLEANUP_MAX_DEPTH and
                 named_info.st_dev==root_device,
                 "task_directory_cleanup_directory_boundary_invalid")
            child_fd=os.open(
                name,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC,
                dir_fd=directory_fd)
            try:
                child_info=os.fstat(child_fd)
                need(stat.S_ISDIR(child_info.st_mode) and
                     (child_info.st_dev,child_info.st_ino)==entry_identity and
                     child_info.st_dev==root_device and child_info.st_nlink>0 and
                     directory_mount_id(child_fd)==root_mount_id,
                     "task_directory_cleanup_child_identity_invalid")
                _remove_owned_directory_entries(
                    child_fd,root_device,root_mount_id,deadline,counter,depth+1)
                need(time.monotonic()<deadline,
                     "task_directory_cleanup_deadline")
                named_after=os.stat(
                    name,dir_fd=directory_fd,follow_symlinks=False)
                need(stat.S_ISDIR(named_after.st_mode) and
                     (named_after.st_dev,named_after.st_ino)==entry_identity,
                     "task_directory_cleanup_child_changed")
                need(time.monotonic()<deadline,
                     "task_directory_cleanup_deadline")
                os.rmdir(name,dir_fd=directory_fd)
                _task_directory_cleanup_absent(directory_fd,name)
                removed_info=os.fstat(child_fd)
                need(stat.S_ISDIR(removed_info.st_mode) and
                     (removed_info.st_dev,removed_info.st_ino)==entry_identity and
                     removed_info.st_nlink==0,
                     "task_directory_cleanup_child_unlink_unproven")
            finally:
                os.close(child_fd)
        else:
            need(time.monotonic()<deadline,
                 "task_directory_cleanup_deadline")
            os.unlink(name,dir_fd=directory_fd)
            _task_directory_cleanup_absent(directory_fd,name)
    need(time.monotonic()<deadline,"task_directory_cleanup_deadline")
    with os.scandir(directory_fd) as iterator:
        need(next(iterator,None) is None,"task_directory_cleanup_not_empty")

def remove_owned_task_directory(task,parent,task_handle,parent_handle,
                                task_identity,parent_identity,deadline):
    need(RUN_PROGRESS.get("ownedChildCleanupUncertain") is not True,
         "task_directory_cleanup_precondition")
    need(isinstance(task,Path) and isinstance(parent,Path) and
         task.is_absolute() and parent.is_absolute() and task.parent==parent and
         type(task.name) is str and task.name not in ("",".","..") and
         "/" not in task.name and "\x00" not in task.name and
         type(task_handle) is int and task_handle>=0 and
         type(parent_handle) is int and parent_handle>=0 and
         type(task_identity) is tuple and len(task_identity)==2 and
         type(parent_identity) is tuple and len(parent_identity)==2 and
         all(type(value) is int for value in (*task_identity,*parent_identity)) and
         type(deadline) in (int,float) and math.isfinite(deadline),
         "task_directory_cleanup_arguments_invalid")
    parent_info=os.fstat(parent_handle)
    parent_path_info=os.stat(parent,follow_symlinks=False)
    task_info=os.fstat(task_handle)
    named_task_info=os.stat(
        task.name,dir_fd=parent_handle,follow_symlinks=False)
    need(stat.S_ISDIR(parent_info.st_mode) and
         stat.S_ISDIR(parent_path_info.st_mode) and
         (parent_info.st_dev,parent_info.st_ino)==parent_identity==
             (parent_path_info.st_dev,parent_path_info.st_ino) and
         parent_info.st_nlink>0,
         "task_directory_cleanup_parent_identity_invalid")
    need(stat.S_ISDIR(task_info.st_mode) and
         stat.S_ISDIR(named_task_info.st_mode) and
         (task_info.st_dev,task_info.st_ino)==task_identity==
             (named_task_info.st_dev,named_task_info.st_ino) and
         task_info.st_dev==parent_info.st_dev and task_info.st_nlink>0,
         "task_directory_cleanup_task_identity_invalid")
    root_mount_id=directory_mount_id(task_handle)
    need(directory_mount_id(parent_handle)==root_mount_id,
         "task_directory_cleanup_parent_mount_invalid")
    _remove_owned_directory_entries(
        task_handle,task_info.st_dev,root_mount_id,deadline,[0,0],0)
    need(time.monotonic()<deadline,"task_directory_cleanup_deadline")
    parent_after=os.fstat(parent_handle)
    parent_path_after=os.stat(parent,follow_symlinks=False)
    named_task_after=os.stat(
        task.name,dir_fd=parent_handle,follow_symlinks=False)
    task_after=os.fstat(task_handle)
    need((parent_after.st_dev,parent_after.st_ino)==parent_identity==
             (parent_path_after.st_dev,parent_path_after.st_ino) and
         stat.S_ISDIR(named_task_after.st_mode) and
         (named_task_after.st_dev,named_task_after.st_ino)==task_identity and
         (task_after.st_dev,task_after.st_ino)==task_identity and
         task_after.st_nlink>0,
         "task_directory_cleanup_final_identity_invalid")
    need(time.monotonic()<deadline,"task_directory_cleanup_deadline")
    os.rmdir(task.name,dir_fd=parent_handle)
    _task_directory_cleanup_absent(parent_handle,task.name)
    task_removed=os.fstat(task_handle)
    parent_final=os.fstat(parent_handle)
    parent_path_final=os.stat(parent,follow_symlinks=False)
    need(stat.S_ISDIR(task_removed.st_mode) and
         (task_removed.st_dev,task_removed.st_ino)==task_identity and
         task_removed.st_nlink==0 and
         (parent_final.st_dev,parent_final.st_ino)==parent_identity==
             (parent_path_final.st_dev,parent_path_final.st_ino),
         "task_directory_cleanup_absence_unproven")
    need(time.monotonic()<deadline,"task_directory_cleanup_deadline")
    return task_directory_removed_evidence()

def need(ok, reason):
    if not ok: raise Refuse(reason)
def child_failure_record(operation, exit_code):
    need(type(operation) is str and operation in CHILD_DIAGNOSTIC_OPERATIONS,
         "child_operation_invalid")
    need(type(exit_code) is int and -255<=exit_code<=255,
         "child_exit_code_invalid")
    return {"operation":operation,"exitCode":exit_code}
def avd_create_diagnostics(stdout,stderr):
    # Hints only: never serialize SDK output, local paths, argv, or environment.
    need(type(stdout) is bytes and type(stderr) is bytes and
         len(stdout)+len(stderr)<=OUTPUT_LIMIT,"avd_diagnostic_output_invalid")
    combined=(stdout+b"\n"+stderr).lower()
    signals=[]
    for label,marker in (
        ("userdata_source_missing",b"unable to find a 'userdata.img' file for abi"),
        ("userdata_copy_failed",b"userdata.img' file in the avd folder"),
        ("image_path_setup_failed",b"failed to set image path properties in the avd folder"),
        ("sd_card_create_failed",b"failed to create the sd card"),
        ("sd_card_create_failed",b"failed to create sdcard in the avd folder"),
        ("sd_card_size_invalid",b"sd card size must be in the range"),
        ("sd_card_size_invalid",b"unable to parse sd card size"),
        ("base_device_incomplete",b"base device information incomplete or missing"),
        ("avd_initialization_exception",b"exception during avdmanager initialization"),
        ("avd_initialization_exception",b"an error occurred while creating avd"),
        ("avd_system_image_missing",b"system image not found in"),
        ("avd_system_image_outside_sdk",b"is not inside the sdk"),
        ("unsupported_image_abi",b"is not supported by this version of the sdk tools"),
        ("avd_cleanup_failed",b"failed to delete"),
        ("avd_cow_flag_warning",b"failed 'chattr'"),
        ("filesystem_access_denied",b"accessdeniedexception"),
        ("filesystem_access_denied",b"permission denied"),
        ("filesystem_path_missing",b"nosuchfileexception"),
        ("filesystem_path_missing",b"filenotfoundexception"),
        ("filesystem_io_exception",b"java.io.ioexception"),
        ("filesystem_space_exhausted",b"no space left on device"),
        ("android_location_exception",b"androidlocationsexception"),
        ("package_path_not_valid",b"package path is not valid"),
        ("package_has_no_system_images",b"contains no system images. valid system image paths are:"),
        ("device_not_found",b"no device found matching --device"),
        ("avd_not_created",b"avd not created."),
        ("emulator_package_missing",b'"emulator" package must be installed'),
        ("emulator_package_missing",b"the android emulator is not installed."),
        ("multiple_abis",b"this package has more than one abi."),
        ("invalid_abi",b"invalid --abi "),
        ("invalid_tag",b"invalid --tag "),
        ("tools_directory_missing",b"the tools directory property is not set"),
        ("working_directory_invalid",b"the working directory does not seem to be valid"),
    ):
        if marker in combined and label not in signals: signals.append(label)
    return {"schema":"supermega.avd_create_diagnostic.v1",
            "stdoutBytes":len(stdout),"stderrBytes":len(stderr),
            "signals":signals or ["unclassified"],"rawOutputIncluded":False}

def flutter_driver_package_argument(repo_root):
    root=Path(repo_root)
    need(root.is_absolute(),"flutter_drive_package_root_invalid")
    return "--test-arguments=--packages="+str(
        root/APP/".dart_tool"/"package_config.json")

def tablet_viewport_diagnostic(raw,*,landscape=False):
    # Numeric hints only; never return child text, unknown keys, or parse errors.
    need(type(raw) is bytes and len(raw)<=OUTPUT_LIMIT+1 and type(landscape) is bool,
         "tablet_viewport_diagnostic_input_invalid")
    marker=(b"SUPERMEGA_TABLET_LANDSCAPE_VIEWPORT_V1:" if landscape else
            b"SUPERMEGA_TABLET_VIEWPORT_V1:")
    expected_stage="basket_landscape" if landscape else "setup_portrait"
    count=raw.count(marker)
    if count==0: return {"status":"not_observed"}
    if count>4: return {"status":"ambiguous"}
    expected={"stage","physicalWidth","physicalHeight","logicalWidth",
              "logicalHeight","devicePixelRatio","textScaleAt14"}
    record=None
    for chunk in raw.split(marker)[1:]:
        try:
            data,_=json.JSONDecoder(object_pairs_hook=_unique_json_pairs).raw_decode(
                chunk[:4096].decode("utf-8","replace").lstrip())
            valid=(type(data) is dict and set(data)==expected and
                   data.get("stage")==expected_stage and
                   all(type(data[k]) is int and 0<=data[k]<=16384
                       for k in ("physicalWidth","physicalHeight")) and
                   all(type(data[k]) in (int,float) and math.isfinite(data[k]) and
                       0<=data[k]<=16384 for k in ("logicalWidth","logicalHeight")) and
                   type(data["devicePixelRatio"]) in (int,float) and
                   math.isfinite(data["devicePixelRatio"]) and
                   0<data["devicePixelRatio"]<=16 and
                   type(data["textScaleAt14"]) in (int,float) and
                   math.isfinite(data["textScaleAt14"]) and
                   0<=data["textScaleAt14"]<=140)
        except Exception: return {"status":"invalid"}
        if not valid: return {"status":"invalid"}
        if record is not None and data!=record: return {"status":"ambiguous"}
        record=data
    return {"status":"captured","value":record}

TABLET_EXCEPTION_STAGES=frozenset(("setup_portrait","catalog_ready","portrait_basket",
    "basket_landscape","cash_dialog","sale_completion","saved_receipt"))
TABLET_EXCEPTION_CATEGORIES=frozenset(("flutter_error","missing_plugin","platform_exception",
    "state_error","argument_error","type_error","assertion_error","unknown"))

def tablet_exception_diagnostic(raw):
    # Closed labels only; no exception message, stack, customer data or raw text.
    need(type(raw) is bytes and len(raw)<=OUTPUT_LIMIT+1,
         "tablet_exception_diagnostic_input_invalid")
    marker=b"SUPERMEGA_TABLET_EXCEPTION_V1:"
    count=raw.count(marker)
    if count==0: return {"status":"not_observed"}
    if count!=1: return {"status":"ambiguous"}
    try:
        data,_=json.JSONDecoder(object_pairs_hook=_unique_json_pairs).raw_decode(
            raw.split(marker,1)[1][:512].decode("utf-8","strict").lstrip())
        valid=(type(data) is dict and set(data)=={"stage","category"} and
               type(data.get("stage")) is str and data["stage"] in TABLET_EXCEPTION_STAGES and
               type(data.get("category")) is str and data["category"] in TABLET_EXCEPTION_CATEGORIES)
    except Exception: return {"status":"invalid"}
    if not valid: return {"status":"invalid"}
    return {"status":"captured","value":{"stage":data["stage"],"category":data["category"]}}

def cash_path_observation_diagnostic(raw):
    # Fixed enum state only; never accept tender text, IDs, counts, paths or errors.
    need(type(raw) is bytes and len(raw)<=OUTPUT_LIMIT+1,
         "cash_path_observation_input_invalid")
    count=raw.count(CASH_PATH_OBSERVATION_PREFIX)
    if count==0: return {"status":"not_observed"}
    if count!=1: return {"status":"ambiguous"}
    line=(raw.split(CASH_PATH_OBSERVATION_PREFIX,1)[1]
          .split(b"\n",1)[0].split(b"\r",1)[0])
    if not line or len(line)>512: return {"status":"invalid"}
    try:
        data=json.loads(line.decode("ascii","strict"),
                        object_pairs_hook=_unique_json_pairs)
    except Exception:
        return {"status":"invalid"}
    if type(data) is not dict or set(data)!=CASH_PATH_OBSERVATION_KEYS:
        return {"status":"invalid"}
    valid=validate_cash_path_observation_value(data)
    if not valid: return {"status":"invalid"}
    return {"status":"captured","value":{
      key:data[key] for key in CASH_PATH_OBSERVATION_ORDER}}

def validate_cash_path_observation_value(data):
    return (
      type(data) is dict and set(data)==CASH_PATH_OBSERVATION_KEYS and
      all(type(data[key]) is str and data[key] in ("observed","expired")
          for key in ("imeBeforeEntry","imeAfterEntry","imeAfterSettle")) and
      all(type(data[key]) is str and data[key] in ("present","absent")
          for key in ("dialogBeforeEntry","dialogAfterEntry","dialogAfterSettle")) and
      type(data["settle"]) is str and data["settle"] in
          ("completed","failed","timed_out") and
      type(data["businessEffect"]) is str and data["businessEffect"] in
          ("unchanged","changed")
    )

def require_cash_path_observation(stdout,stderr):
    need(type(stdout) is bytes and type(stderr) is bytes and
         len(stdout)+len(stderr)<=OUTPUT_LIMIT,
         "cash_path_observation_input_invalid")
    observed=cash_path_observation_diagnostic(stdout+b"\n"+stderr)
    need(observed.get("status")=="captured",
         "cash_path_observation_missing_or_invalid")
    return dict(observed["value"])

def fixed_business_result_valid(value):
    return (type(value) is dict and set(value)==set(BUSINESS_RESULT) and
            all(type(value[key]) is type(expected) and value[key]==expected
                for key,expected in BUSINESS_RESULT.items()))

def completed_locale_evidence_valid(record,locale):
    if (type(record) is not dict or set(record)!={
          "locale","cashPathObservation","businessResult"} or
        record.get("locale")!=locale or
        not validate_cash_path_observation_value(
          record.get("cashPathObservation"))):
        return False
    return fixed_business_result_valid(record.get("businessResult"))

def record_completed_locale_evidence(
        locale,locale_order,cash_path_observation,report):
    try: locale_order=tuple(locale_order)
    except TypeError: raise Refuse("locale_order_invalid") from None
    completed=RUN_PROGRESS.get("completedLocales")
    attempted=RUN_PROGRESS.get("attemptedLocales")
    evidence=RUN_PROGRESS.get("completedLocaleEvidence")
    need(locale_order in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER) and
         locale in locale_order and type(completed) is list and
         type(attempted) is list and type(evidence) is list and
         len(completed)==len(evidence)<len(locale_order) and
         locale==locale_order[len(completed)] and
         RUN_PROGRESS.get("currentLocale")==locale and
         attempted==completed+[locale] and
         all(completed_locale_evidence_valid(item,completed[index])
             for index,item in enumerate(evidence)) and
         validate_cash_path_observation_value(cash_path_observation),
         "completed_locale_evidence_context_invalid")
    need(type(report) is dict and set(report)==REPORT_KEYS and
         report.get("locale")==locale and
         report.get("scenario")=="first_product_and_cash_sale" and
         report.get("savedReceiptUiBoundToPersistedSale") is True and
         report.get("newConnectionSameOsProcess") is True and
         report.get("osProcessRestartProven") is True and
         type(report.get("restartCheckpointSha256")) is str and
         re.fullmatch(r"[0-9a-f]{64}",report["restartCheckpointSha256"]) is not None and
         report.get("merchantAcceptance")=="NOT_RUN" and
         report.get("promotionEligible") is False,
         "completed_locale_business_result_invalid")
    record={"locale":locale,
            "cashPathObservation":{
              key:cash_path_observation[key] for key in CASH_PATH_OBSERVATION_ORDER},
            "businessResult":dict(BUSINESS_RESULT)}
    RUN_PROGRESS.update({
        "completedLocales":completed+[locale],
        "completedLocaleEvidence":evidence+[record],
        "currentLocale":None,"phase":"locale_complete",
    })
    return record

def acceptance_restart_summary_valid(locale_order,results,cleanup_proven):
    if (tuple(locale_order)!=ACCEPTANCE_LOCALE_ORDER or cleanup_proven is not True
        or type(results) is not list or len(results)!=len(ACCEPTANCE_LOCALE_ORDER)):
        return False
    for locale,item in zip(ACCEPTANCE_LOCALE_ORDER,results):
        if (type(item) is not dict or item.get("locale")!=locale or
            item.get("result")!="passed"):
            return False
        report=item.get("reportData")
        evidence=item.get("osProcessRestartEvidence")
        if (type(report) is not dict or report.get("locale")!=locale or
            report.get("osProcessRestartProven") is not True or
            type(report.get("restartCheckpointSha256")) is not str or
            re.fullmatch(r"[0-9a-f]{64}",report["restartCheckpointSha256"]) is None or
            type(evidence) is not dict or
            evidence.get("schema")!=
              "supermega.shop.first-sale-runner-restart-evidence.v1" or
            any(evidence.get(key) is not True for key in (
              "oldProcessObserved","forceStopAbsenceProven","newProcessDistinct",
              "sameInstalledPackagePath","markerFromNewProcess",
              "finalProcessAbsenceProven")) or
            evidence.get("checkpointSha256")!=report["restartCheckpointSha256"]):
            return False
    return True

def run_completed_locale_evidence_tests(valid_report):
    saved_progress=json.loads(json.dumps(RUN_PROGRESS)); cases=0
    valid_report={**valid_report,"osProcessRestartProven":True}
    cash={
      "imeBeforeEntry":"observed","dialogBeforeEntry":"present",
      "imeAfterEntry":"observed","dialogAfterEntry":"present",
      "settle":"completed","imeAfterSettle":"expired",
      "dialogAfterSettle":"present","businessEffect":"unchanged",
    }
    def reset(locale,completed=(),evidence=()):
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update({
          "currentLocale":locale,"phase":"test_running",
          "attemptedLocales":[*completed,locale],
          "completedLocales":list(completed),
          "completedLocaleEvidence":list(evidence),
          "cleanupProven":False,"cleanupFailureStages":[],
        })
    try:
        for order in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER):
            first=order[0]; reset(first)
            report={**valid_report,"locale":first}
            record=record_completed_locale_evidence(first,order,cash,report)
            need(completed_locale_evidence_valid(record,first) and
                 RUN_PROGRESS["completedLocales"]==[first] and
                 RUN_PROGRESS["completedLocaleEvidence"]==[record] and
                 RUN_PROGRESS["currentLocale"] is None and
                 RUN_PROGRESS["phase"]=="locale_complete" and
                 "PRIVATE" not in json.dumps(RUN_PROGRESS),
                 "offline_completed_locale_evidence_positive_invalid")
            # A later locale or cleanup failure must not erase the completed prefix.
            RUN_PROGRESS.update({"currentLocale":order[1],"phase":"avd_prepare",
                                 "attemptedLocales":[first,order[1]]})
            record_cleanup_failure("task_directory_retained")
            need(RUN_PROGRESS["completedLocaleEvidence"]==[record] and
                 RUN_PROGRESS["completedLocales"]==[first] and
                 RUN_PROGRESS["cleanupProven"] is False,
                 "offline_completed_locale_evidence_not_durable")
            cases+=1

        reset("en")
        record=record_completed_locale_evidence(
            "en",ACCEPTANCE_LOCALE_ORDER,cash,valid_report)
        RUN_PROGRESS.update({"currentLocale":"my","phase":"test_running",
                             "attemptedLocales":["en","my"]})
        second=record_completed_locale_evidence(
            "my",ACCEPTANCE_LOCALE_ORDER,cash,{**valid_report,"locale":"my"})
        need(RUN_PROGRESS["completedLocales"]==["en","my"] and
             RUN_PROGRESS["completedLocaleEvidence"]==[record,second],
             "offline_completed_locale_evidence_full_order_invalid")
        cases+=1

        invalid_cases=(
          ("my",ACCEPTANCE_LOCALE_ORDER,cash,{**valid_report,"locale":"my"}),
          ("en",ACCEPTANCE_LOCALE_ORDER,{**cash,"private":"PRIVATE"},valid_report),
          ("en",ACCEPTANCE_LOCALE_ORDER,{**cash,"settle":"PRIVATE"},valid_report),
          ("en",ACCEPTANCE_LOCALE_ORDER,cash,{**valid_report,"locale":"my"}),
          ("en",ACCEPTANCE_LOCALE_ORDER,cash,{**valid_report,"extra":"PRIVATE"}),
          ("en",ACCEPTANCE_LOCALE_ORDER,cash,
           {**valid_report,"osProcessRestartProven":False}),
        )
        for locale,order,bad_cash,bad_report in invalid_cases:
            reset("en")
            try: record_completed_locale_evidence(
                locale,order,bad_cash,bad_report)
            except Refuse as error:
                need(str(error) in (
                       "completed_locale_evidence_context_invalid",
                       "completed_locale_business_result_invalid") and
                     "PRIVATE" not in str(error),
                     "offline_completed_locale_evidence_wrong_reason")
            else: raise Refuse("offline_completed_locale_evidence_expected_refusal")
            cases+=1

        need(not fixed_business_result_valid(
               {**BUSINESS_RESULT,"saleCount":True}) and
             not fixed_business_result_valid(
               {**BUSINESS_RESULT,"private":"PRIVATE"}),
             "offline_completed_locale_business_result_type_invalid")
        cases+=1

        source=Path(TEST).read_bytes()
        required=(
          b"await enterById('shop.product.stock', '3');",
          b"expect(products.single.onHand, 3);",
          b"expect(await reopened.countSales(), 1);",
          b"expect(receipts, hasLength(1));",
          b"expect(receipt.paymentMethod, 'cash');",
          b"expect(receipt.totalMmk, 2500);",
          b"expect(receipt.cashTenderedMmk, 2500);",
          b"expect(receipt.cashChangeMmk, 0);",
          b"expect(saleEffects, hasLength(1));",
          b"expect(saleEffects.single.quantityDelta, -1);",
          b"expect(products.single.onHand, 2);",
          b"widget.data == savedReceiptId",
          b"'savedReceiptUiBoundToPersistedSale': true",
          b"'newConnectionSameOsProcess': true",
          b"'osProcessRestartProven': false",
          b"'restartCheckpointSha256': restartCheckpointSha256",
          b"await _runRestartVerification(tester, scope, restartCheckpoint);",
        )
        need(all(token in source for token in required),
             "offline_completed_locale_business_projection_source_invalid")
        cases+=1
        return cases
    finally:
        RUN_PROGRESS.clear(); RUN_PROGRESS.update(saved_progress)

def run_tablet_exception_diagnostic_tests():
    cases=0;marker=b"SUPERMEGA_TABLET_EXCEPTION_V1:"
    for stage in sorted(TABLET_EXCEPTION_STAGES):
        for category in sorted(TABLET_EXCEPTION_CATEGORIES):
            data={"stage":stage,"category":category}
            raw=b"I/flutter (123): "+marker+json.dumps(data).encode()+b"\nPRIVATE_RAW_CUSTOMER_PAYLOAD"
            value=tablet_exception_diagnostic(raw)
            need(value=={"status":"captured","value":data} and
                 "PRIVATE" not in json.dumps(value),"offline_tablet_exception_closed_values")
            cases+=1
    invalids=(b"",b"null",b"[]",b"not-json",b"\xff",
        b'{"stage":"cash_dialog","category":"private-customer"}',
        b'{"stage":"private-customer","category":"unknown"}',
        b'{"stage":"cash_dialog","category":"unknown","message":"PRIVATE"}',
        b'{"stage":"cash_dialog","stage":"cash_dialog","category":"unknown"}',
        b'{"stage":false,"category":"unknown"}',b'{"stage":"cash_dialog","category":null}')
    for raw in invalids:
        need(tablet_exception_diagnostic(marker+raw)=={"status":"invalid"},
             "offline_tablet_exception_invalid")
        cases+=1
    need(tablet_exception_diagnostic(b"ordinary PRIVATE")=={"status":"not_observed"},
         "offline_tablet_exception_absent");cases+=1
    need(tablet_exception_diagnostic(marker+b"{}"+marker+b"{}")=={"status":"ambiguous"},
         "offline_tablet_exception_ambiguous");cases+=1
    for invalid in ("PRIVATE",None,b"x"*(OUTPUT_LIMIT+2)):
        try: tablet_exception_diagnostic(invalid)
        except Refuse as error: need(str(error)=="tablet_exception_diagnostic_input_invalid",
                                     "offline_tablet_exception_input_reason")
        else: raise Refuse("offline_tablet_exception_expected_refusal")
        cases+=1
    landscape={"stage":"basket_landscape","physicalWidth":2560,"physicalHeight":1600,
               "logicalWidth":1280,"logicalHeight":800,"devicePixelRatio":2,"textScaleAt14":18.2}
    encoded=b"SUPERMEGA_TABLET_LANDSCAPE_VIEWPORT_V1:"+json.dumps(landscape).encode()
    need(tablet_viewport_diagnostic(encoded,landscape=True)=={"status":"captured","value":landscape}
         and tablet_viewport_diagnostic(encoded)=={"status":"not_observed"},
         "offline_tablet_landscape_separate");cases+=1
    wrong={**landscape,"stage":"setup_portrait"}
    need(tablet_viewport_diagnostic(b"SUPERMEGA_TABLET_LANDSCAPE_VIEWPORT_V1:"+
         json.dumps(wrong).encode(),landscape=True)=={"status":"invalid"},
         "offline_tablet_landscape_wrong_stage");cases+=1
    for marker_text,label in (
        (b"A RenderFlex overflowed by 99 pixels PRIVATE","flutter_render_flex_overflow"),
        (b"RenderBox was not laid out: PRIVATE","flutter_render_box_not_laid_out"),
        (b"Vertical viewport was given unbounded height PRIVATE","flutter_unbounded_viewport"),
        (b"BoxConstraints forces an infinite width PRIVATE","flutter_infinite_constraints"),
        (b"MissingPluginException PRIVATE","flutter_missing_plugin"),
        (b"Multiple exceptions PRIVATE","flutter_multiple_exceptions")):
        diagnostic=flutter_drive_diagnostics(marker_text,b"")
        need(label in diagnostic["signals"] and diagnostic["rawOutputIncluded"] is False and
             "PRIVATE" not in json.dumps(diagnostic),"offline_tablet_fixed_failure_signals")
        cases+=1
    return cases

def run_cash_path_observation_tests():
    cases=0
    canonical={
      "imeBeforeEntry":"observed","dialogBeforeEntry":"present",
      "imeAfterEntry":"observed","dialogAfterEntry":"present",
      "settle":"completed","imeAfterSettle":"expired",
      "dialogAfterSettle":"present","businessEffect":"unchanged",
    }
    variants=[canonical]
    for key in ("imeBeforeEntry","imeAfterEntry","imeAfterSettle"):
        variants.append({**canonical,key:"expired"})
    for key in ("dialogBeforeEntry","dialogAfterEntry","dialogAfterSettle"):
        variants.append({**canonical,key:"absent"})
    variants.extend(({**canonical,"settle":"failed"},
                     {**canonical,"settle":"timed_out"},
                     {**canonical,"businessEffect":"changed"}))
    for data in variants:
        raw=(b"PRIVATE_PREFIX\nI/flutter (123): "+CASH_PATH_OBSERVATION_PREFIX+
             json.dumps(data,separators=(",",":")).encode("ascii")+
             b"\nPRIVATE_SUFFIX")
        observed=cash_path_observation_diagnostic(raw)
        need(observed=={"status":"captured","value":{
               key:data[key] for key in CASH_PATH_OBSERVATION_ORDER}} and
             "PRIVATE" not in json.dumps(observed),
             "offline_cash_path_observation_closed_values")
        cases+=1
    encoded=json.dumps(canonical,separators=(",",":")).encode("ascii")
    need(require_cash_path_observation(
           CASH_PATH_OBSERVATION_PREFIX+encoded,b"")==canonical,
         "offline_cash_path_observation_required_positive")
    cases+=1
    padded=encoded+b" "*(512-len(encoded))
    need(cash_path_observation_diagnostic(
           CASH_PATH_OBSERVATION_PREFIX+padded)==
           {"status":"captured","value":canonical},
         "offline_cash_path_observation_exact_record_limit")
    cases+=1
    invalids=(
      b"",b"null",b"[]",b"not-json",b"\xff",
      json.dumps({key:value for key,value in canonical.items()
                  if key!="businessEffect"}).encode("ascii"),
      json.dumps({**canonical,"message":"PRIVATE"}).encode("ascii"),
      json.dumps({**canonical,"imeAfterEntry":"PRIVATE"}).encode("ascii"),
      json.dumps({**canonical,"dialogAfterEntry":True}).encode("ascii"),
      b'{"imeBeforeEntry":"observed","imeBeforeEntry":"expired"}',
      encoded+b" PRIVATE",
      padded+b" ",
    )
    for raw in invalids:
        need(cash_path_observation_diagnostic(
               CASH_PATH_OBSERVATION_PREFIX+raw)=={"status":"invalid"},
             "offline_cash_path_observation_invalid")
        cases+=1
    need(cash_path_observation_diagnostic(b"ordinary PRIVATE")==
           {"status":"not_observed"},
         "offline_cash_path_observation_absent")
    cases+=1
    need(cash_path_observation_diagnostic(
           CASH_PATH_OBSERVATION_PREFIX+encoded+b"\n"+
           CASH_PATH_OBSERVATION_PREFIX+encoded)=={"status":"ambiguous"},
         "offline_cash_path_observation_ambiguous")
    cases+=1
    for raw in (
      b"ordinary output",
      CASH_PATH_OBSERVATION_PREFIX+b"{}",
      CASH_PATH_OBSERVATION_PREFIX+encoded+b"\n"+
          CASH_PATH_OBSERVATION_PREFIX+encoded,
    ):
        try: require_cash_path_observation(raw,b"")
        except Refuse as error:
            need(str(error)=="cash_path_observation_missing_or_invalid",
                 "offline_cash_path_observation_required_wrong_reason")
        else: raise Refuse("offline_cash_path_observation_required_expected_refusal")
        cases+=1
    for invalid in ("PRIVATE",None,b"x"*(OUTPUT_LIMIT+2)):
        try: cash_path_observation_diagnostic(invalid)
        except Refuse as error:
            need(str(error)=="cash_path_observation_input_invalid",
                 "offline_cash_path_observation_input_reason")
        else: raise Refuse("offline_cash_path_observation_input_expected_refusal")
        cases+=1
    return cases

def gradle_failure_signals(raw):
    # Fixed hints only, called within the bounded Flutter diagnostic buffer.
    signals=[]
    for label,marker in (
        ("gradle_dependency_resolution_failed",b"could not resolve all artifacts for configuration"),
        ("gradle_dependency_resolution_failed",b"could not resolve all files for configuration"),
        ("gradle_repository_resource_failed",b"could not get resource"),
        ("gradle_dependency_download_failed",b"could not download"),
        ("gradle_plugin_not_found",b"was not found in any of the following sources"),
        ("gradle_settings_compilation_failed",b"could not compile settings file"),
        ("gradle_project_configuration_failed",b"a problem occurred configuring"),
        ("gradle_java_class_version_unsupported",b"unsupported class file major version"),
        ("gradle_java_version_required",b"android gradle plugin requires java"),
        ("gradle_java_home_invalid",b"java_home is set to an invalid directory"),
        ("gradle_java_toolchain_missing",b"cannot find a java installation"),
        ("gradle_java_toolchain_missing",b"no matching toolchains found"),
        ("gradle_daemon_disappeared",b"gradle build daemon disappeared unexpectedly"),
        ("gradle_daemon_start_failed",b"unable to start the daemon process"),
        ("gradle_heap_exhausted",b"java heap space"),
        ("gradle_heap_exhausted",b"gc overhead limit exceeded"),
        ("gradle_heap_reservation_failed",b"could not reserve enough space"),
        ("gradle_native_thread_failed",b"unable to create native thread"),
        ("disk_no_space",b"no space left on device"),
        ("disk_quota_exceeded",b"disk quota exceeded"),
        ("android_sdk_license_missing",b"licenses have not been accepted"),
        ("android_sdk_license_missing",b"licensenotacceptedexception"),
        ("android_sdk_location_missing",b"sdk location not found"),
        ("android_sdk_platform_missing",b"failed to find platform sdk with path"),
        ("android_build_tools_missing",b"failed to find build tools revision"),
        ("android_ndk_source_properties",b"[cxx1101]"),
        ("android_resource_link_failed",b"android resource linking failed"),
        ("kotlin_compilation_failed",b"compilation error. see log for more details"),
        ("gradle_wrapper_checksum_failed",b"verification of gradle distribution failed"),
        ("gradle_wrapper_download_failed",b"could not install gradle distribution"),
        ("network_dns_failed",b"unknownhostexception"),
        ("network_dns_failed",b"temporary failure in name resolution"),
        ("network_connect_timeout",b"connect timed out"),
        ("network_connect_timeout",b"connection timed out"),
        ("network_read_timeout",b"read timed out"),
        ("network_tls_failed",b"sslhandshakeexception"),
        ("network_tls_failed",b"pkix path building failed"),
        ("network_connection_reset",b"connection reset"),
        ("gradle_minimum_version",b"minimum supported gradle version is"),
        ("gradle_unknown_property",b"could not get unknown property"),
        ("gradle_unknown_method",b"could not find method"),
    ):
        if marker in raw and label not in signals: signals.append(label)
    for code in (400,401,403,404,407,408,429,500,502,503,504):
        suffix=str(code).encode("ascii")
        if (b"received status code "+suffix in raw or
            b"http response code: "+suffix in raw):
            signals.append("http_status_"+str(code))
    return signals

def first_sale_stage_diagnostic(stdout):
    # Fixed, ordered milestone labels only. This is a timeout hint, not a pass.
    observed=[]
    for line in stdout.splitlines():
        line=line.strip()
        if FIRST_SALE_STAGE_PREFIX not in line:
            continue
        match=re.fullmatch(
            rb"(?:I/flutter \(\s*[0-9]+\):\s*)?"+
            re.escape(FIRST_SALE_STAGE_PREFIX)+rb"([a-z_]+)", line)
        if match is None:
            return {"status":"invalid_sequence"}
        stage=match.group(1).decode("ascii")
        if len(observed)<len(FIRST_SALE_STAGES) and stage==FIRST_SALE_STAGES[len(observed)]:
            observed.append(stage)
        elif stage not in observed:
            return {"status":"invalid_sequence"}
    if not observed:
        return {"status":"not_observed"}
    return {"status":"captured","lastObserved":observed[-1],
            "observedCount":len(observed)}

TABLET_RENDER_FLEX_STATUSES=frozenset((
    "collector_unavailable","collector_error","node_limit",
    "render_flex_missing","render_flex_ambiguous","record_ambiguous",
    "geometry_invalid","ancestry_invalid",
))
TABLET_RENDER_KINDS=frozenset((
    "flex","padding","constrainedBox","positionedBox","decoratedBox",
    "wrap","stack","box","renderObject",
))
TABLET_WIDGET_ALIASES=frozenset((
    "row","column","flex","padding","sizedBox","constrainedBox",
    "decoratedBox","align","center","wrap","stack","listView",
    "singleChildScrollView","semantics","safeArea",
))

def _tablet_render_bound(value):
    if type(value) is not dict or set(value) not in ({"kind"},{"kind","milliDp"}):
        return None
    if value.get("kind")=="unbounded" and set(value)=={"kind"}:
        return ("unbounded",None)
    if (value.get("kind")=="finite" and set(value)=={"kind","milliDp"} and
        type(value.get("milliDp")) is int and 0<=value["milliDp"]<=32_768_000):
        return ("finite",value["milliDp"])
    return None

def tablet_render_flex_diagnostic(raw):
    # Structured typed geometry only. Never accept rendered diagnostics text.
    need(type(raw) is bytes and len(raw)<=OUTPUT_LIMIT+1,
         "tablet_render_flex_input_invalid")
    marker=b"SUPERMEGA_TABLET_RENDER_FLEX_V1:"
    count=raw.count(marker)
    if count==0: return {"status":"not_observed"}
    if count>4: return {"status":"flooded"}
    if count!=1: return {"status":"ambiguous","markerCount":count}
    line=raw.split(marker,1)[1].split(b"\n",1)[0].split(b"\r",1)[0]
    if len(line)>2048: return {"status":"invalid"}
    try:
        data=json.loads(line.decode("ascii","strict"),
                        object_pairs_hook=_unique_json_pairs)
    except Exception:
        return {"status":"invalid"}
    if type(data) is not dict or type(data.get("status")) is not str:
        return {"status":"invalid"}
    status=data["status"]
    if status!="captured":
        return data if set(data)=={"status"} and status in TABLET_RENDER_FLEX_STATUSES else {
            "status":"invalid"}
    required={"status","axis","constraints","size","ancestors","ancestorsTruncated"}
    if set(data) not in (required,required|{"widget"}): return {"status":"invalid"}
    if data["axis"] not in ("horizontal","vertical"): return {"status":"invalid"}
    if "widget" in data and data["widget"] not in TABLET_WIDGET_ALIASES:
        return {"status":"invalid"}
    constraints=data["constraints"]
    if (type(constraints) is not dict or set(constraints)!={
        "minWidthMilliDp","maxWidth","minHeightMilliDp","maxHeight"} or
        type(constraints["minWidthMilliDp"]) is not int or
        type(constraints["minHeightMilliDp"]) is not int or
        not 0<=constraints["minWidthMilliDp"]<=32_768_000 or
        not 0<=constraints["minHeightMilliDp"]<=32_768_000):
        return {"status":"invalid"}
    max_width=_tablet_render_bound(constraints["maxWidth"])
    max_height=_tablet_render_bound(constraints["maxHeight"])
    if max_width is None or max_height is None: return {"status":"invalid"}
    if ((max_width[0]=="finite" and max_width[1]<constraints["minWidthMilliDp"]) or
        (max_height[0]=="finite" and max_height[1]<constraints["minHeightMilliDp"])):
        return {"status":"invalid"}
    size=data["size"]
    if (type(size) is not dict or set(size)!={"widthMilliDp","heightMilliDp"} or
        type(size["widthMilliDp"]) is not int or
        type(size["heightMilliDp"]) is not int or
        not 0<=size["widthMilliDp"]<=32_768_000 or
        not 0<=size["heightMilliDp"]<=32_768_000 or
        size["widthMilliDp"]<constraints["minWidthMilliDp"] or
        size["heightMilliDp"]<constraints["minHeightMilliDp"] or
        (max_width[0]=="finite" and size["widthMilliDp"]>max_width[1]) or
        (max_height[0]=="finite" and size["heightMilliDp"]>max_height[1])):
        return {"status":"invalid"}
    ancestors=data["ancestors"]
    if type(ancestors) is not list or len(ancestors)>8:
        return {"status":"invalid"}
    for ancestor in ancestors:
        if (type(ancestor) is not dict or
            set(ancestor) not in ({"render"},{"render","widget"}) or
            ancestor.get("render") not in TABLET_RENDER_KINDS or
            ("widget" in ancestor and ancestor["widget"] not in TABLET_WIDGET_ALIASES)):
            return {"status":"invalid"}
    if type(data["ancestorsTruncated"]) is not bool: return {"status":"invalid"}
    return data

def flutter_drive_diagnostics(stdout,stderr):
    # Hints only: fixed labels and whitelisted source aliases/integers, never text.
    need(type(stdout) is bytes and type(stderr) is bytes and
         len(stdout)+len(stderr)<=OUTPUT_LIMIT,"flutter_drive_diagnostic_output_invalid")
    combined=(stdout+b"\n"+stderr).lower().replace(b"\\",b"/")
    signals=[]
    for label,marker in (
        ("driver_package_import_unresolved",b"couldn't resolve the package 'integration_test'"),
        ("driver_file_not_found",b"test file not found:"),
        ("driver_target_is_driver_file",b"the file path passed to --target should be an app entrypoint"),
        ("flutter_app_start_failed",b"application failed to start. will not run test. quitting."),
        ("gradle_build_failed",b"failure: build failed with an exception"),
        ("dart_compilation_error",b": error: "),
        ("dart_compilation_failed",b"compilation failed"),
        ("dart_unhandled_exception",b"unhandled exception:"),
        ("dart_test_failure",b"testfailure"),
        ("flutter_test_exception",b"exception caught by flutter test framework"),
        ("flutter_some_tests_failed",b"some tests failed"),
        ("flutter_render_flex_overflow",b"a renderflex overflowed by "),
        ("flutter_render_box_not_laid_out",b"renderbox was not laid out"),
        ("flutter_unbounded_viewport",b"viewport was given unbounded "),
        ("flutter_infinite_constraints",b"boxconstraints forces an infinite "),
        ("flutter_missing_plugin",b"missingpluginexception"),
        ("flutter_multiple_exceptions",b"multiple exceptions"),
        ("flutter_driver_tests_failed",b"driver tests failed"),
        ("flutter_asset_load_failed",b"unable to load asset:"),
        ("dart_service_connection_failed",b"error connecting to the service protocol"),
        ("driver_report_shape_invalid",b"bad state: integration report shape invalid"),
        ("driver_report_values_invalid",b"bad state: integration report values invalid"),
        ("driver_tablet_report_shape_invalid",b"bad state: tablet report shape invalid"),
    ):
        if marker in combined: signals.append(label)
    if b"gradle task" in combined and b"failed with exit code" in combined:
        signals.append("gradle_task_failed")
    if "gradle_build_failed" in signals or "gradle_task_failed" in signals:
        signals.extend(gradle_failure_signals(combined))
    # A source location is diagnostic context, not evidence of causation or success.
    locations=[]
    for path,alias in (
        (b"integration_test/first_sale_persistence_test.dart","integration_test"),
        (b"driver-en/first_sale_persistence_test.dart","driver_en"),
        (b"driver-my/first_sale_persistence_test.dart","driver_my"),
    ):
        pattern=(rb"(?<![a-z0-9_.-])"+re.escape(path)+
                 rb"(?::|[ \t]+)([0-9]{1,6}):([0-9]{1,6})(?![0-9])")
        for match in re.finditer(pattern,combined):
            line,column=(int(value) for value in match.groups())
            location={"source":alias,"line":line,"column":column}
            if line>0 and column>0 and location not in locations:
                locations.append(location)
            if len(locations)==8: break
        if len(locations)==8: break
    return {"schema":"supermega.flutter_drive_diagnostic.v6",
            "stdoutBytes":len(stdout),"stderrBytes":len(stderr),
            "signals":signals or ["unclassified"],"sourceLocations":locations,
            "firstSaleStage":first_sale_stage_diagnostic(stdout),
            "tabletViewport":tablet_viewport_diagnostic(stdout+b"\n"+stderr),
            "tabletLandscapeViewport":tablet_viewport_diagnostic(stdout+b"\n"+stderr,landscape=True),
            "tabletException":tablet_exception_diagnostic(stdout+b"\n"+stderr),
            "tabletStructuredFlex":tablet_render_flex_diagnostic(stdout+b"\n"+stderr),
            "cashPathObservation":cash_path_observation_diagnostic(
                stdout+b"\n"+stderr),
            "rawOutputIncluded":False}

def flutter_widget_diagnostics(stdout,stderr):
    # Fixed failure classes and allowlisted source aliases only; never raw text.
    need(type(stdout) is bytes and type(stderr) is bytes and
         len(stdout)+len(stderr)<=OUTPUT_LIMIT,
         "flutter_widget_diagnostic_output_invalid")
    combined=(stdout+b"\n"+stderr).lower().replace(b"\\",b"/")
    signals=[]
    for label,marker in (
        ("flutter_test_failure",b"testfailure"),
        ("flutter_test_exception",b"exception caught by flutter test framework"),
        ("flutter_render_flex_overflow",b"a renderflex overflowed by "),
        ("flutter_some_tests_failed",b"some tests failed"),
    ):
        if marker in combined: signals.append(label)
    if (b"_hittestablewidgetfinder" in combined and
        b"found 0 widgets" in combined):
        signals.append("widget_not_hit_testable")
    locations=[]
    source_paths=[(b"test/widget_test_support.dart","widget_test_support")]
    if b"a renderflex overflowed by " in combined:
        source_paths.append((b"lib/main.dart","main"))
    for path,alias in source_paths:
        pattern=(rb"(?<![a-z0-9_.-])"+re.escape(path)+
                 rb"(?::|[ \t]+)([0-9]{1,6}):([0-9]{1,6})(?![0-9])")
        for match in re.finditer(pattern,combined):
            line,column=(int(value) for value in match.groups())
            location={"source":alias,"line":line,"column":column}
            if line>0 and column>0 and location not in locations:
                locations.append(location)
            if len(locations)==8: break
        if len(locations)==8: break
    return {"schema":"supermega.flutter_widget_diagnostic.v1",
            "stdoutBytes":len(stdout),"stderrBytes":len(stderr),
            "signals":signals or ["unclassified"],
            "sourceLocations":locations,"rawOutputIncluded":False}

def flutter_apk_build_diagnostics(stdout,stderr):
    # Fixed build-stage classes only; never return child text, paths, or values.
    need(type(stdout) is bytes and type(stderr) is bytes and
         len(stdout)+len(stderr)<=OUTPUT_LIMIT,
         "flutter_apk_build_diagnostic_output_invalid")
    combined=(stdout+b"\n"+stderr).lower().replace(b"\\",b"/")
    target_paths=(
        b"integration_test/first_sale_persistence_test.dart",
        b"driver-en/first_sale_persistence_test.dart",
        b"driver-my/first_sale_persistence_test.dart",
    )
    compile_markers=(
        b"compilation failed",b"kernel_snapshot_program failed",
        b"target kernel_snapshot failed",b"error: ",
    )
    dependency_markers=(
        b"could not resolve all files for configuration",
        b"could not resolve all dependencies for configuration",
        b"could not find a package named ",
        b"package resolution failed",b"version solving failed",
    )
    repository_throttled=(
        b"received status code 429 from server: too many requests" in combined
        or b"http 429 too many requests" in combined)
    ordered_signals=(
        ("dependency_repository_throttled",(
            b"received status code 429 from server: too many requests",
            b"http 429 too many requests",
        )),
        ("runner_storage",(
            b"no space left on device",b"there is not enough space on the disk",
        )),
        ("android_sdk_location",(
            b"sdk location not found",b"android sdk not found",
        )),
        ("android_sdk_target",(
            b"failed to find target with hash string",
            b"platforms;android-35 not found",
        )),
        ("android_sdk_license",(
            b"android licenses not accepted",b"license for package android sdk",
        )),
        ("gradle_toolchain",(
            b"could not find an installed version of gradle",
            b"minimum supported gradle version is",
            b"maximum supported gradle jvm version is",
            b"unsupported class file major version",
        )),
        ("gradle_configuration",(
            b"a problem occurred configuring project",
            b"could not compile build file",b"could not compile settings file",
            b"plugin with id '",b"plugin [id: '",
        )),
        ("flutter_compile_task",(
            b"execution failed for task ':app:compileflutterbuildqadebug'",
            b"target kernel_snapshot_program failed",
            b"target kernel_snapshot failed",
        )),
        ("android_manifest",(
            b"manifest merger failed",b"uses-sdk:minsdkversion",
        )),
        ("android_packaging",(
            b"execution failed for task ':app:packageqadebug'",
            b"execution failed for task ':app:mergeqadebug",
        )),
        ("gradle_task_footer",(
            b"gradle task assembleqadebug failed",
        )),
    )
    signals=[label for label,markers in ordered_signals
             if any(marker in combined for marker in markers)]
    need(("dependency_repository_throttled" in signals)==repository_throttled,
         "flutter_apk_build_throttle_classification_invalid")
    if signals[:1]==["dependency_repository_throttled"]:
        category="dependency_repository_throttled"
    elif (any(path in combined for path in target_paths) and
        any(marker in combined for marker in compile_markers)):
        category="test_target_compile"
    elif any(marker in combined for marker in dependency_markers):
        category="dependency"
    elif signals:
        category=signals[0]
    else:
        category="unknown"
    return {"schema":"supermega.flutter_apk_build_diagnostic.v2",
            "stdoutBytes":len(stdout),"stderrBytes":len(stderr),
            "category":category,"signals":signals,
            "rawOutputIncluded":False}

def flutter_build_repository_throttled(error):
    if (not isinstance(error,Refuse) or str(error)!="child_failed" or
        type(error.child_failure) is not dict or
        error.child_failure.get("operation")!="flutter_build_qa_apk" or
        error.child_failure.get("exitCode")!=1):
        return False
    diagnostic=error.child_failure.get("flutterApkBuildDiagnostics")
    return (type(diagnostic) is dict and
            diagnostic.get("schema")=="supermega.flutter_apk_build_diagnostic.v2" and
            diagnostic.get("category")=="dependency_repository_throttled" and
            diagnostic.get("signals",[])[:1]==["dependency_repository_throttled"] and
            diagnostic.get("rawOutputIncluded") is False)

def run_tablet_structured_render_flex_tests():
    cases=0
    marker=b"SUPERMEGA_TABLET_RENDER_FLEX_V1:"
    captured={
        "status":"captured","axis":"horizontal","widget":"row",
        "constraints":{
            "minWidthMilliDp":0,
            "maxWidth":{"kind":"finite","milliDp":319700},
            "minHeightMilliDp":0,
            "maxHeight":{"kind":"unbounded"},
        },
        "size":{"widthMilliDp":319700,"heightMilliDp":48000},
        "ancestors":[
            {"render":"padding","widget":"padding"},
            {"render":"positionedBox","widget":"center"},
        ],
        "ancestorsTruncated":False,
    }
    diagnostic=flutter_drive_diagnostics(
        marker+json.dumps(captured,separators=(",",":")).encode("ascii"),b"")
    need(diagnostic.get("tabletStructuredFlex")==captured,
         "offline_tablet_structured_render_flex_missing")
    cases+=1
    vertical={**captured,"axis":"vertical","widget":"column",
              "constraints":{**captured["constraints"],
                  "maxWidth":{"kind":"unbounded"},
                  "maxHeight":{"kind":"finite","milliDp":800000}},
              "size":{"widthMilliDp":320000,"heightMilliDp":48000},
              "ancestors":[],"ancestorsTruncated":True}
    need(tablet_render_flex_diagnostic(marker+json.dumps(vertical).encode("ascii"))==vertical,
         "offline_tablet_structured_render_flex_vertical")
    cases+=1
    for status in sorted(TABLET_RENDER_FLEX_STATUSES):
        need(tablet_render_flex_diagnostic(marker+json.dumps({"status":status}).encode())==
             {"status":status},"offline_tablet_structured_render_flex_fixed_status")
        cases+=1
    invalids=(b"",b"{",b"null",b"[]",b"\xff",
        b'{"status":"captured","status":"collector_error"}',
        json.dumps({**captured,"private":"PRIVATE"}).encode(),
        json.dumps({**captured,"axis":"diagonal"}).encode(),
        json.dumps({**captured,"widget":"PrivateCheckout"}).encode(),
        json.dumps({**captured,"constraints":{**captured["constraints"],
            "minWidthMilliDp":True}}).encode(),
        json.dumps({**captured,"constraints":{**captured["constraints"],
            "minWidthMilliDp":-1}}).encode(),
        json.dumps({**captured,"constraints":{**captured["constraints"],
            "maxWidth":{"kind":"finite","milliDp":-1}}}).encode(),
        json.dumps({**captured,"constraints":{**captured["constraints"],
            "maxWidth":{"kind":"finite","milliDp":1}}}).encode(),
        json.dumps({**captured,"size":{**captured["size"],"widthMilliDp":True}}).encode(),
        json.dumps({**captured,"size":{**captured["size"],"widthMilliDp":400000}}).encode(),
        json.dumps({**captured,"ancestors":[{"render":"PrivateRender"}]}).encode(),
        json.dumps({**captured,"ancestors":[{"render":"padding","widget":"Text: PRIVATE"}]}).encode(),
        json.dumps({**captured,"ancestors":[{"render":"padding","key":"PRIVATE"}]}).encode(),
        json.dumps({**captured,"ancestors":[{"render":"padding"}]*9}).encode(),
        json.dumps({**captured,"ancestorsTruncated":1}).encode(),
        json.dumps(captured).encode()+b" PRIVATE_TRAILING")
    for raw in invalids:
        parsed=tablet_render_flex_diagnostic(marker+raw)
        need(parsed=={"status":"invalid"} and "PRIVATE" not in json.dumps(parsed),
             "offline_tablet_structured_render_flex_invalid")
        cases+=1
    encoded=json.dumps(captured,separators=(",",":")).encode("ascii")
    need(tablet_render_flex_diagnostic(marker+encoded+b"\n"+marker+encoded)==
         {"status":"ambiguous","markerCount":2},
         "offline_tablet_structured_render_flex_ambiguous")
    cases+=1
    need(tablet_render_flex_diagnostic(marker*5)=={"status":"flooded"},
         "offline_tablet_structured_render_flex_flooded")
    cases+=1
    need(tablet_render_flex_diagnostic(b"PRIVATE")=={"status":"not_observed"},
         "offline_tablet_structured_render_flex_absent")
    cases+=1
    need(tablet_render_flex_diagnostic(marker+b"{"+b"x"*2049)=={"status":"invalid"},
         "offline_tablet_structured_render_flex_record_cap")
    cases+=1
    for bad in (None,"PRIVATE",b"x"*(OUTPUT_LIMIT+2)):
        try: tablet_render_flex_diagnostic(bad)
        except Refuse as error:
            need(str(error)=="tablet_render_flex_input_invalid",
                 "offline_tablet_structured_render_flex_input_reason")
        else: raise Refuse("offline_tablet_structured_render_flex_input_expected_refusal")
        cases+=1
    return cases

def run_cash_handler_preservation_source_test():
    # Static guard only: this diagnostic must not replace Flutter's handler or
    # alter the existing takeException assertion. It is not a widget run.
    data=Path(TEST).read_bytes()
    structured_start=data.index(
        b"Map<String, Object?> collectTabletRenderFlexDiagnosticForTesting(")
    structured_end=data.index(b"void main()",structured_start)
    structured=data[structured_start:structured_end]
    hook_start=data.index(
        b"final originalFlutterErrorHandler = foundation.FlutterError.onError;")
    hook_end=data.index(
        b"foundation.FlutterError.onError = cashFlutterErrorHandler;",hook_start)
    hook=data[hook_start:hook_end]
    finalizer_start=data.rindex(b"    } finally {")
    finalizer=data[finalizer_start:]
    forbidden=(b".toString(",b".toDescription(",b".toJson",b".getProperties(",
               b".getChildren(",b"runtimeType",b"details.stack",b"details.exception.")
    need(structured.count(b"final nodes = collector();")==1 and
         structured.count(b"final value = node.value;")==1 and
         all(token not in structured for token in forbidden) and
         b"_tabletRenderFlexNodeLimit = 16" in data and
         b"_tabletRenderFlexAncestorLimit = 8" in data and
         b"_tabletRenderFlexRecordLimit = 2048" in data and
         b"if (originalFlutterErrorHandler == null)" in hook and
         hook.count(b"originalFlutterErrorHandler(details);")==1 and
         data.count(b"foundation.FlutterError.onError = originalFlutterErrorHandler;")==1 and
         data.count(b"emitCashRenderFlexRecord();")==2 and
         data.count(b"debugPrint('$_tabletRenderFlexPrefix${jsonEncode(record)}');")==1 and
         data.index(b"if (cashRenderFlexEmitted) return;")<
             data.index(b"cashRenderFlexEmitted = true;")<
             data.index(b"debugPrint('$_tabletRenderFlexPrefix${jsonEncode(record)}');") and
         finalizer.index(b"foundation.FlutterError.onError = originalFlutterErrorHandler;")<
             finalizer.index(b"emitCashRenderFlexRecord();") and
         data.index(b"cashRenderFlexArmed = true;")<data.index(b"await tapOnce(cashSale);") and
         data.index(b"emitCashRenderFlexRecord();")<
             data.index(b"expectNoFlutterException('cash_dialog');"),
         "offline_structured_flex_source_privacy_and_lifecycle")
    return 1

def run_cash_path_observation_source_test():
    # Static privacy/lifecycle guard only; Android execution remains separate.
    data=Path(TEST).read_bytes()
    runner=Path(__file__).read_bytes()
    start_marker=b"final imeBeforeEntry = cashImeStatus();"
    end_marker=b"expect(find.byType(AlertDialog), findsOneWidget);"
    need(start_marker in data and end_marker in data,
         "offline_cash_path_observation_source_privacy_and_lifecycle")
    start=data.index(start_marker)
    end=data.index(end_marker,start)
    block=data[start:end]
    required=(
      b"final dialogBeforeEntry = cashDialogStatus();",
      b"await tester.enterText(cashInput, '2500');",
      b"final imeAfterEntry = cashImeStatus();",
      b"final dialogAfterEntry = cashDialogStatus();",
      b"await tester.pumpAndSettle(",
      b"settleStatus = tester.binding.clock.now().isAfter(settleDeadline)",
      b"final imeAfterSettle = cashImeStatus();",
      b"final dialogAfterSettle = cashDialogStatus();",
      b"final afterCashSettle = await readPreSaleState(",
      b"'businessEffect': cashBusinessEffect(afterCashSettle, afterRotation),",
      b"'$_cashPathObservationPrefix${jsonEncode(cashPathObservation)}',",
      b"Error.throwWithStackTrace(settleError, settleStack!);",
    )
    need(data.count(b"const _cashPathObservationPrefix =") == 1 and
         data.count(b"SUPERMEGA_CASH_PATH_OBSERVATION_V1:") == 1 and
         data.count(b"String cashImeStatus()") == 1 and
         data.count(b"String cashDialogStatus()") == 1 and
         data.count(b"String cashBusinessEffect(") == 1 and
         all(token in block for token in required) and
         block.index(required[0])<block.index(required[1])<
             block.index(required[2])<block.index(required[4])<
             block.index(required[6])<block.index(required[8])<
             block.index(required[10])<block.rindex(required[11]) and
         block.count(b"debugPrint(")==1 and
         all(token not in block for token in
             (b".toString(",b"jsonEncode(settleError",b"jsonEncode(settleStack",
              b"cashTender",b"savedReceiptId",b"customer")),
         "offline_cash_path_observation_source_privacy_and_lifecycle")
    locale_start=runner.rindex(b"def run_locale(")
    locale_end=runner.index(b"\ndef bounded_time(",locale_start)
    locale=runner[locale_start:locale_end]
    need(locale.index(b"cash_path_observation=require_cash_path_observation(")<
             locale.index(b"report=parse_report(")<
             locale.index(b"record_completed_locale_evidence(") and
         locale.count(b'"cashPathObservation":cash_path_observation')==1 and
         runner.count(b'"schema":"supermega.flutter_drive_diagnostic.v6"')==3,
         "offline_cash_path_observation_runner_lifecycle")
    return 1

def child_failed_refusal(operation, exit_code, *, stdout=None, stderr=None):
    if operation is None: return Refuse("child_failed")
    child=child_failure_record(operation,exit_code)
    if operation=="avd_create" and stdout is not None and stderr is not None:
        child["avdDiagnostics"]=avd_create_diagnostics(stdout,stderr)
    if operation=="flutter_drive" and stdout is not None and stderr is not None:
        child["flutterDriveDiagnostics"]=flutter_drive_diagnostics(stdout,stderr)
    if operation=="flutter_build_qa_apk" and stdout is not None and stderr is not None:
        child["flutterApkBuildDiagnostics"]=flutter_apk_build_diagnostics(stdout,stderr)
    if operation in FLUTTER_WIDGET_OPERATIONS and stdout is not None and stderr is not None:
        child["flutterWidgetDiagnostics"]=flutter_widget_diagnostics(stdout,stderr)
    return Refuse("child_failed",child_failure=child)

def emulator_process_refusal(exit_code):
    child=child_failure_record("emulator_process",exit_code)
    return Refuse("child_failed",child_failure=child,
                  primary_failure={"kind":"child_exit",**child})

def validate_emulator_exit_diagnostic(diagnostic):
    need(type(diagnostic) is dict and set(diagnostic)=={
           "schema","captureScope","captureState","signals","rawOutputIncluded"}
         and diagnostic.get("schema")=="supermega.emulator_exit_diagnostic.v2"
         and diagnostic.get("captureScope")=="stdout_stderr"
         and diagnostic.get("captureState") in ("empty","complete","truncated")
         and diagnostic.get("rawOutputIncluded") is False,
         "emulator_exit_diagnostic_invalid")
    signals=diagnostic.get("signals")
    allowed=(*EMULATOR_STDERR_SIGNAL_ORDER,"empty","unclassified")
    need(type(signals) is list and 1<=len(signals)<=len(EMULATOR_STDERR_SIGNAL_ORDER)
         and len(signals)==len(set(signals)) and all(signal in allowed for signal in signals)
         and signals==[signal for signal in allowed if signal in signals]
         and ((diagnostic["captureState"]=="empty" and signals==["empty"])
              or (diagnostic["captureState"]!="empty" and
                  "empty" not in signals and
                  (signals==["unclassified"] or "unclassified" not in signals))),
         "emulator_exit_diagnostic_invalid")
    return diagnostic

def enrich_emulator_process_refusal(error,diagnostic):
    if (not isinstance(error,Refuse) or str(error)!="child_failed" or
        type(error.child_failure) is not dict or
        error.child_failure.get("operation")!="emulator_process" or
        error.child_failure.get("exitCode")!=1):
        return error
    validate_emulator_exit_diagnostic(diagnostic)
    child=dict(error.child_failure)
    child["emulatorExitDiagnostics"]={
        **diagnostic,"signals":list(diagnostic["signals"])}
    return Refuse(str(error),child_failure=child,
                  child_diagnostics=error.child_diagnostics,
                  primary_failure=(dict(error.primary_failure)
                    if error.primary_failure is not None else None),
                  cleanup_failure_stages=error.cleanup_failure_stages)

def captured_child_diagnostics(operation,stdout,stderr):
    if operation=="avd_create":
        return {"operation":operation,
                "avdDiagnostics":avd_create_diagnostics(stdout,stderr)}
    if operation=="flutter_drive":
        return {"operation":operation,
                "flutterDriveDiagnostics":flutter_drive_diagnostics(stdout,stderr)}
    if operation=="flutter_build_qa_apk":
        return {"operation":operation,
                "flutterApkBuildDiagnostics":flutter_apk_build_diagnostics(
                    stdout,stderr)}
    if operation in FLUTTER_WIDGET_OPERATIONS:
        return {"operation":operation,
                "flutterWidgetDiagnostics":flutter_widget_diagnostics(stdout,stderr)}
    return None

def child_timeout_refusal(operation,stdout=b"",stderr=b""):
    primary=primary_failure_facts(Refuse("child_timeout"),operation=operation)
    return Refuse("child_timeout",primary_failure=primary,
                  child_diagnostics=captured_child_diagnostics(
                      operation,stdout,stderr))

def libpulse_query_state(raw):
    expected=("ii \t"+PULSE).encode("ascii")
    if raw==expected: return "installed_exact"
    if raw in (b"",b"un \t"): return "absent"
    return "invalid"
def output_record(status, **facts):
    return {"schema":"supermega.first_sale_instrumented_qa.v2",
            "status":status, **FALSE, **facts}

def output(status, **facts):
    print(json.dumps(output_record(status,**facts),sort_keys=True,
                     separators=(",",":")))

def locale_progress_classification(progress,locale_order):
    expected=list(locale_order)
    if (tuple(locale_order) not in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER)
        or type(progress) is not dict):
        return "progress_invalid"
    completed=progress.get("completedLocales")
    attempted=progress.get("attemptedLocales")
    current=progress.get("currentLocale")
    phase=progress.get("phase")
    if (type(completed) is not list or type(attempted) is not list
        or any(type(value) is not str for value in (*completed,*attempted))
        or completed!=expected[:len(completed)]
        or attempted!=expected[:len(attempted)]
        or len(completed)>len(attempted)
        or attempted[:len(completed)]!=completed
        or phase not in INTERNAL_FAILURE_PHASES):
        return "progress_invalid"
    if current is None:
        if completed==[] and attempted==[]:
            classification="setup_failed"
        elif completed==expected[:1] and attempted==expected[:1]:
            classification="between_locales_failed"
        elif (completed==expected and attempted==expected
              and phase=="locale_complete"):
            classification="both_locales_completed"
        else:
            return "progress_invalid"
    else:
        if (len(completed)>=len(expected) or current!=expected[len(completed)]
            or attempted not in (completed,completed+[current])):
            return "progress_invalid"
        classification=("first_locale_failed" if not completed
                        else "second_locale_failed")
    if progress.get("cleanupProven") is not True:
        return "cleanup_unproven"
    return classification

def progress_execution_state(progress,locale_order):
    attempted=progress.get("attemptedLocales",[])
    completed=progress.get("completedLocales",[])
    if not attempted: return "not_started"
    if completed==list(locale_order): return "completed"
    if progress.get("phase")=="test_running": return "possible"
    return "partial"

def diagnostic_record(status, **facts):
    progress=facts.get("runProgress")
    classification=locale_progress_classification(
        progress,DIAGNOSTIC_LOCALE_ORDER)
    return {
      "schema":"supermega.first_sale_locale_order_diagnostic.v1",
      "status":status,**facts,**FALSE,
      "diagnosticOnly":True,"acceptanceEvaluated":False,
      "firstSaleAccepted":False,
      "localeOrder":list(DIAGNOSTIC_LOCALE_ORDER),
      "classification":classification,
    }

def diagnostic_output(status, **facts):
    print(json.dumps(diagnostic_record(status,**facts),sort_keys=True,
                     separators=(",",":")))
def file_sha(path):
    h=hashlib.sha256()
    with open(path,"rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""): h.update(b)
    return h.hexdigest()
def stop_group(p, stage="child_process_group_stop"):
    try:
        pg=p.pid
        try: os.killpg(pg,signal.SIGTERM)
        except ProcessLookupError: pass
        try: p.wait(timeout=5)
        except subprocess.TimeoutExpired:
            try: os.killpg(pg,signal.SIGKILL)
            except ProcessLookupError: pass
            p.wait(timeout=5)
        end=time.monotonic()+5
        while True:
            try: os.killpg(pg,0)
            except ProcessLookupError: return
            except PermissionError: pass
            if time.monotonic()>=end: break
            try: os.killpg(pg,signal.SIGKILL)
            except ProcessLookupError: return
            time.sleep(.05)
        raise Refuse("owned_process_group_remains")
    except BaseException:
        record_cleanup_failure(stage,process_uncertain=True)
        raise

def finalize_owned_emulator(proc,stderr_collector,primary_error):
    """Stop the owned group, prove stderr EOF, then attach only fixed hints."""
    cleanup_ok=True
    original_error=primary_error
    try: stop_group(proc,"emulator_process_group_stop")
    except BaseException as error:
        cleanup_ok=False
        if is_runner_cancellation(error) and original_error is None:
            primary_error=original_error=error
    if stderr_collector is None:
        record_cleanup_failure("emulator_stderr_collector_stop")
        return False,primary_error
    try:
        collector_ok,diagnostic=stderr_collector.finish()
        if not collector_ok or diagnostic is None:
            record_cleanup_failure("emulator_stderr_collector_stop")
            return False,original_error
        if not stderr_collector.close_finished_stream():
            record_cleanup_failure("emulator_stderr_collector_stop")
            return False,original_error
        if primary_error is not None:
            primary_error=enrich_emulator_process_refusal(primary_error,diagnostic)
    except BaseException as error:
        record_cleanup_failure("emulator_stderr_collector_stop")
        if is_runner_cancellation(error) and original_error is None:
            original_error=error
        return False,original_error
    return cleanup_ok,primary_error

TABLET_ROTATION_PREFIX=b"SUPERMEGA_TABLET_ROTATE"
TABLET_ROTATION_STAGES=((b"setup_portrait",1),(b"basket_landscape",0))

class TabletRotationController:
    """Two fixed rotations on this run's disposable, natural-landscape tablet."""
    def __init__(self,adb,serial,root,env,display):
        need(serial=="emulator-5554" and type(display) is dict and
             display=={"physicalWidth":2560,"physicalHeight":1600,
                       "densityDpi":320,"fontScale":1.3},
             "tablet_user_rotation_profile_invalid")
        self.adb=str(adb); self.serial=serial; self.root=root; self.env=env
        self.pending={"stdout":bytearray(),"stderr":bytearray()}
        self.completed=[]

    def feed(self,channel,chunk,deadline,*,owned_child,arm_setup_deadline=None):
        need(channel in ("stdout","stderr") and type(chunk) is bytes and
             (arm_setup_deadline is None or callable(arm_setup_deadline)),
             "tablet_rotation_stream_invalid")
        pending=self.pending[channel]
        pending.extend(chunk)
        need(len(pending)<=OUTPUT_LIMIT,"tablet_rotation_stream_limit")
        updated_deadline=None
        while b"\n" in pending:
            line,_,rest=pending.partition(b"\n")
            pending[:]=rest
            candidate=self._line(channel,bytes(line).removesuffix(b"\r"),deadline,
                                 owned_child,arm_setup_deadline)
            if candidate is not None:
                deadline=candidate; updated_deadline=candidate
        return updated_deadline

    def _line(self,channel,line,deadline,owned_child,arm_setup_deadline):
        if TABLET_ROTATION_PREFIX not in line: return
        need(channel=="stdout","tablet_rotation_wrong_channel")
        need(owned_child.poll() is None,"tablet_rotation_child_not_running")
        # Flutter forwards app debugPrint through its fixed logcat prefix.
        # Child text selects only one of these two literals, never command args.
        match=re.fullmatch(rb"(?:I/flutter\s*\(\s*[0-9]+\): )?"
                           rb"SUPERMEGA_TABLET_ROTATE_V1:(setup_portrait|basket_landscape)",line)
        need(match is not None,"tablet_rotation_marker_invalid")
        index=len(self.completed)
        need(index<len(TABLET_ROTATION_STAGES) and
             match.group(1)==TABLET_ROTATION_STAGES[index][0],
             "tablet_rotation_marker_order")
        stage,rotation=TABLET_ROTATION_STAGES[index]
        updated_deadline=None
        if stage==b"setup_portrait" and arm_setup_deadline is not None:
            updated_deadline=arm_setup_deadline(deadline)
            need(type(updated_deadline) in (int,float) and
                 math.isfinite(updated_deadline),"tablet_rotation_deadline_invalid")
            deadline=updated_deadline
        command=[self.adb,"-s",self.serial,"shell","wm","user-rotation"]
        setter=run([*command,"lock",str(rotation)],self.root,self.env,
                   bounded_time(deadline,5),True,operation="adb_lock_user_rotation")
        need(type(setter) is bytes and len(setter)<=128 and not setter.strip(),
             "tablet_rotation_setter_output_invalid")
        need(owned_child.poll() is None,"tablet_rotation_child_not_running")
        readback=run(command,self.root,self.env,bounded_time(deadline,5),True,
                     operation="adb_read_user_rotation")
        need(type(readback) is bytes and len(readback)<=32 and
             readback.strip()==b"lock "+str(rotation).encode("ascii"),
             "tablet_rotation_readback_mismatch")
        need(owned_child.poll() is None,"tablet_rotation_child_not_running")
        self.completed.append({"stage":stage.decode("ascii"),"rotation":rotation,
                               "readbackVerified":True})
        RUN_PROGRESS["tabletUserRotation"]=[dict(row) for row in self.completed]
        return updated_deadline

    def finish(self,deadline):
        for channel,pending in self.pending.items():
            if pending:
                need(TABLET_ROTATION_PREFIX not in pending,
                     "tablet_rotation_marker_unterminated")
                pending.clear()
        need(len(self.completed)==2,"tablet_rotation_markers_missing")
        return [dict(row) for row in self.completed]

def advance_flutter_drive_deadline(current_deadline,job_deadline,stage,armed,now):
    need(stage=="setup_portrait" and type(armed) is bool and
         type(current_deadline) in (int,float) and type(job_deadline) in (int,float) and
         type(now) in (int,float) and all(math.isfinite(value) for value in
           (current_deadline,job_deadline,now)) and
         current_deadline<=job_deadline,"flutter_drive_deadline_policy_invalid")
    if armed: return current_deadline,True
    need(now<current_deadline and now<job_deadline,
         "flutter_drive_deadline_expired")
    return min(job_deadline,now+FLUTTER_DRIVE_POST_MARKER_REPORT_SECONDS),True

def run_tablet_user_rotation_tests():
    saved_run=globals()["run"]; saved_progress=dict(RUN_PROGRESS)
    calls=[]; cases=0; failure_mode=None
    display={"physicalWidth":2560,"physicalHeight":1600,"densityDpi":320,"fontScale":1.3}
    class LiveChild:
        def poll(self): return None
    class ExitedChild:
        def poll(self): return 0
    live_child=LiveChild()
    def make(): return TabletRotationController(Path("/fixed/adb"),"emulator-5554",Path("/fixed/repo"),{},dict(display))
    def fake_run(argv,cwd,env,timeout,capture=False,*,operation=None):
        calls.append((list(argv),operation,timeout,capture))
        need(argv[:6]==["/fixed/adb","-s","emulator-5554","shell","wm","user-rotation"]
             and 0<timeout<=5 and capture,"offline_rotation_fixed_command")
        if operation=="adb_lock_user_rotation":
            need(argv[6:] in (["lock","1"],["lock","0"]),"offline_rotation_fixed_setter")
            if failure_mode=="setter_error": raise Refuse("synthetic_setter_failure")
            return b"unexpected" if failure_mode=="setter_output" else b""
        need(operation=="adb_read_user_rotation" and len(argv)==6,"offline_rotation_fixed_query")
        if failure_mode=="query_error": raise Refuse("synthetic_query_failure")
        value=b"lock "+calls[-2][0][-1].encode("ascii")+b"\n"
        return {"free":b"free\n","wrong":b"lock 3\n","extra":value+b"private", "duplicate":value+value,
                "oversize":b"x"*33,"binary":b"\xff","type":"lock 1"}.get(failure_mode,value)
    def reject(action,reason):
        nonlocal cases
        try: action()
        except Refuse as error: need(str(error)==reason,"offline_rotation_wrong_reason")
        else: raise Refuse("offline_rotation_expected_refusal")
        cases+=1
    try:
        globals()["run"]=fake_run
        marker=b"SUPERMEGA_TABLET_ROTATE_V1:setup_portrait\n"
        landscape=b"I/flutter (123): SUPERMEGA_TABLET_ROTATE_V1:basket_landscape\r\n"
        # All stdout split positions, including split marker/version/stage/newline.
        for split in range(len(marker)+1):
            calls.clear(); controller=make(); deadline=time.monotonic()+30
            controller.feed("stdout",marker[:split],deadline,owned_child=live_child)
            controller.feed("stdout",marker[split:],deadline,owned_child=live_child)
            for byte in landscape: controller.feed("stdout",bytes((byte,)),deadline,owned_child=live_child)
            result=controller.finish(deadline)
            need([r["rotation"] for r in result]==[1,0] and len(calls)==4,
                 "offline_rotation_split_marker")
            cases+=1
        calls.clear(); controller=make(); deadline=time.monotonic()+30
        controller.feed("stdout",b"x"*8192+b"\nordinary\n"+marker+landscape,deadline,owned_child=live_child)
        controller.feed("stderr",b"ordinary stderr\n",deadline,owned_child=live_child)
        need(len(controller.finish(deadline))==2 and len(calls)==4,"offline_rotation_final_line")
        cases+=1
        current,armed=advance_flutter_drive_deadline(
          100.0,1000.0,"setup_portrait",False,20.0)
        need((current,armed)==(410.0,True),"offline_drive_deadline_post_launch_invalid")
        cases+=1
        current,armed=advance_flutter_drive_deadline(
          current,1000.0,"setup_portrait",armed,30.0)
        need((current,armed)==(410.0,True),"offline_drive_deadline_rearmed")
        cases+=1
        current,armed=advance_flutter_drive_deadline(
          100.0,200.0,"setup_portrait",False,20.0)
        need((current,armed)==(200.0,True),"offline_drive_deadline_global_cap_lost")
        cases+=1
        reject(lambda:advance_flutter_drive_deadline(
                 100.0,1000.0,"private",False,20.0),
               "flutter_drive_deadline_policy_invalid")
        reject(lambda:advance_flutter_drive_deadline(
                 100.0,1000.0,"setup_portrait",False,100.0),
               "flutter_drive_deadline_expired")
        reject(lambda:advance_flutter_drive_deadline(
                 100.0,120.0,"setup_portrait",False,150.0),
               "flutter_drive_deadline_expired")
        calls.clear(); controller=make()
        renewed=time.monotonic()+30
        observed=controller.feed("stdout",marker,time.monotonic()-1,
          owned_child=live_child,arm_setup_deadline=lambda _old:renewed)
        need(observed==renewed and len(calls)==2 and controller.completed==[
          {"stage":"setup_portrait","rotation":1,"readbackVerified":True}],
          "offline_drive_deadline_not_armed_before_rotation")
        cases+=1
        for fragment in (marker.rstrip(),marker+landscape.rstrip()):
            calls.clear(); controller=make(); controller.feed("stdout",fragment,deadline,owned_child=live_child)
            count=len(calls)
            reject(lambda:controller.finish(deadline),"tablet_rotation_marker_unterminated")
            need(len(calls)==count,"offline_rotation_no_eof_commands")
        calls.clear(); controller=make()
        reject(lambda:controller.feed("stdout",marker,deadline,owned_child=ExitedChild()),"tablet_rotation_child_not_running")
        need(not calls,"offline_rotation_no_post_exit_commands")
        for after in (1,2):
            class ExitsDuringRotation:
                def poll(self): return 0 if len(calls)>=after else None
            calls.clear(); controller=make()
            reject(lambda:controller.feed("stdout",marker,deadline,owned_child=ExitsDuringRotation()),
                   "tablet_rotation_child_not_running")
            need(len(calls)==after and not controller.completed,"offline_rotation_exit_during_commands")
        for bad in (b"SUPERMEGA_TABLET_ROTATE_V2:setup_portrait",b"SUPERMEGA_TABLET_ROTATE_V1:unknown",
                    marker.rstrip()+b" --shell",b"prefix "+marker.rstrip(),marker.rstrip()+b" ",
                    b"\x1b[0m"+marker.rstrip()):
            calls.clear(); controller=make()
            reject(lambda:controller.feed("stdout",bad+b"\n",deadline,owned_child=live_child),"tablet_rotation_marker_invalid")
            need(not calls,"offline_rotation_invalid_no_command")
        for bad_channel in ("stderr",):
            calls.clear(); controller=make()
            reject(lambda:controller.feed(bad_channel,marker,deadline,owned_child=live_child),"tablet_rotation_wrong_channel")
            need(not calls,"offline_rotation_channel_no_command")
        for initial in (b"",marker,marker+landscape):
            calls.clear(); controller=make(); controller.feed("stdout",initial,deadline,owned_child=live_child)
            invalid=landscape if not initial else marker
            count=len(calls)
            reject(lambda:controller.feed("stdout",invalid,deadline,owned_child=live_child),"tablet_rotation_marker_order")
            need(len(calls)==count,"offline_rotation_order_no_extra_command")
        for initial in (b"",marker):
            calls.clear(); controller=make(); controller.feed("stdout",initial,deadline,owned_child=live_child)
            reject(lambda:controller.finish(deadline),"tablet_rotation_markers_missing")
        for mode,reason in (("setter_error","synthetic_setter_failure"),("setter_output","tablet_rotation_setter_output_invalid"),
                            ("query_error","synthetic_query_failure"),("free","tablet_rotation_readback_mismatch"),
                            ("wrong","tablet_rotation_readback_mismatch"),("extra","tablet_rotation_readback_mismatch"),
                            ("duplicate","tablet_rotation_readback_mismatch"),("oversize","tablet_rotation_readback_mismatch"),
                            ("binary","tablet_rotation_readback_mismatch"),("type","tablet_rotation_readback_mismatch")):
            calls.clear(); controller=make(); failure_mode=mode
            reject(lambda:controller.feed("stdout",marker,deadline,owned_child=live_child),reason)
            need(not controller.completed and len(calls)<3,"offline_rotation_failed_not_completed")
        failure_mode=None
        for invalid_display in ({**display,"physicalWidth":1600,"physicalHeight":2560},
                                {**display,"densityDpi":240},{**display,"fontScale":1.0},
                                {**display,"physicalWidth":2561},{**display,"extra":True}):
            reject(lambda:TabletRotationController(Path("/fixed/adb"),"emulator-5554",Path("/fixed/repo"),{},invalid_display),
                   "tablet_user_rotation_profile_invalid")
        reject(lambda:TabletRotationController(Path("/fixed/adb"),"physical-device",Path("/fixed/repo"),{},display),
               "tablet_user_rotation_profile_invalid")
        controller=make()
        reject(lambda:controller.feed("stdout","private",deadline,owned_child=live_child),"tablet_rotation_stream_invalid")
        reject(lambda:controller.feed("other",marker,deadline,owned_child=live_child),"tablet_rotation_stream_invalid")
        reject(lambda:controller.feed("stdout",b"x"*(OUTPUT_LIMIT+1),deadline,owned_child=live_child),"tablet_rotation_stream_limit")
        reject(lambda:saved_run(["never-spawn"],Path("."),{},tablet_rotation=controller),
               "tablet_rotation_controller_invalid")
        return cases
    finally:
        globals()["run"]=saved_run
        RUN_PROGRESS.clear(); RUN_PROGRESS.update(saved_progress)

def run(argv,cwd,env,timeout=60,capture=False,input_data=None,accepted=(0,),capture_pair=False,operation=None,tablet_rotation=None,flutter_drive_deadline_cap=None):
    if tablet_rotation is not None:
        need(type(tablet_rotation) is TabletRotationController and operation=="flutter_drive"
             and capture and capture_pair,"tablet_rotation_controller_invalid")
    if flutter_drive_deadline_cap is not None:
        need(tablet_rotation is not None and operation=="flutter_drive" and
             type(flutter_drive_deadline_cap) in (int,float) and
             math.isfinite(flutter_drive_deadline_cap),
             "flutter_drive_deadline_policy_invalid")
    if operation is not None:
        need(type(operation) is str and operation in CHILD_DIAGNOSTIC_OPERATIONS,
             "child_operation_invalid")
    capture=(capture or operation in ("avd_create","flutter_build_qa_apk") or
             operation in FLUTTER_WIDGET_OPERATIONS)
    started=time.monotonic(); deadline=started+timeout; post_launch_armed=False
    if flutter_drive_deadline_cap is not None:
        deadline=min(deadline,flutter_drive_deadline_cap)
        need(deadline>started,"flutter_drive_deadline_policy_invalid")
    p=subprocess.Popen(argv,cwd=str(cwd),env=env,
      stdin=subprocess.PIPE if input_data is not None else subprocess.DEVNULL,
      stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
      stderr=subprocess.PIPE if capture else subprocess.DEVNULL,
      start_new_session=True,close_fds=True)
    out=bytearray(); err=bytearray(); total=0
    if flutter_drive_deadline_cap is not None:
        RUN_PROGRESS["flutterDriveDeadlinePhase"]="pre_launch"
    stopped=False; cleanup_failed=False; cleanup_exception=None; process_completed=False
    def arm_setup_deadline(current_deadline):
        nonlocal post_launch_armed
        current_deadline,post_launch_armed=advance_flutter_drive_deadline(
          current_deadline,flutter_drive_deadline_cap,"setup_portrait",
          post_launch_armed,time.monotonic())
        RUN_PROGRESS["flutterDriveDeadlinePhase"]="post_launch"
        return current_deadline
    def cleanup():
        nonlocal stopped,cleanup_failed,cleanup_exception
        if stopped: return
        stopped=True
        try: stop_group(p,"child_process_group_stop")
        except BaseException as error:
            cleanup_failed=True
            cleanup_exception=error
            record_cleanup_failure("child_process_group_stop",process_uncertain=True)
            raise
    try:
        if input_data is not None:
            try:
                p.stdin.write(input_data); p.stdin.flush()
            except BrokenPipeError:
                pass
            finally:
                p.stdin.close()
        if capture:
            with selectors.DefaultSelector() as sel:
                for stream,target in ((p.stdout,out),(p.stderr,err)):
                    os.set_blocking(stream.fileno(),False)
                    sel.register(stream,selectors.EVENT_READ,target)
                while sel.get_map() or p.poll() is None:
                    remaining=deadline-time.monotonic()
                    if remaining<=0: raise subprocess.TimeoutExpired(argv,timeout)
                    for key,_ in sel.select(min(remaining,0.2)):
                        try: chunk=os.read(key.fd,65536)
                        except BlockingIOError: continue
                        if not chunk:
                            sel.unregister(key.fileobj); key.fileobj.close(); continue
                        total+=len(chunk)
                        if total>OUTPUT_LIMIT:
                            primary=Refuse("child_output_limit",
                              child_diagnostics=captured_child_diagnostics(
                                operation,bytes(out),bytes(err)))
                            try: cleanup()
                            except BaseException:
                                raise cleanup_failure_refusal(primary,operation=operation) from None
                            raise primary
                        key.data.extend(chunk)
                        if tablet_rotation is not None:
                            updated_deadline=tablet_rotation.feed(
                              "stdout" if key.data is out else "stderr",chunk,deadline,
                              owned_child=p,
                              arm_setup_deadline=(arm_setup_deadline
                                if flutter_drive_deadline_cap is not None else None))
                            if updated_deadline is not None: deadline=updated_deadline
            p.wait(timeout=max(0.1,deadline-time.monotonic()))
        else:
            p.wait(timeout=max(0.1,deadline-time.monotonic()))
        process_completed=True
        cleanup()
    except subprocess.TimeoutExpired:
        if cleanup_failed:
            if process_completed and p.returncode not in accepted:
                primary=child_failed_refusal(operation,p.returncode,
                    stdout=bytes(out),stderr=bytes(err))
                raise cleanup_failure_refusal(primary,operation=operation) from None
            primary=(None if process_completed else
                     child_timeout_refusal(operation,bytes(out),bytes(err)))
            diagnostics=(captured_child_diagnostics(operation,bytes(out),bytes(err))
                         if process_completed else None)
            raise cleanup_failure_refusal(primary,operation=operation,
                child_exit_code=p.returncode if process_completed else None,
                child_diagnostics=diagnostics) from None
        primary=child_timeout_refusal(operation,bytes(out),bytes(err))
        try: cleanup()
        except BaseException:
            raise cleanup_failure_refusal(primary,operation=operation) from None
        raise primary from None
    except BaseException as error:
        try: cleanup()
        except BaseException: pass
        if cleanup_failed:
            if process_completed and error is cleanup_exception:
                if p.returncode not in accepted:
                    primary=child_failed_refusal(operation,p.returncode,
                        stdout=bytes(out),stderr=bytes(err))
                    raise cleanup_failure_refusal(primary,operation=operation) from None
                raise cleanup_failure_refusal(None,operation=operation,
                    child_exit_code=p.returncode) from None
            raise cleanup_failure_refusal(error,operation=operation) from None
        raise
    finally:
        for stream in (p.stdin,p.stdout,p.stderr):
            if stream is not None and not stream.closed: stream.close()
    if p.returncode not in accepted:
        raise child_failed_refusal(operation,p.returncode,stdout=bytes(out),stderr=bytes(err))
    if tablet_rotation is not None: tablet_rotation.finish(deadline)
    if capture_pair: return bytes(out),bytes(err)
    return bytes(out) if capture else b""

def run_flutter_widget_diagnostic_tests():
    # Pure sanitizer/routing checks; no child, Flutter, SDK, app or network.
    cases=0
    private_raw=(
        b"TestFailure access_token=PRIVATE_SECRET\n"
        b"Actual: _HitTestableWidgetFinder:<Found 0 widgets>\n"
        b"file:///private/repo/mobile/shop_pos/test/widget_test_support.dart:9583:15\n"
        b"Some tests failed. receipt=PRIVATE_RECEIPT"
    )
    expected=flutter_widget_diagnostics(private_raw,b"")
    need(expected=={
          "schema":"supermega.flutter_widget_diagnostic.v1",
          "stdoutBytes":len(private_raw),"stderrBytes":0,
          "signals":["flutter_test_failure","flutter_some_tests_failed",
                     "widget_not_hit_testable"],
          "sourceLocations":[{"source":"widget_test_support","line":9583,
                              "column":15}],
          "rawOutputIncluded":False},
         "offline_widget_diagnostic_shape_invalid")
    encoded=json.dumps(expected)
    need(all(token not in encoded for token in
             ("PRIVATE_SECRET","PRIVATE_RECEIPT","/private","widget_test_support.dart")),
         "offline_widget_diagnostic_private_detail_leaked")
    cases+=1
    flex_raw=(b"A RenderFlex overflowed by 48 pixels on the right.\n"
              b"file:///private/mobile/shop_pos/lib/main.dart:3138:20")
    flex=flutter_widget_diagnostics(b"",flex_raw)
    need(flex["signals"]==["flutter_render_flex_overflow"] and
         flex["sourceLocations"]==[{"source":"main","line":3138,"column":20}],
         "offline_widget_diagnostic_flex_shape_invalid")
    cases+=1
    unknown=flutter_widget_diagnostics(b"PRIVATE_UNKNOWN",b"")
    need(unknown["signals"]==["unclassified"] and
         unknown["sourceLocations"]==[] and
         "PRIVATE_UNKNOWN" not in json.dumps(unknown),
         "offline_widget_diagnostic_unknown_leaked")
    cases+=1
    exact=(private_raw+b"x"*(OUTPUT_LIMIT-len(private_raw)))
    for stdout,stderr in ((exact,b""),(b"",exact),
                          (exact[:OUTPUT_LIMIT//2],exact[OUTPUT_LIMIT//2:])):
        diagnostic=flutter_widget_diagnostics(stdout,stderr)
        need(diagnostic["stdoutBytes"]+diagnostic["stderrBytes"]==OUTPUT_LIMIT and
             "flutter_test_failure" in diagnostic["signals"] and
             diagnostic["rawOutputIncluded"] is False and
             len(json.dumps(diagnostic))<2048,
             "offline_widget_diagnostic_exact_limit_invalid")
        cases+=1
    try: flutter_widget_diagnostics(b"x"*(OUTPUT_LIMIT+1),b"")
    except Refuse as error:
        need(str(error)=="flutter_widget_diagnostic_output_invalid",
             "offline_widget_diagnostic_overlimit_wrong_reason")
    else: raise Refuse("offline_widget_diagnostic_overlimit_expected_refusal")
    cases+=1
    refusal=child_failed_refusal("flutter_widget_preflight",23,
                                 stdout=private_raw,stderr=b"")
    need(str(refusal)=="child_failed" and refusal.child_failure=={
          "operation":"flutter_widget_preflight","exitCode":23,
          "flutterWidgetDiagnostics":expected},
         "offline_widget_diagnostic_child_failure_invalid")
    cases+=1
    need(captured_child_diagnostics("flutter_widget_preflight",private_raw,b"")=={
          "operation":"flutter_widget_preflight",
          "flutterWidgetDiagnostics":expected} and
         captured_child_diagnostics("dart_format_check",private_raw,b"") is None,
         "offline_widget_diagnostic_routing_invalid")
    cases+=1
    return cases

def run_flutter_apk_build_diagnostic_tests():
    # Pure sanitizer/routing checks; no Flutter, Gradle, SDK, app or network.
    cases=0
    private=b" PRIVATE_TOKEN=/private/customer/receipt-123"
    fixtures=(
        (b"integration_test/first_sale_persistence_test.dart:7:3 Error: compile\n"+private,
         b"Gradle task assembleQaDebug failed","test_target_compile",
         ["gradle_task_footer"]),
        (b"",b"Could not resolve all files for configuration ':app:qaDebugRuntimeClasspath'. "
         b"Gradle task assembleQaDebug failed"+private,"dependency",
         ["gradle_task_footer"]),
        (b"",b"SDK location not found. Gradle task assembleQaDebug failed"+private,
         "android_sdk_location",["android_sdk_location","gradle_task_footer"]),
        (b"",b"Failed to find target with hash string. Gradle task assembleQaDebug failed"+private,
         "android_sdk_target",["android_sdk_target","gradle_task_footer"]),
        (b"",b"Android licenses not accepted. Gradle task assembleQaDebug failed"+private,
         "android_sdk_license",["android_sdk_license","gradle_task_footer"]),
        (b"",b"Minimum supported Gradle version is 9. Gradle task assembleQaDebug failed"+private,
         "gradle_toolchain",["gradle_toolchain","gradle_task_footer"]),
        (b"",b"A problem occurred configuring project ':app'. Gradle task assembleQaDebug failed"+private,
         "gradle_configuration",["gradle_configuration","gradle_task_footer"]),
        (b"",b"Execution failed for task ':app:compileFlutterBuildQaDebug'. "
         b"Gradle task assembleQaDebug failed"+private,"flutter_compile_task",
         ["flutter_compile_task","gradle_task_footer"]),
        (b"",b"Manifest merger failed. Gradle task assembleQaDebug failed"+private,
         "android_manifest",["android_manifest","gradle_task_footer"]),
        (b"",b"Execution failed for task ':app:packageQaDebug'. "
         b"Gradle task assembleQaDebug failed"+private,"android_packaging",
         ["android_packaging","gradle_task_footer"]),
        (b"",b"No space left on device. Gradle task assembleQaDebug failed"+private,
         "runner_storage",["runner_storage","gradle_task_footer"]),
        (b"",b"Received status code 429 from server: Too Many Requests. "
         b"Could not resolve all dependencies for configuration 'classpath'. "
         b"A problem occurred configuring project ':gradle'. "
         b"Gradle task assembleQaDebug failed"+private,
         "dependency_repository_throttled",
         ["dependency_repository_throttled","gradle_configuration",
          "gradle_task_footer"]),
        (b"",b"Gradle task assembleQaDebug failed"+private,
         "gradle_task_footer",["gradle_task_footer"]),
        (b"private unrecognized failure"+private,b"","unknown",[]),
    )
    for stdout,stderr,category,signals in fixtures:
        diagnostic=flutter_apk_build_diagnostics(stdout,stderr)
        need(diagnostic=={
            "schema":"supermega.flutter_apk_build_diagnostic.v2",
            "stdoutBytes":len(stdout),"stderrBytes":len(stderr),
            "category":category,"signals":signals,"rawOutputIncluded":False,
        } and all(value not in json.dumps(diagnostic) for value in
                  ("PRIVATE_TOKEN","receipt-123","/private")),
             "offline_flutter_apk_build_diagnostic_shape_invalid")
        cases+=1
    for near_match in (
        b"SDK location found",b"Compilation succeeded",
        b"Resolved all files for configuration",
        b"Error: unrelated without an allowlisted test target",
        b"Received status code 429 from server: request complete",
        b"HTTP 429 request complete",
    ):
        need(flutter_apk_build_diagnostics(near_match,b"")["category"]=="unknown",
             "offline_flutter_apk_build_diagnostic_near_match_invalid")
        cases+=1
    exact=b"x"*OUTPUT_LIMIT
    need(flutter_apk_build_diagnostics(exact,b"")["category"]=="unknown" and
         flutter_apk_build_diagnostics(
             exact[:OUTPUT_LIMIT//2],exact[OUTPUT_LIMIT//2:]
         )["stdoutBytes"]==OUTPUT_LIMIT//2,
         "offline_flutter_apk_build_diagnostic_exact_limit_invalid")
    cases+=1
    try: flutter_apk_build_diagnostics(b"x"*(OUTPUT_LIMIT+1),b"")
    except Refuse as error:
        need(str(error)=="flutter_apk_build_diagnostic_output_invalid",
             "offline_flutter_apk_build_diagnostic_overlimit_wrong_reason")
    else: raise Refuse("offline_flutter_apk_build_diagnostic_overlimit_expected_refusal")
    cases+=1
    refusal=child_failed_refusal(
        "flutter_build_qa_apk",1,
        stdout=b"",stderr=b"Gradle task assembleQaDebug failed")
    expected=flutter_apk_build_diagnostics(
        b"",b"Gradle task assembleQaDebug failed")
    need(str(refusal)=="child_failed" and refusal.child_failure=={
        "operation":"flutter_build_qa_apk","exitCode":1,
        "flutterApkBuildDiagnostics":expected,
    } and captured_child_diagnostics(
        "flutter_build_qa_apk",b"",b"Gradle task assembleQaDebug failed")=={
            "operation":"flutter_build_qa_apk",
            "flutterApkBuildDiagnostics":expected,
        },"offline_flutter_apk_build_diagnostic_routing_invalid")
    cases+=1
    return cases

def run_child_diagnostic_process_tests():
    # Disposable Python children only; no SDK/AVD/app/network invocation.
    cases=0
    for operation,capture in (
        ("flutter_build_qa_apk",True),
        ("adb_installed_apk_size",True),
        ("adb_pull_installed_apk",False),
    ):
        result=run(
            [sys.executable,"-I","-S","-c","print('registered')"],
            Path.cwd(),{},5,capture=capture,operation=operation)
        need(result==(b"registered\n" if capture else b""),
             "offline_child_operation_registration_invalid")
        cases+=1
    build_message=(
        "integration_test/first_sale_persistence_test.dart:9:2 Error: "
        "PRIVATE_BUILD_VALUE")
    build_source=(
        "import sys;sys.stderr.write("+repr(build_message)+");sys.exit(1)")
    try:
        run([sys.executable,"-I","-S","-c",build_source],Path.cwd(),{},5,
            operation="flutter_build_qa_apk")
    except Refuse as error:
        diagnostic=error.child_failure.get("flutterApkBuildDiagnostics")
        need(str(error)=="child_failed" and
             error.child_failure.get("operation")=="flutter_build_qa_apk" and
             error.child_failure.get("exitCode")==1 and diagnostic=={
                 "schema":"supermega.flutter_apk_build_diagnostic.v2",
                 "stdoutBytes":0,"stderrBytes":len(build_message),
                 "category":"test_target_compile","signals":[],
                 "rawOutputIncluded":False,
             } and "PRIVATE_BUILD_VALUE" not in json.dumps(error.child_failure),
             "offline_flutter_apk_build_process_diagnostic_invalid")
    else: raise Refuse("offline_flutter_apk_build_process_expected_refusal")
    cases+=1
    saved_popen=subprocess.Popen
    spawn_calls=[]
    def unexpected_spawn(*args,**kwargs):
        spawn_calls.append((args,kwargs))
        raise AssertionError("unregistered child operation reached spawn")
    try:
        subprocess.Popen=unexpected_spawn
        try:
            run(["never-spawn"],Path.cwd(),{},5,
                operation="unregistered_operation")
        except Refuse as error:
            need(str(error)=="child_operation_invalid",
                 "offline_unregistered_child_operation_wrong_reason")
        else:
            raise Refuse("offline_unregistered_child_operation_accepted")
        need(spawn_calls==[],"offline_unregistered_child_operation_spawned")
    finally:
        subprocess.Popen=saved_popen
    cases+=1
    fixtures=(
        ("stderr", "Error: No device found matching --device private-device.","device_not_found"),
        ("stdout", "Error: Package path is not valid. private-path", "package_path_not_valid"),
        ("stderr", "unknown private diagnostic", "unclassified"),
    )
    for channel,message,expected in fixtures:
        child_source="import sys;sys."+channel+".write("+repr(message)+");sys.exit(7)"
        try:
            run([sys.executable,"-I","-S","-c",child_source],Path.cwd(),{},5,
                operation="avd_create")
        except Refuse as error:
            evidence=error.child_failure
            need(str(error)=="child_failed" and evidence is not None and
                 evidence["exitCode"]==7 and
                 evidence["avdDiagnostics"]["signals"]==[expected] and
                 evidence["avdDiagnostics"][channel+"Bytes"]==len(message.encode("ascii")) and
                 "private" not in json.dumps(evidence),
                 "offline_child_capture_refusal_invalid")
        else: raise Refuse("offline_child_capture_expected_refusal")
        cases+=1
    result=run([sys.executable,"-I","-S","-c","print('synthetic-success')"],
               Path.cwd(),{},5,operation="avd_create")
    need(result==b"synthetic-success\n","offline_child_capture_success_changed")
    cases+=1
    for operation,channel in (("dart_format_check","stdout"),
                              ("flutter_cart_height_preflight","stdout"),
                              ("flutter_task_rail_preflight","stderr"),
                              ("flutter_widget_preflight","stderr")):
        message=("TestFailure access_token=PRIVATE_SOURCE_PREFLIGHT\n"
                 "Actual: _HitTestableWidgetFinder:<Found 0 widgets>\n"
                 "file:///private/mobile/shop_pos/test/widget_test_support.dart:9583:15\n"
                 "Some tests failed."
                 if operation in FLUTTER_WIDGET_OPERATIONS else
                 "PRIVATE_SOURCE_PREFLIGHT")
        source=("import sys;sys."+channel+".write("+repr(message)+");sys.exit(23)")
        capture_options={} if operation in FLUTTER_WIDGET_OPERATIONS else {"capture":True}
        try:
            run([sys.executable,"-I","-S","-c",source],Path.cwd(),{},5,
                operation=operation,**capture_options)
        except Refuse as error:
            expected={"operation":operation,"exitCode":23}
            if operation in FLUTTER_WIDGET_OPERATIONS:
                expected["flutterWidgetDiagnostics"]=flutter_widget_diagnostics(
                    b"",message.encode("ascii"))
            need(str(error)=="child_failed" and error.child_failure==expected and
                 error.child_diagnostics is None and
                 "PRIVATE_SOURCE_PREFLIGHT" not in json.dumps(error.child_failure),
                 "offline_source_widget_preflight_output_leaked")
        else: raise Refuse("offline_source_widget_preflight_expected_failure")
        cases+=1
    return cases

def run_flutter_drive_deadline_process_tests():
    # Disposable Python children only; no Flutter, SDK, AVD, app, or network.
    saved_progress=dict(RUN_PROGRESS)
    saved_progress["cleanupFailureStages"]=list(
      RUN_PROGRESS.get("cleanupFailureStages",[]))
    cases=0
    marker=b"SUPERMEGA_TABLET_ROTATE_V1:setup_portrait\n"
    landscape=b"SUPERMEGA_TABLET_ROTATE_V1:basket_landscape\n"
    display={"physicalWidth":2560,"physicalHeight":1600,
             "densityDpi":320,"fontScale":1.3}
    def make_controller():
        controller=TabletRotationController(
          Path("/fixed/adb"),"emulator-5554",Path("/fixed/repo"),{},dict(display))
        pending=bytearray(); markers=(marker,landscape)
        def feed(channel,chunk,_deadline,*,owned_child,arm_setup_deadline=None):
            need(channel in ("stdout","stderr") and type(chunk) is bytes,
                 "offline_drive_deadline_stream_invalid")
            if channel!="stdout": return
            pending.extend(chunk)
            updated=None
            while b"\n" in pending:
                line,_,rest=pending.partition(b"\n"); pending[:]=rest
                if TABLET_ROTATION_PREFIX not in line: continue
                expected=markers[len(controller.completed)] if len(controller.completed)<2 else None
                need(expected is not None and line+b"\n"==expected,
                     "offline_drive_deadline_marker_order")
                need(owned_child.poll() is None,"offline_drive_deadline_child_exited")
                if not controller.completed:
                    updated=(arm_setup_deadline(_deadline)
                             if arm_setup_deadline is not None else None)
                controller.completed.append({
                  "stage":("setup_portrait" if len(controller.completed)==0 else
                           "basket_landscape"),
                  "rotation":(1 if len(controller.completed)==0 else 0),
                  "readbackVerified":True})
            return updated
        controller.feed=feed
        return controller
    def reset_progress():
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update({"currentLocale":"en","phase":"test_running",
          "attemptedLocales":["en"],"completedLocales":[],"cleanupProven":True,
          "cleanupFailureStages":[]})
    def child(marker_bytes,sleep_seconds,exit_code=0):
        source=("import sys,time;sys.stdout.buffer.write("+repr(marker_bytes)+
                ");sys.stdout.flush();time.sleep("+repr(sleep_seconds)+
                ");sys.exit("+repr(exit_code)+")")
        return [sys.executable,"-I","-S","-c",source]
    try:
        reset_progress()
        controller=make_controller(); cap=time.monotonic()+3
        try:
            run(child(marker,1.0,7),Path.cwd(),{},.75,capture=True,
                capture_pair=True,operation="flutter_drive",
                tablet_rotation=controller,flutter_drive_deadline_cap=cap)
        except Refuse as error:
            need(str(error)=="child_failed" and
                 error.child_failure["operation"]=="flutter_drive" and
                 error.child_failure["exitCode"]==7 and
                 RUN_PROGRESS.get("flutterDriveDeadlinePhase")=="post_launch" and
                 error.child_failure["flutterDriveDiagnostics"]["rawOutputIncluded"] is False,
                 "offline_drive_deadline_extended_child_failure_lost")
        else: raise Refuse("offline_drive_deadline_extended_failure_expected")
        cases+=1

        reset_progress(); controller=make_controller(); cap=time.monotonic()+3
        success_source=(
          "import sys,time;"
          "sys.stdout.buffer.write("+repr(marker)+");sys.stdout.flush();"
          "time.sleep(.25);"
          "sys.stdout.buffer.write("+repr(landscape)+");sys.stdout.flush();"
          "time.sleep(.05)")
        stdout,stderr=run(
          [sys.executable,"-I","-S","-c",success_source],Path.cwd(),{},.15,
          capture=True,capture_pair=True,operation="flutter_drive",
          tablet_rotation=controller,flutter_drive_deadline_cap=cap)
        need(stdout==marker+landscape and stderr==b"" and
             [row["stage"] for row in controller.completed]==
               ["setup_portrait","basket_landscape"] and
             RUN_PROGRESS.get("flutterDriveDeadlinePhase")=="post_launch" and
             RUN_PROGRESS["cleanupProven"] is True,
             "offline_drive_deadline_extended_success_invalid")
        cases+=1

        reset_progress(); controller=make_controller(); cap=time.monotonic()+3
        try:
            run(child(b"",.5),Path.cwd(),{},.15,capture=True,
                capture_pair=True,operation="flutter_drive",
                tablet_rotation=controller,flutter_drive_deadline_cap=cap)
        except Refuse as error:
            need(str(error)=="child_timeout" and
                 error.primary_failure=={"kind":"child_timeout",
                                         "operation":"flutter_drive"} and
                 error.child_diagnostics["operation"]=="flutter_drive" and
                 RUN_PROGRESS.get("flutterDriveDeadlinePhase")=="pre_launch" and
                 RUN_PROGRESS["cleanupProven"] is True,
                 "offline_drive_deadline_missing_marker_extended")
        else: raise Refuse("offline_drive_deadline_missing_marker_timeout_expected")
        cases+=1

        reset_progress(); controller=make_controller(); cap=time.monotonic()+3
        try:
            run(child(b"SUPERMEGA_TABLET_ROTATE_V1:private\n",.5),Path.cwd(),{},.15,
                capture=True,capture_pair=True,operation="flutter_drive",
                tablet_rotation=controller,flutter_drive_deadline_cap=cap)
        except Refuse as error:
            need(str(error)=="offline_drive_deadline_marker_order" and
                 RUN_PROGRESS.get("flutterDriveDeadlinePhase")=="pre_launch" and
                 RUN_PROGRESS["cleanupProven"] is True,
                 "offline_drive_deadline_malformed_marker_extended")
        else: raise Refuse("offline_drive_deadline_malformed_marker_refusal_expected")
        cases+=1

        reset_progress(); controller=make_controller(); cap=time.monotonic()+.5
        try:
            run(child(marker,1.0),Path.cwd(),{},.75,capture=True,
                capture_pair=True,operation="flutter_drive",
                tablet_rotation=controller,flutter_drive_deadline_cap=cap)
        except Refuse as error:
            need(str(error)=="child_timeout" and
                 error.primary_failure=={"kind":"child_timeout",
                                         "operation":"flutter_drive"} and
                 RUN_PROGRESS.get("flutterDriveDeadlinePhase")=="post_launch" and
                 RUN_PROGRESS["cleanupProven"] is True,
                 "offline_drive_deadline_global_cap_not_enforced")
        else: raise Refuse("offline_drive_deadline_global_cap_expected_timeout")
        cases+=1

        reset_progress(); controller=make_controller()
        saved_popen=subprocess.Popen; saved_monotonic=time.monotonic; spawned=[]
        try:
            time.monotonic=lambda:100.0
            subprocess.Popen=lambda *_args,**_kwargs:spawned.append(True)
            try:
                run(["never-spawn"],Path.cwd(),{},1,capture=True,
                    capture_pair=True,operation="flutter_drive",
                    tablet_rotation=controller,flutter_drive_deadline_cap=100.0)
            except Refuse as error:
                need(str(error)=="flutter_drive_deadline_policy_invalid" and not spawned,
                     "offline_drive_expired_cap_spawned_child")
            else: raise Refuse("offline_drive_expired_cap_expected_refusal")
        finally:
            subprocess.Popen=saved_popen; time.monotonic=saved_monotonic
        cases+=1

        RUN_PROGRESS.update({"currentLocale":"en","phase":"test_running",
          "flutterDriveDeadlinePhase":"post_launch",
          "tabletDisplay":{"synthetic":True},
          "tabletRotationPolicy":{"synthetic":True},
          "tabletUserRotation":[{"synthetic":True}]})
        begin_locale_progress("my")
        need(RUN_PROGRESS.get("currentLocale")=="my" and
             RUN_PROGRESS.get("phase")=="avd_prepare" and
             all(key not in RUN_PROGRESS for key in (
               "flutterDriveDeadlinePhase","tabletDisplay",
               "tabletRotationPolicy","tabletUserRotation")),
             "offline_drive_deadline_locale_state_stale")
        cases+=1
        return cases
    finally:
        RUN_PROGRESS.clear(); RUN_PROGRESS.update(saved_progress)

def run_cleanup_failure_tests():
    # Synthetic process objects only; no OS process, app, AVD, or SDK invocation.
    saved_progress=dict(RUN_PROGRESS)
    saved_progress["cleanupFailureStages"]=list(RUN_PROGRESS.get("cleanupFailureStages",[]))
    saved_popen=subprocess.Popen
    saved_stop=stop_group
    saved_selector=selectors.DefaultSelector
    saved_set_blocking=os.set_blocking
    saved_read=os.read
    saved_monotonic=time.monotonic
    saved_output_limit=OUTPUT_LIMIT
    cases=0
    def reset_progress():
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update({"currentLocale":None,"phase":"test_running",
          "attemptedLocales":["en"],"completedLocales":[],"cleanupProven":True,
          "cleanupFailureStages":[]})
    class FixtureProcess:
        def __init__(self,result):
            self.pid=123456
            self.result=result
            self.returncode=None
            self.stdin=self.stdout=self.stderr=None
        def wait(self,timeout=None):
            if self.result=="timeout":
                raise subprocess.TimeoutExpired(["synthetic-child"],timeout)
            self.returncode=self.result
            return self.result
        def poll(self): return self.returncode
    class FixtureStream:
        def __init__(self,fd): self.fd=fd; self.closed=False
        def fileno(self): return self.fd
        def close(self): self.closed=True
    class FixtureCaptureProcess:
        def __init__(self):
            self.pid=123457; self.returncode=None; self.stdin=None
            self.stdout=FixtureStream(101); self.stderr=FixtureStream(102)
        def poll(self): return self.returncode
        def wait(self,timeout=None): raise AssertionError("synthetic_capture_should_timeout")
    class FixtureKey:
        def __init__(self,stream,data):
            self.fd=stream.fileno(); self.fileobj=stream; self.data=data
    class FixtureSelector:
        def __init__(self,events): self.events=list(events); self.entries={}
        def __enter__(self): return self
        def __exit__(self,*_args): return False
        def register(self,stream,_event,data):
            self.entries[stream.fileno()]=FixtureKey(stream,data)
        def get_map(self): return self.entries
        def select(self,_timeout):
            if not self.events: return []
            fd=self.events.pop(0)
            return [(self.entries[fd],selectors.EVENT_READ)]
        def unregister(self,stream): self.entries.pop(stream.fileno(),None)
    def install_capture_fixture(raw_chunks,events,clock_values):
        captured_process=FixtureCaptureProcess()
        remaining={101:list(raw_chunks.get(101,[])),102:list(raw_chunks.get(102,[]))}
        subprocess.Popen=lambda *_args,**_kwargs:captured_process
        globals()["stop_group"]=lambda *_args,**_kwargs:(
            (_ for _ in ()).throw(RuntimeError("PRIVATE_STOP_DETAIL")))
        selectors.DefaultSelector=lambda:FixtureSelector(events)
        os.set_blocking=lambda *_args:None
        def fake_read(fd,_size):
            values=remaining[fd]
            return values.pop(0) if values else b""
        os.read=fake_read
        ticks=iter(clock_values)
        time.monotonic=lambda:next(ticks)
        return captured_process
    try:
        reset_progress()
        timeout_process=FixtureProcess("timeout")
        subprocess.Popen=lambda *_args,**_kwargs: timeout_process
        def failing_stop(_process,stage="child_process_group_stop"):
            record_cleanup_failure(stage,process_uncertain=True)
            raise Refuse("owned_process_group_remains")
        globals()["stop_group"]=failing_stop
        try:
            run(["synthetic-child"],Path("."),{},1,operation="flutter_drive")
        except Refuse as error:
            need(str(error)=="owned_cleanup_unproven" and
                 error.primary_failure=={"kind":"child_timeout","operation":"flutter_drive"} and
                 error.cleanup_failure_stages==("child_process_group_stop",) and
                 RUN_PROGRESS["cleanupProven"] is False,
                 "offline_timeout_cleanup_primary_lost")
        else: raise Refuse("offline_timeout_cleanup_expected_failure")
        cases+=1

        reset_progress()
        completed_process=FixtureProcess(0)
        subprocess.Popen=lambda *_args,**_kwargs: completed_process
        def timeout_during_stop(_process,stage="child_process_group_stop"):
            record_cleanup_failure(stage,process_uncertain=True)
            raise subprocess.TimeoutExpired(["synthetic-stop"],5)
        globals()["stop_group"]=timeout_during_stop
        try:
            run(["synthetic-child"],Path("."),{},1,operation="flutter_drive")
        except Refuse as error:
            need(str(error)=="owned_cleanup_unproven" and
                 error.primary_failure=={"kind":"child_exit","exitCode":0,
                                         "operation":"flutter_drive"} and
                 error.cleanup_failure_stages==("child_process_group_stop",) and
                 RUN_PROGRESS["cleanupProven"] is False,
                 "offline_lingering_group_cleanup_became_success")
        else: raise Refuse("offline_lingering_group_expected_failure")
        cases+=1

        reset_progress()
        failed_process=FixtureProcess(7)
        subprocess.Popen=lambda *_args,**_kwargs: failed_process
        globals()["stop_group"]=lambda *_args,**_kwargs: None
        try:
            run(["synthetic-child"],Path("."),{},1,operation="flutter_drive")
        except Refuse as child_error:
            need(str(child_error)=="child_failed" and
                 child_error.child_failure["operation"]=="flutter_drive" and
                 child_error.child_failure["exitCode"]==7 and
                 "flutterDriveDiagnostics" in child_error.child_failure,
                 "offline_child_failure_fixture_invalid")
            record_cleanup_failure("emulator_process_group_stop",process_uncertain=True)
            merged=cleanup_failure_refusal(child_error)
            need(str(merged)=="owned_cleanup_unproven" and
                 merged.primary_failure=={"kind":"runner_refusal","reasonCode":"child_failed"} and
                 merged.child_failure==child_error.child_failure and
                 merged.cleanup_failure_stages==("emulator_process_group_stop",),
                 "offline_locale_finally_masked_child_failure")
        else: raise Refuse("offline_child_failure_expected")
        cases+=1

        reset_progress()
        for stage in ("emulator_process_group_stop","adb_server_stop",
                      "adb_server_port_still_open","adb_server_stop"):
            record_cleanup_failure(stage,process_uncertain=(stage=="emulator_process_group_stop"))
        merged=cleanup_failure_refusal(Refuse("child_timeout"))
        need(str(merged)=="owned_cleanup_unproven" and
             merged.primary_failure=={"kind":"child_timeout"} and
             merged.cleanup_failure_stages==("emulator_process_group_stop",
               "adb_server_stop","adb_server_port_still_open") and
             RUN_PROGRESS["cleanupProven"] is False,
             "offline_multiple_cleanup_failures_not_sticky")
        cases+=1

        reset_progress()
        viewport={"stage":"setup_portrait","physicalWidth":1000,"physicalHeight":1600,
          "logicalWidth":500.0,"logicalHeight":800.0,"devicePixelRatio":2.0,
          "textScaleAt14":18.2}
        secret="PRIVATE_CUSTOMER_TOKEN_DO_NOT_EMIT"
        raw=(secret.encode("ascii")+b"\n"+
          b"integration_test/first_sale_persistence_test.dart:286:5\n"+
          b"SUPERMEGA_TABLET_VIEWPORT_V1:"+json.dumps(viewport,separators=(",",":")).encode())
        child=child_failed_refusal("flutter_drive",1,stdout=raw,stderr=b"")
        record_cleanup_failure("adb_server_stop")
        merged=cleanup_failure_refusal(child)
        emitted=json.dumps({"reason":str(merged),"primaryFailure":merged.primary_failure,
          "childFailure":merged.child_failure,
          "runProgress":{"phase":RUN_PROGRESS.get("phase"),
                         "cleanupProven":RUN_PROGRESS["cleanupProven"],
                         "cleanupFailureStages":RUN_PROGRESS["cleanupFailureStages"]}})
        diagnostic=merged.child_failure["flutterDriveDiagnostics"]
        need(diagnostic["tabletViewport"]["value"]["logicalWidth"]==500.0 and
             diagnostic["sourceLocations"]==[{"source":"integration_test","line":286,"column":5}] and
             secret not in emitted and "first_sale_persistence_test.dart" not in emitted and
             str(merged)=="owned_cleanup_unproven",
             "offline_cleanup_failure_lost_numeric_or_emitted_raw_text")
        cases+=1

        reset_progress()
        record_cleanup_failure("untrusted-stage-value:"+secret)
        passed=mark_cleanup_proven()
        merged=cleanup_failure_refusal(None)
        emitted=json.dumps({"reason":str(merged),"primaryFailure":merged.primary_failure,
                           "runProgress":RUN_PROGRESS})
        need(passed is False and str(merged)=="owned_cleanup_unproven" and
             RUN_PROGRESS["cleanupProven"] is False and
             RUN_PROGRESS["cleanupFailureStages"]==["unknown_cleanup"] and
             secret not in emitted and
             merged.primary_failure=={"kind":"no_prior_failure"},
             "offline_unknown_cleanup_must_not_pass")
        cases+=1

        # Captured bytes are parsed into existing finite diagnostics on timeout;
        # the synthetic child and selector never own an OS process or file descriptor.
        reset_progress()
        viewport={"stage":"setup_portrait","physicalWidth":1000,"physicalHeight":1600,
          "logicalWidth":500.0,"logicalHeight":800.0,"devicePixelRatio":2.0,
          "textScaleAt14":18.2}
        secret="PRIVATE_CUSTOMER_TOKEN_DO_NOT_EMIT"
        raw=(secret.encode("ascii")+b"\n"+
          b"integration_test/first_sale_persistence_test.dart:286:5\n"+
          b"SUPERMEGA_TABLET_VIEWPORT_V1:"+json.dumps(viewport,separators=(",",":")).encode())
        install_capture_fixture({101:[raw]},[101],(0.0,0.1,2.0))
        try:
            run(["synthetic-child"],Path("."),{},1,capture=True,capture_pair=True,
                operation="flutter_drive")
        except Refuse as error:
            encoded=json.dumps({"primaryFailure":error.primary_failure,
              "childFailure":error.child_failure,"childDiagnostics":error.child_diagnostics,
              "stages":error.cleanup_failure_stages})
            diagnostic=error.child_diagnostics["flutterDriveDiagnostics"]
            need(str(error)=="owned_cleanup_unproven" and
                 error.primary_failure=={"kind":"child_timeout","operation":"flutter_drive"} and
                 error.child_failure is None and
                 error.child_diagnostics["operation"]=="flutter_drive" and
                 diagnostic["tabletViewport"]["value"]["logicalWidth"]==500.0 and
                 diagnostic["sourceLocations"]==[{"source":"integration_test","line":286,"column":5}] and
                 error.cleanup_failure_stages==("child_process_group_stop",) and
                 RUN_PROGRESS["cleanupProven"] is False and
                 secret not in encoded and "first_sale_persistence_test.dart" not in encoded,
                 "offline_timeout_captured_diagnostics_lost_or_raw_text_emitted")
            wrapped=cleanup_failure_refusal(error,operation="flutter_drive")
            outer=cleanup_failure_refusal(wrapped,operation="flutter_drive")
            need(wrapped.primary_failure==error.primary_failure and
                 wrapped.child_diagnostics==error.child_diagnostics and
                 wrapped.cleanup_failure_stages==error.cleanup_failure_stages and
                 outer.primary_failure==error.primary_failure and
                 outer.child_diagnostics==error.child_diagnostics and
                 outer.cleanup_failure_stages==error.cleanup_failure_stages,
                 "offline_cleanup_wrapper_dropped_timeout_diagnostics")
        else: raise Refuse("offline_timeout_capture_expected_refusal")
        cases+=1

        # Output-limit handling reports only the already-buffered prefix.
        reset_progress()
        saved_limit=OUTPUT_LIMIT
        globals()["OUTPUT_LIMIT"]=512
        try:
            install_capture_fixture({101:[raw,b"X"*512]},[101,101],(0.0,0.1,0.2))
            try:
                run(["synthetic-child"],Path("."),{},1,capture=True,capture_pair=True,
                    operation="flutter_drive")
            except Refuse as error:
                encoded=json.dumps({"primaryFailure":error.primary_failure,
                  "childFailure":error.child_failure,"childDiagnostics":error.child_diagnostics,
                  "stages":error.cleanup_failure_stages})
                diagnostic=error.child_diagnostics["flutterDriveDiagnostics"]
                need(str(error)=="owned_cleanup_unproven" and
                     error.primary_failure=={"kind":"runner_refusal","reasonCode":"child_output_limit"} and
                     error.child_failure is None and
                     diagnostic["tabletViewport"]["value"]["logicalWidth"]==500.0 and
                     diagnostic["stdoutBytes"]==len(raw) and
                     error.cleanup_failure_stages==("child_process_group_stop",) and
                     secret not in encoded and "first_sale_persistence_test.dart" not in encoded,
                     "offline_output_limit_prefix_diagnostics_unsafe")
            else: raise Refuse("offline_output_limit_capture_expected_refusal")
        finally:
            globals()["OUTPUT_LIMIT"]=saved_limit
        cases+=1

        reset_progress()
        timeout=child_timeout_refusal("adb_wait_for_device")
        record_cleanup_failure("task_directory_retained")
        wrapped=cleanup_failure_refusal(timeout)
        need(str(wrapped)=="owned_cleanup_unproven" and
             wrapped.primary_failure=={"kind":"child_timeout",
                                       "operation":"adb_wait_for_device"} and
             wrapped.cleanup_failure_stages==("task_directory_retained",),
             "offline_outer_cleanup_lost_timeout_operation")
        cases+=1

        with tempfile.TemporaryDirectory(prefix="shop-task-cleanup-fixture-") as temporary:
            parent=Path(temporary)
            parent_info=os.stat(parent,follow_symlinks=False)
            parent_identity=(parent_info.st_dev,parent_info.st_ino)

            owned=parent/"owned-state"; owned.mkdir()
            owned_info=os.stat(owned,follow_symlinks=False)
            owned_identity=(owned_info.st_dev,owned_info.st_ino)
            state=task_directory_state(
                owned,parent,owned_identity,parent_identity)
            evidence=task_directory_retention_evidence(state)
            need(state=="same_owned_directory" and evidence=={
                  "status":"retained_for_ephemeral_runner_teardown",
                  "residualState":"same_owned_directory","rawDetailIncluded":False},
                 "offline_task_cleanup_state_invalid")
            cases+=1

            original_identity=owned_identity
            owned.rename(parent/"moved-owned"); owned.mkdir()
            state=task_directory_state(
                owned,parent,original_identity,parent_identity)
            evidence=task_directory_retention_evidence(state)
            need(evidence=={
                  "status":"retained_for_ephemeral_runner_teardown",
                  "residualState":"identity_changed","rawDetailIncluded":False},
                 "offline_task_cleanup_identity_drift_not_classified")
            cases+=1

            replaced=parent/"replaced-state"; replaced.mkdir()
            replaced_info=os.stat(replaced,follow_symlinks=False)
            replaced_identity=(replaced_info.st_dev,replaced_info.st_ino)
            replaced_handle=os.open(
                replaced,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC)
            try:
                moved_replaced=parent/"moved-replaced-state"
                replaced.rename(moved_replaced)
                replaced.mkdir()
                shutil.rmtree(moved_replaced)
                state=task_directory_owned_state(
                    replaced,parent,replaced_handle,replaced_identity,parent_identity)
                evidence=task_directory_retention_evidence(state)
                need(evidence=={
                      "status":"retained_for_ephemeral_runner_teardown",
                      "residualState":"identity_changed","rawDetailIncluded":False} and
                     replaced.is_dir(),
                     "offline_task_cleanup_replacement_not_detected")
            finally:
                os.close(replaced_handle)
            cases+=1
        return cases
    finally:
        subprocess.Popen=saved_popen
        globals()["stop_group"]=saved_stop
        selectors.DefaultSelector=saved_selector
        os.set_blocking=saved_set_blocking
        os.read=saved_read
        time.monotonic=saved_monotonic
        globals()["OUTPUT_LIMIT"]=saved_output_limit
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update(saved_progress)

def run_owned_task_directory_removal_tests():
    # Real disposable filesystem fixtures only: no child, emulator, ADB, SDK, or app.
    saved_progress=json.loads(json.dumps(RUN_PROGRESS))
    saved_unlink=os.unlink
    saved_rmdir=os.rmdir
    saved_stat=os.stat
    saved_monotonic=time.monotonic
    saved_mount_identity=directory_mount_id
    saved_depth=TASK_DIRECTORY_CLEANUP_MAX_DEPTH
    saved_entries=TASK_DIRECTORY_CLEANUP_MAX_ENTRIES
    saved_bytes=TASK_DIRECTORY_CLEANUP_MAX_LOGICAL_BYTES
    cases=0
    def reset_progress():
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update({"cleanupProven":False,"cleanupFailureStages":[]})
    def open_owned(parent,name):
        parent_info=os.stat(parent,follow_symlinks=False)
        parent_identity=(parent_info.st_dev,parent_info.st_ino)
        parent_handle=os.open(
            parent,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC)
        task=parent/name; task.mkdir()
        task_info=os.stat(task,follow_symlinks=False)
        task_identity=(task_info.st_dev,task_info.st_ino)
        task_handle=os.open(
            name,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC,
            dir_fd=parent_handle)
        return task,parent_handle,task_handle,task_identity,parent_identity
    def remove(task,parent,parent_handle,task_handle,task_identity,parent_identity,
               deadline=None):
        if deadline is None: deadline=time.monotonic()+10
        return remove_owned_task_directory(
            task,parent,task_handle,parent_handle,task_identity,parent_identity,
            deadline)
    def expect_refusal(action,reason,label):
        try: action()
        except Refuse as error: need(str(error)==reason,label)
        else: raise Refuse(label+"_expected_refusal")
    try:
        with tempfile.TemporaryDirectory(prefix="shop-owned-task-remove-") as temporary:
            base=Path(temporary)

            reset_progress(); parent=base/"success"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            external_file=base/"external.txt"
            external_file.write_text("keep",encoding="utf-8")
            external_directory=base/"external-directory"; external_directory.mkdir()
            (external_directory/"sentinel.txt").write_text("keep",encoding="utf-8")
            nested=task/"nested"; nested.mkdir(); (nested/"item.txt").write_text(
                "delete",encoding="utf-8")
            (task/"external-file-link").symlink_to(external_file)
            (task/"external-directory-link").symlink_to(
                external_directory,target_is_directory=True)
            try:
                evidence=remove(
                    task,parent,parent_handle,task_handle,task_identity,parent_identity)
                need(evidence=={"status":"removed","residualState":"absent",
                                "rawDetailIncluded":False} and
                     not task.exists() and external_file.read_text("utf-8")=="keep" and
                     (external_directory/"sentinel.txt").read_text("utf-8")=="keep" and
                     os.fstat(task_handle).st_nlink==0,
                     "offline_task_remove_nested_success_invalid")
            finally:
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"replacement"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            moved=parent/"moved-owned"; task.rename(moved); task.mkdir()
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_task_identity_invalid",
                    "offline_task_remove_replacement_invalid")
                need(task.is_dir() and moved.is_dir(),
                     "offline_task_remove_replacement_not_retained")
            finally:
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"symlink-replacement"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            moved=parent/"moved-owned"; task.rename(moved)
            outside=base/"outside-directory"; outside.mkdir(); task.symlink_to(
                outside,target_is_directory=True)
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_task_identity_invalid",
                    "offline_task_remove_symlink_replacement_invalid")
                need(task.is_symlink() and outside.is_dir() and moved.is_dir(),
                     "offline_task_remove_symlink_target_changed")
            finally:
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"parent-drift"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            moved_parent=base/"moved-parent"; parent.rename(moved_parent); parent.mkdir()
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_parent_identity_invalid",
                    "offline_task_remove_parent_drift_invalid")
                need((moved_parent/"owned").is_dir() and parent.is_dir(),
                     "offline_task_remove_parent_drift_not_retained")
            finally:
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"precondition"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            try:
                RUN_PROGRESS["ownedChildCleanupUncertain"]=True
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_precondition",
                    "offline_task_remove_uncertain_child_invalid")
                need(task.is_dir(),"offline_task_remove_uncertain_child_removed")
                cases+=1
                RUN_PROGRESS["ownedChildCleanupUncertain"]=False
                RUN_PROGRESS["cleanupFailureStages"]=["kvm_acl_close"]
                evidence=remove(
                    task,parent,parent_handle,task_handle,
                    task_identity,parent_identity)
                need(evidence=={"status":"removed","residualState":"absent",
                                "rawDetailIncluded":False} and
                     not task.exists() and os.fstat(task_handle).st_nlink==0,
                     "offline_task_remove_acl_failure_invalid")
                cases+=1
            finally:
                os.close(task_handle); os.close(parent_handle)

            reset_progress(); parent=base/"deadline"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            (task/"retained.txt").write_text("retain",encoding="utf-8")
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity,time.monotonic()-1),
                    "task_directory_cleanup_deadline",
                    "offline_task_remove_deadline_invalid")
                need((task/"retained.txt").is_file(),
                     "offline_task_remove_deadline_deleted")
            finally:
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"scan-deadline"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            (task/"one").write_text("1",encoding="utf-8")
            (task/"two").write_text("2",encoding="utf-8")
            ticks=iter((0.0,0.0,11.0))
            time.monotonic=lambda:next(ticks,11.0)
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity,10.0),
                    "task_directory_cleanup_deadline",
                    "offline_task_remove_scan_deadline_invalid")
            finally:
                time.monotonic=saved_monotonic
                need((task/"one").is_file() and (task/"two").is_file(),
                     "offline_task_remove_scan_deadline_deleted")
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"root-deadline"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            ticks=iter((0.0,0.0,0.0,11.0))
            time.monotonic=lambda:next(ticks,11.0)
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity,10.0),
                    "task_directory_cleanup_deadline",
                    "offline_task_remove_root_deadline_invalid")
            finally:
                time.monotonic=saved_monotonic
                need(task.is_dir(),"offline_task_remove_root_deadline_deleted")
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"entry-bound"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            (task/"one").write_text("1",encoding="utf-8")
            (task/"two").write_text("2",encoding="utf-8")
            globals()["TASK_DIRECTORY_CLEANUP_MAX_ENTRIES"]=1
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_entry_limit",
                    "offline_task_remove_entry_bound_invalid")
                need((task/"one").is_file() and (task/"two").is_file(),
                     "offline_task_remove_entry_bound_deleted")
            finally:
                globals()["TASK_DIRECTORY_CLEANUP_MAX_ENTRIES"]=saved_entries
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"byte-bound"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            (task/"too-large").write_bytes(b"12")
            globals()["TASK_DIRECTORY_CLEANUP_MAX_LOGICAL_BYTES"]=1
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_size_limit",
                    "offline_task_remove_byte_bound_invalid")
                need((task/"too-large").is_file(),
                     "offline_task_remove_byte_bound_deleted")
            finally:
                globals()["TASK_DIRECTORY_CLEANUP_MAX_LOGICAL_BYTES"]=saved_bytes
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"depth-bound"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            (task/"nested").mkdir()
            globals()["TASK_DIRECTORY_CLEANUP_MAX_DEPTH"]=0
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_directory_boundary_invalid",
                    "offline_task_remove_depth_bound_invalid")
                need((task/"nested").is_dir(),
                     "offline_task_remove_depth_bound_deleted")
            finally:
                globals()["TASK_DIRECTORY_CLEANUP_MAX_DEPTH"]=saved_depth
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"file-drift"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            (task/"item.txt").write_text("original",encoding="utf-8")
            stat_calls=0
            def drifting_file_stat(path,*args,**kwargs):
                nonlocal stat_calls
                if (path=="item.txt" and kwargs.get("dir_fd")==task_handle and
                    kwargs.get("follow_symlinks") is False):
                    stat_calls+=1
                    if stat_calls==2:
                        os.rename("item.txt","moved.txt",src_dir_fd=task_handle,
                                  dst_dir_fd=task_handle)
                        replacement_fd=os.open(
                            "item.txt",os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_CLOEXEC,
                            0o600,dir_fd=task_handle)
                        os.close(replacement_fd)
                return saved_stat(path,*args,**kwargs)
            os.stat=drifting_file_stat
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_entry_changed",
                    "offline_task_remove_file_drift_invalid")
            finally:
                os.stat=saved_stat
                need((task/"item.txt").is_file() and (task/"moved.txt").is_file(),
                     "offline_task_remove_file_drift_deleted")
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"child-drift"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            (task/"nested").mkdir()
            stat_calls=0
            def drifting_child_stat(path,*args,**kwargs):
                nonlocal stat_calls
                if (path=="nested" and kwargs.get("dir_fd")==task_handle and
                    kwargs.get("follow_symlinks") is False):
                    stat_calls+=1
                    if stat_calls==3:
                        os.rename("nested","moved-nested",src_dir_fd=task_handle,
                                  dst_dir_fd=task_handle)
                        os.mkdir("nested",0o700,dir_fd=task_handle)
                return saved_stat(path,*args,**kwargs)
            os.stat=drifting_child_stat
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_child_changed",
                    "offline_task_remove_child_drift_invalid")
            finally:
                os.stat=saved_stat
                need((task/"nested").is_dir() and (task/"moved-nested").is_dir(),
                     "offline_task_remove_child_drift_deleted")
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"mount-drift"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            nested=task/"nested"; nested.mkdir()
            nested_info=os.stat(nested,follow_symlinks=False)
            root_mount=saved_mount_identity(task_handle)
            def drifting_mount_identity(directory_fd):
                info=os.fstat(directory_fd)
                if (info.st_dev,info.st_ino)==(nested_info.st_dev,nested_info.st_ino):
                    return root_mount+1
                return saved_mount_identity(directory_fd)
            globals()["directory_mount_id"]=drifting_mount_identity
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_child_identity_invalid",
                    "offline_task_remove_mount_drift_invalid")
                need(nested.is_dir(),"offline_task_remove_mount_drift_deleted")
            finally:
                globals()["directory_mount_id"]=saved_mount_identity
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"unlink-failure"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            blocked=task/"blocked.txt"; blocked.write_text("retain",encoding="utf-8")
            def failing_unlink(name,*args,**kwargs):
                if name=="blocked.txt" and kwargs.get("dir_fd")==task_handle:
                    raise OSError(errno.EIO,"PRIVATE_UNLINK_DETAIL")
                return saved_unlink(name,*args,**kwargs)
            os.unlink=failing_unlink
            try:
                try: remove(task,parent,parent_handle,task_handle,
                            task_identity,parent_identity)
                except OSError as error:
                    need(error.errno==errno.EIO and blocked.is_file(),
                         "offline_task_remove_unlink_failure_invalid")
                else: raise Refuse("offline_task_remove_unlink_failure_expected")
            finally:
                os.unlink=saved_unlink
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"rmdir-failure"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            def failing_rmdir(name,*args,**kwargs):
                if name==task.name and kwargs.get("dir_fd")==parent_handle:
                    raise OSError(errno.EIO,"PRIVATE_RMDIR_DETAIL")
                return saved_rmdir(name,*args,**kwargs)
            os.rmdir=failing_rmdir
            try:
                try: remove(task,parent,parent_handle,task_handle,
                            task_identity,parent_identity)
                except OSError as error:
                    need(error.errno==errno.EIO and task.is_dir(),
                         "offline_task_remove_rmdir_failure_invalid")
                else: raise Refuse("offline_task_remove_rmdir_failure_expected")
            finally:
                os.rmdir=saved_rmdir
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress(); parent=base/"readback-failure"; parent.mkdir()
            task,parent_handle,task_handle,task_identity,parent_identity=open_owned(
                parent,"owned")
            (task/"item.txt").write_text("remove",encoding="utf-8")
            stat_calls=0
            def failing_readback_stat(path,*args,**kwargs):
                nonlocal stat_calls
                if (path=="item.txt" and kwargs.get("dir_fd")==task_handle and
                    kwargs.get("follow_symlinks") is False):
                    stat_calls+=1
                    if stat_calls==3: raise OSError(errno.EIO,"PRIVATE_READBACK_DETAIL")
                return saved_stat(path,*args,**kwargs)
            os.stat=failing_readback_stat
            try:
                expect_refusal(
                    lambda:remove(task,parent,parent_handle,task_handle,
                                  task_identity,parent_identity),
                    "task_directory_cleanup_readback_unproven",
                    "offline_task_remove_readback_failure_invalid")
            finally:
                os.stat=saved_stat
                need(task.is_dir() and not (task/"item.txt").exists(),
                     "offline_task_remove_readback_state_invalid")
                os.close(task_handle); os.close(parent_handle)
            cases+=1

            reset_progress()
            primary=emulator_process_refusal(1)
            primary=record_cleanup_exception(
                primary,OSError(errno.EIO,"PRIVATE_CLEANUP_DETAIL"),
                "task_directory_retained")
            RUN_PROGRESS["taskDirectoryCleanup"]=task_directory_retention_evidence(
                "same_owned_directory")
            wrapped=cleanup_failure_refusal(primary)
            safe_result=json.dumps({
                "primaryFailure":wrapped.primary_failure,
                "childFailure":wrapped.child_failure,
                "cleanupFailureStages":wrapped.cleanup_failure_stages,
                "taskDirectoryCleanup":RUN_PROGRESS["taskDirectoryCleanup"],
            },sort_keys=True)
            need(str(wrapped)=="owned_cleanup_unproven" and
                 wrapped.primary_failure=={"kind":"child_exit",
                    "operation":"emulator_process","exitCode":1} and
                 wrapped.child_failure=={"operation":"emulator_process","exitCode":1} and
                 wrapped.cleanup_failure_stages==("task_directory_retained",) and
                 RUN_PROGRESS["taskDirectoryCleanup"]=={
                    "status":"retained_for_ephemeral_runner_teardown",
                    "residualState":"same_owned_directory",
                    "rawDetailIncluded":False} and
                 "PRIVATE_CLEANUP_DETAIL" not in safe_result,
                 "offline_task_remove_primary_emulator_exit_invalid")
            cases+=1

            reset_progress()
            primary=record_cleanup_exception(
                None,Refuse("runner_cancelled"),"task_directory_handle_close")
            first=cleanup_failure_refusal(primary)
            primary=record_cleanup_exception(
                first,OSError(errno.EIO,"PRIVATE_REPEAT_DETAIL"),
                "task_parent_handle_close")
            second=cleanup_failure_refusal(primary)
            safe_result=json.dumps({
                "primaryFailure":second.primary_failure,
                "cleanupFailureStages":second.cleanup_failure_stages,
            },sort_keys=True)
            need(primary is first and
                 first.primary_failure==second.primary_failure=={
                    "kind":"runner_refusal","reasonCode":"runner_cancelled"} and
                 second.cleanup_failure_stages==(
                    "task_directory_handle_close","task_parent_handle_close") and
                 "PRIVATE_REPEAT_DETAIL" not in safe_result,
                 "offline_task_remove_cancellation_preservation_invalid")
            cases+=1

            reset_progress()
            source=Path(__file__).read_text("utf-8")
            execute_source=source[source.rindex("\ndef execute(")+1:
                                  source.rindex("\ndef install_cancel_handlers(")]
            need(execute_source.count(
                    "primary_error=record_cleanup_exception(")==6 and
                 execute_source.index("restore_tracked_identity")<
                 execute_source.index("remove_owned_task_directory")<
                 execute_source.index("os.close(task_handle)")<
                 execute_source.index("os.close(task_parent_handle)") and
                 "cleanup_deadline=min(" in execute_source and
                 "deadline,time.monotonic()+TASK_DIRECTORY_CLEANUP_SECONDS" in
                    execute_source and
                 'result["runProgress"]=dict(RUN_PROGRESS)' in execute_source,
                 "offline_task_remove_finalizer_order_invalid")
            cases+=1
        return cases
    finally:
        os.unlink=saved_unlink
        os.rmdir=saved_rmdir
        os.stat=saved_stat
        time.monotonic=saved_monotonic
        globals()["TASK_DIRECTORY_CLEANUP_MAX_DEPTH"]=saved_depth
        globals()["TASK_DIRECTORY_CLEANUP_MAX_ENTRIES"]=saved_entries
        globals()["TASK_DIRECTORY_CLEANUP_MAX_LOGICAL_BYTES"]=saved_bytes
        globals()["directory_mount_id"]=saved_mount_identity
        RUN_PROGRESS.clear(); RUN_PROGRESS.update(saved_progress)

def run_emulator_stderr_diagnostic_tests():
    # Pipe/thread fixtures only: no emulator, ADB, SDK, app, or network.
    cases=0
    def collect(chunks):
        read_fd,write_fd=os.pipe()
        stream=os.fdopen(read_fd,"rb",buffering=0)
        collector=EmulatorStderrCollector(stream)
        need(collector.start(),"offline_emulator_stderr_collector_start")
        try:
            for chunk in chunks:
                need(type(chunk) is bytes,"offline_emulator_stderr_chunk_type")
                view=memoryview(chunk)
                while view:
                    written=os.write(write_fd,view)
                    need(written>0,"offline_emulator_stderr_fixture_write")
                    view=view[written:]
        finally:
            os.close(write_fd)
        proven,diagnostic=collector.finish()
        need(proven and collector.total<=EMULATOR_STDERR_CAPTURE_LIMIT+1 and
             collector.tail==b"" and collector.close_finished_stream(),
             "offline_emulator_stderr_collector_finish")
        return diagnostic

    diagnostic=collect(())
    need(diagnostic=={
          "schema":"supermega.emulator_exit_diagnostic.v2",
          "captureScope":"stdout_stderr",
          "captureState":"empty","signals":["empty"],
          "rawOutputIncluded":False},
         "offline_emulator_stderr_empty")
    cases+=1

    for label,markers in EMULATOR_STDERR_MARKERS:
        diagnostic=collect((b"PRIVATE PREFIX\n",markers[0],b"\nPRIVATE SUFFIX"))
        encoded=json.dumps(diagnostic)
        need(diagnostic["captureState"]=="complete" and
             diagnostic["signals"]==[label] and
             all(secret not in encoded for secret in ("PRIVATE","PREFIX","SUFFIX")),
             "offline_emulator_stderr_allowlist")
        cases+=1

    diagnostic=collect((
        b"KVM acceleration is not available\n",
        b"address already in use\naddress already in use\n",
    ))
    need(diagnostic["signals"]==["socket_bind_conflict","acceleration_unavailable"],
         "offline_emulator_stderr_order_or_dedupe")
    cases+=1

    secret=b"access_token=PRIVATE_SECRET /private/customer/path"
    diagnostic=collect((secret,))
    need(diagnostic["signals"]==["unclassified"] and
         all(value not in json.dumps(diagnostic) for value in
             ("PRIVATE_SECRET","access_token","customer","/private")),
         "offline_emulator_stderr_unknown_leaked")
    cases+=1

    diagnostic=collect((b"x"*EMULATOR_STDERR_CAPTURE_LIMIT,))
    need(diagnostic["captureState"]=="complete" and
         diagnostic["signals"]==["unclassified"],
         "offline_emulator_stderr_exact_cap")
    cases+=1

    diagnostic=collect((b"x"*(EMULATOR_STDERR_CAPTURE_LIMIT+1),))
    need(diagnostic["captureState"]=="truncated" and
         diagnostic["signals"]==["unclassified"],
         "offline_emulator_stderr_over_cap")
    cases+=1

    # More than a typical pipe capacity is drained without retaining raw bytes;
    # classification remains streaming even when the marker arrives after the cap.
    diagnostic=collect((b"x"*(EMULATOR_STDERR_CAPTURE_LIMIT*4),
                        b"No space left on device"))
    need(diagnostic["captureState"]=="truncated" and
         diagnostic["signals"]==["disk_exhausted"],
         "offline_emulator_stderr_late_marker")
    cases+=1

    marker=b"address already in use"
    diagnostic=collect((b"ordinary "+marker[:9],marker[9:]+b" trailing"))
    need(diagnostic["signals"]==["socket_bind_conflict"],
         "offline_emulator_stderr_split_marker")
    cases+=1

    # Exercise the exact merged-stream Popen shape used by the emulator. The
    # fixed marker is written only to stdout; no child output is retained.
    with subprocess.Popen(
        [sys.executable,"-c",
         "import sys;sys.stdout.buffer.write(b'cannot bind to port');"
         "sys.stdout.flush();raise SystemExit(1)"],
        stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,start_new_session=True,close_fds=True,
        bufsize=0) as child:
        need(child.stdout is not None,"offline_emulator_stdout_pipe_missing")
        collector=EmulatorStderrCollector(child.stdout)
        need(collector.start(),"offline_emulator_stdout_collector_start")
        exit_code=child.wait(timeout=5)
        proven,diagnostic=collector.finish()
        encoded=json.dumps(diagnostic)
        need(exit_code==1 and proven and
             diagnostic["captureScope"]=="stdout_stderr" and
             diagnostic["signals"]==["socket_bind_conflict"] and
             collector.close_finished_stream() and
             "cannot bind to port" not in encoded,
             "offline_emulator_stdout_marker_unclassified")
    cases+=1

    read_fd,write_fd=os.pipe()
    stream=os.fdopen(read_fd,"rb",buffering=0)
    collector=EmulatorStderrCollector(stream)
    need(collector.start(),"offline_emulator_stderr_unjoined_start")
    proven,diagnostic=collector.finish(.01)
    need(not proven and diagnostic is None and not collector.close_finished_stream(),
         "offline_emulator_stderr_unjoined_passed")
    os.close(write_fd)
    proven,diagnostic=collector.finish()
    need(proven and diagnostic["captureState"]=="empty" and
         collector.close_finished_stream(),
         "offline_emulator_stderr_unjoined_recovery")
    cases+=1

    class ErrorStream:
        closed=False
        def read(self,_size): raise OSError("PRIVATE_READ_FAILURE")
        def close(self): self.closed=True
    error_stream=ErrorStream(); collector=EmulatorStderrCollector(error_stream)
    need(collector.start(),"offline_emulator_stderr_error_start")
    proven,diagnostic=collector.finish()
    need(not proven and diagnostic is None and collector.close_finished_stream() and
         "PRIVATE_READ_FAILURE" not in json.dumps({"diagnostic":diagnostic}),
         "offline_emulator_stderr_read_error_passed")
    cases+=1

    class EmptyStream:
        closed=False
        def read(self,_size): return b""
        def close(self): self.closed=True
    saved_thread=threading.Thread
    try:
        def fail_thread(**_kwargs): raise RuntimeError("PRIVATE_THREAD_FAILURE")
        threading.Thread=fail_thread
        collector=EmulatorStderrCollector(EmptyStream())
        need(not collector.start() and collector.finish()==(False,None),
             "offline_emulator_stderr_start_failure_passed")
    finally:
        threading.Thread=saved_thread
        collector.stream.close()
    cases+=1

    saved_cancel=CANCEL_PENDING
    try:
        globals()["CANCEL_PENDING"]=True
        def cancel_thread(**_kwargs): raise Refuse("runner_cancelled")
        threading.Thread=cancel_thread
        collector=EmulatorStderrCollector(EmptyStream())
        try: collector.start()
        except Refuse as error:
            need(is_runner_cancellation(error) and not collector.started,
                 "offline_emulator_stderr_start_cancellation_changed")
        else: raise Refuse("offline_emulator_stderr_start_cancellation_swallowed")
    finally:
        threading.Thread=saved_thread
        globals()["CANCEL_PENDING"]=saved_cancel
        collector.stream.close()
    cases+=1

    complete={"schema":"supermega.emulator_exit_diagnostic.v2",
              "captureScope":"stdout_stderr",
              "captureState":"complete","signals":["socket_bind_conflict"],
              "rawOutputIncluded":False}
    original=emulator_process_refusal(1)
    enriched=enrich_emulator_process_refusal(original,complete)
    need(enriched is not original and enriched.primary_failure==original.primary_failure and
         enriched.child_failure=={
           "operation":"emulator_process","exitCode":1,
           "emulatorExitDiagnostics":complete},
         "offline_emulator_stderr_exit_enrichment")
    cases+=1
    other=emulator_process_refusal(17)
    need(enrich_emulator_process_refusal(other,complete) is other,
         "offline_emulator_stderr_non_target_exit_changed")
    cases+=1
    try:
        enrich_emulator_process_refusal(original,{**complete,"private":"PRIVATE"})
    except Refuse as error:
        need(str(error)=="emulator_exit_diagnostic_invalid" and
             "PRIVATE" not in json.dumps({"reason":str(error)}),
             "offline_emulator_stderr_invalid_diagnostic_reason")
    else: raise Refuse("offline_emulator_stderr_invalid_diagnostic_accepted")
    cases+=1

    events=[]
    class FinalizeProcess: pid=123456
    class FinalizeCollector:
        def finish(self):
            events.append("collector_finish")
            return True,complete
        def close_finished_stream(self):
            events.append("collector_close")
            return True
    saved_stop=globals()["stop_group"]
    try:
        def fixture_stop(_proc,stage="child_process_group_stop"):
            need(stage=="emulator_process_group_stop",
                 "offline_emulator_stderr_stop_stage")
            events.append("process_group_stop")
        globals()["stop_group"]=fixture_stop
        early=emulator_process_refusal(1)
        cleanup_ok,finished=finalize_owned_emulator(
            FinalizeProcess(),FinalizeCollector(),early)
        need(cleanup_ok and events==[
              "process_group_stop","collector_finish","collector_close"] and
             finished.child_failure["emulatorExitDiagnostics"]==complete,
             "offline_emulator_stderr_early_exit_finalize_order")
        cases+=1

        events[:]=["adb_probe_completed"]
        post_probe=emulator_process_refusal(1)
        cleanup_ok,finished=finalize_owned_emulator(
            FinalizeProcess(),FinalizeCollector(),post_probe)
        need(cleanup_ok and events==[
              "adb_probe_completed","process_group_stop",
              "collector_finish","collector_close"] and
             finished.child_failure["emulatorExitDiagnostics"]==complete,
             "offline_emulator_stderr_post_probe_exit_finalize_order")
        cases+=1

        events.clear(); non_exit=Refuse("adb_device_listing_invalid")
        cleanup_ok,finished=finalize_owned_emulator(
            FinalizeProcess(),FinalizeCollector(),non_exit)
        need(cleanup_ok and finished is non_exit and events==[
              "process_group_stop","collector_finish","collector_close"],
             "offline_emulator_stderr_non_exit_changed")
        cases+=1

        events.clear(); exit_other=emulator_process_refusal(17)
        cleanup_ok,finished=finalize_owned_emulator(
            FinalizeProcess(),FinalizeCollector(),exit_other)
        need(cleanup_ok and finished is exit_other and events==[
              "process_group_stop","collector_finish","collector_close"],
             "offline_emulator_stderr_other_exit_changed")
        cases+=1

        helper_progress=dict(RUN_PROGRESS)
        helper_progress["cleanupFailureStages"]=list(
            RUN_PROGRESS.get("cleanupFailureStages",[]))
        class RaisingCollector:
            def finish(self):
                events.append("collector_finish")
                raise RuntimeError("PRIVATE_JOIN_FAILURE")
            def close_finished_stream(self):
                raise AssertionError("collector_close_must_not_run")
        try:
            RUN_PROGRESS.clear(); RUN_PROGRESS.update({
              "currentLocale":"my","phase":"avd_prepare","attemptedLocales":[],
              "completedLocales":["en"],"cleanupProven":True,
              "cleanupFailureStages":[]})
            events.clear(); original_failure=emulator_process_refusal(1)
            cleanup_ok,finished=finalize_owned_emulator(
                FinalizeProcess(),RaisingCollector(),original_failure)
            events.append("caller_continued")
            need(not cleanup_ok and finished is original_failure and events==[
                  "process_group_stop","collector_finish","caller_continued"] and
                 RUN_PROGRESS["cleanupFailureStages"]==[
                   "emulator_stderr_collector_stop"] and
                 RUN_PROGRESS["cleanupProven"] is False and
                 "PRIVATE_JOIN_FAILURE" not in json.dumps(RUN_PROGRESS),
                 "offline_emulator_stderr_raising_finish_escaped")
        finally:
            RUN_PROGRESS.clear(); RUN_PROGRESS.update(helper_progress)
        cases+=1

        helper_progress=dict(RUN_PROGRESS)
        helper_progress["cleanupFailureStages"]=list(
            RUN_PROGRESS.get("cleanupFailureStages",[]))
        class CancellationCollector(FinalizeCollector): pass
        try:
            RUN_PROGRESS.clear(); RUN_PROGRESS.update({
              "currentLocale":"my","phase":"avd_prepare","attemptedLocales":[],
              "completedLocales":["en"],"cleanupProven":True,
              "cleanupFailureStages":[]})
            events.clear()
            def cancelling_stop(_proc,stage="child_process_group_stop"):
                events.append("process_group_stop")
                record_cleanup_failure(stage,process_uncertain=True)
                raise Refuse("runner_cancelled")
            globals()["stop_group"]=cancelling_stop
            cleanup_ok,finished=finalize_owned_emulator(
                FinalizeProcess(),CancellationCollector(),None)
            wrapped=cleanup_failure_refusal(finished)
            need(not cleanup_ok and is_runner_cancellation(finished) and
                 events==["process_group_stop","collector_finish","collector_close"] and
                 wrapped.primary_failure=={
                   "kind":"runner_refusal","reasonCode":"runner_cancelled"} and
                 wrapped.cleanup_failure_stages==(
                   "emulator_process_group_stop",),
                 "offline_emulator_stderr_cleanup_cancellation_lost")
        finally:
            RUN_PROGRESS.clear(); RUN_PROGRESS.update(helper_progress)
            globals()["stop_group"]=fixture_stop
        cases+=1

        helper_progress=dict(RUN_PROGRESS)
        helper_progress["cleanupFailureStages"]=list(
            RUN_PROGRESS.get("cleanupFailureStages",[]))
        class CloseCancellationCollector(FinalizeCollector):
            def close_finished_stream(self):
                events.append("collector_close")
                raise Refuse("runner_cancelled")
        try:
            RUN_PROGRESS.clear(); RUN_PROGRESS.update({
              "currentLocale":"my","phase":"avd_prepare","attemptedLocales":[],
              "completedLocales":["en"],"cleanupProven":True,
              "cleanupFailureStages":[]})
            events.clear()
            cleanup_ok,finished=finalize_owned_emulator(
                FinalizeProcess(),CloseCancellationCollector(),None)
            wrapped=cleanup_failure_refusal(finished)
            need(not cleanup_ok and is_runner_cancellation(finished) and
                 events==["process_group_stop","collector_finish","collector_close"] and
                 wrapped.primary_failure=={
                   "kind":"runner_refusal","reasonCode":"runner_cancelled"} and
                 wrapped.cleanup_failure_stages==(
                   "emulator_stderr_collector_stop",),
                 "offline_emulator_stderr_close_cancellation_lost")
        finally:
            RUN_PROGRESS.clear(); RUN_PROGRESS.update(helper_progress)
        cases+=1
    finally:
        globals()["stop_group"]=saved_stop

    saved_progress=dict(RUN_PROGRESS)
    saved_progress["cleanupFailureStages"]=list(
        RUN_PROGRESS.get("cleanupFailureStages",[]))
    try:
        RUN_PROGRESS.clear(); RUN_PROGRESS.update({
          "currentLocale":"my","phase":"avd_prepare","attemptedLocales":[],
          "completedLocales":["en"],"cleanupProven":False,
          "cleanupFailureStages":[]})
        record_cleanup_failure("emulator_stderr_collector_stop")
        wrapped=cleanup_failure_refusal(enriched)
        encoded=json.dumps({"primary":wrapped.primary_failure,
          "child":wrapped.child_failure,"stages":wrapped.cleanup_failure_stages})
        need(str(wrapped)=="owned_cleanup_unproven" and
             wrapped.primary_failure==original.primary_failure and
             wrapped.child_failure==enriched.child_failure and
             wrapped.cleanup_failure_stages==("emulator_stderr_collector_stop",) and
             "PRIVATE" not in encoded,
             "offline_emulator_stderr_cleanup_wrapper")
    finally:
        RUN_PROGRESS.clear(); RUN_PROGRESS.update(saved_progress)
    cases+=1

    source=Path(__file__).read_text("utf-8")
    locale_source=source[source.rindex("def run_locale("):
                         source.rindex("def bounded_time(")]
    finalize_start=source.index("\ndef finalize_owned_emulator(")+1
    finalize_source=source[finalize_start:
                           source.index("\nTABLET_ROTATION_PREFIX=",finalize_start)]
    need(locale_source.count("proc=subprocess.Popen")==1 and
         locale_source.index("stdout=subprocess.PIPE")<
             locale_source.index("stderr=subprocess.STDOUT")<
             locale_source.index("stderr_collector=EmulatorStderrCollector(proc.stdout)")<
             locale_source.index("stderr_collector.start()")<
             locale_source.index("wait_for_owned_emulator_device") and
         locale_source.index("finalize_owned_emulator(")<
             locale_source.index('[str(adb),"kill-server"]') and
         'if is_runner_cancellation(error): raise' in locale_source and
         finalize_source.index('stop_group(proc,"emulator_process_group_stop")')<
             finalize_source.index("stderr_collector.finish()")<
             finalize_source.index("enrich_emulator_process_refusal") and
         '"-port","5554"' in locale_source and
         ADB_DEVICE_READY_SECONDS==90 and EMULATOR_STDERR_JOIN_SECONDS==5,
         "offline_emulator_stderr_lifecycle_or_deadline_changed")
    cases+=1
    deprecated_gpu_mode="swiftshader"+"_"+"indirect"
    need(EMU_VERSION=="37.3.10" and
         EMULATOR_GPU_ARGS==("-gpu","swiftshader") and
         locale_source.count("*EMULATOR_GPU_ARGS")==1 and
         '*EMULATOR_GPU_ARGS,"-accel","on"' in locale_source and
         locale_source.count('"-gpu"')==0 and
         deprecated_gpu_mode not in locale_source and
         deprecated_gpu_mode not in EMULATOR_GPU_ARGS and
         all(mode not in EMULATOR_GPU_ARGS for mode in
             ("auto","host","software")),
         "offline_emulator_gpu_mode_invalid")
    cases+=1
    return cases

def run_emulator_readiness_tests():
    saved_run=globals()["run"]
    saved_monotonic=time.monotonic
    saved_sleep=time.sleep
    cases=0
    class Clock:
        def __init__(self): self.now=100.0; self.sleeps=[]
        def monotonic(self): return self.now
        def sleep(self,value):
            need(type(value) in (int,float) and 0<value<=ADB_DEVICE_POLL_SECONDS,
                 "offline_emulator_readiness_sleep_invalid")
            self.sleeps.append(value); self.now+=value
    class Process:
        def __init__(self,values=(None,)): self.values=list(values); self.polls=0
        def poll(self):
            self.polls+=1
            if len(self.values)>1: return self.values.pop(0)
            return self.values[0]
    def fixture(outputs,clock,calls):
        queue=list(outputs)
        def fixture_run(args,cwd,env,timeout=60,capture=False,*_args,operation=None,**_kwargs):
            need(args==["/adb","devices"] and cwd==Path("/source") and env=={}
                 and type(timeout) in (int,float) and 0<timeout<=5 and capture is True
                 and operation=="adb_devices" and queue,
                 "offline_emulator_readiness_probe_invalid")
            calls.append(timeout)
            value=queue.pop(0)
            if isinstance(value,BaseException): raise value
            if type(value) is tuple:
                value,advance=value
                need(type(advance) in (int,float) and advance>=0,
                     "offline_emulator_readiness_probe_advance_invalid")
                clock.now+=advance
            return value
        globals()["run"]=fixture_run
        time.monotonic=clock.monotonic
        time.sleep=clock.sleep
        return queue
    try:
        positive=((b"List of devices attached\n\n","absent"),
                  (b"List of devices attached\nemulator-5554\toffline\n","offline"),
                  (b"List of devices attached\r\nemulator-5554\tdevice\r\n","device"))
        for raw,expected in positive:
            need(parse_expected_adb_device_state(raw,"emulator-5554")==expected,
                 "offline_adb_device_listing_positive")
            cases+=1

        invalid=(b"",b"x"*(ADB_DEVICE_LIST_LIMIT+1),b"\xff",
          b"private header\n",
          b"List of devices attached\nphysical-device\tdevice\n",
          b"List of devices attached\nemulator-5554\tdevice\nemulator-5554\toffline\n",
          b"List of devices attached\nemulator-5554\tunauthorized\n",
          b"List of devices attached\nemulator-5554\tdevice private-detail\n")
        for raw in invalid:
            try: parse_expected_adb_device_state(raw,"emulator-5554")
            except Refuse as error:
                need(str(error)=="adb_device_listing_invalid" and
                     "private" not in json.dumps({"reason":str(error)}),
                     "offline_adb_device_listing_wrong_reason")
            else: raise Refuse("offline_adb_device_listing_expected_refusal")
            cases+=1

        clock=Clock(); calls=[]
        queue=fixture([positive[2][0]],clock,calls)
        process=Process()
        wait_for_owned_emulator_device(
            process,Path("/adb"),"emulator-5554",Path("/source"),{},190.0)
        need(not queue and len(calls)==1 and not clock.sleeps and process.polls==2,
             "offline_emulator_readiness_immediate_invalid")
        cases+=1

        clock=Clock(); calls=[]
        queue=fixture([positive[0][0],positive[1][0],positive[2][0]],clock,calls)
        process=Process()
        wait_for_owned_emulator_device(
            process,Path("/adb"),"emulator-5554",Path("/source"),{},190.0)
        need(not queue and len(calls)==3 and clock.sleeps==[1,1]
             and process.polls==6,
             "offline_emulator_readiness_transition_invalid")
        cases+=1

        clock=Clock(); calls=[]; fixture([],clock,calls); process=Process((17,))
        try:
            wait_for_owned_emulator_device(
                process,Path("/adb"),"emulator-5554",Path("/source"),{},190.0)
        except Refuse as error:
            need(str(error)=="child_failed" and
                 error.child_failure=={"operation":"emulator_process","exitCode":17} and
                 error.primary_failure=={"kind":"child_exit",
                   "operation":"emulator_process","exitCode":17} and not calls,
                 "offline_emulator_readiness_exit_invalid")
        else: raise Refuse("offline_emulator_readiness_exit_expected_refusal")
        cases+=1

        clock=Clock(); calls=[]
        fixture([positive[0][0]],clock,calls); process=Process((None,17))
        try:
            wait_for_owned_emulator_device(
                process,Path("/adb"),"emulator-5554",Path("/source"),{},190.0)
        except Refuse as error:
            need(error.primary_failure=={"kind":"child_exit",
                   "operation":"emulator_process","exitCode":17} and
                 len(calls)==1 and not clock.sleeps and process.polls==2,
                 "offline_emulator_readiness_late_exit_invalid")
        else: raise Refuse("offline_emulator_readiness_late_exit_expected_refusal")
        cases+=1

        clock=Clock(); calls=[]
        fixture([(positive[0][0],2)],clock,calls); process=Process((None,23))
        try:
            wait_for_owned_emulator_device(
                process,Path("/adb"),"emulator-5554",Path("/source"),{},102.0)
        except Refuse as error:
            need(error.primary_failure=={"kind":"child_exit",
                   "operation":"emulator_process","exitCode":23} and
                 len(calls)==1 and clock.now==102.0 and process.polls==2,
                 "offline_emulator_readiness_deadline_exit_invalid")
        else: raise Refuse("offline_emulator_readiness_deadline_exit_expected_refusal")
        cases+=1

        clock=Clock(); calls=[]
        fixture([(positive[0][0],90)],clock,calls); process=Process()
        try:
            wait_for_owned_emulator_device(
                process,Path("/adb"),"emulator-5554",Path("/source"),{},1000.0)
        except Refuse as error:
            need(error.primary_failure=={"kind":"child_timeout",
                   "operation":"adb_wait_for_device"} and len(calls)==1 and
                 clock.now==190.0 and process.polls==2,
                 "offline_emulator_readiness_ninety_second_cap_invalid")
        else: raise Refuse("offline_emulator_readiness_ninety_second_cap_expected_refusal")
        cases+=1

        clock=Clock(); calls=[]
        fixture([positive[0][0],positive[0][0]],clock,calls); process=Process()
        try:
            wait_for_owned_emulator_device(
                process,Path("/adb"),"emulator-5554",Path("/source"),{},102.0)
        except Refuse as error:
            need(str(error)=="child_timeout" and
                 error.primary_failure=={"kind":"child_timeout",
                                         "operation":"adb_wait_for_device"} and
                 len(calls)==2 and clock.now==102.0,
                 "offline_emulator_readiness_timeout_invalid")
        else: raise Refuse("offline_emulator_readiness_timeout_expected_refusal")
        cases+=1

        clock=Clock(); calls=[]
        probe_timeout=child_timeout_refusal("adb_devices")
        fixture([probe_timeout],clock,calls); process=Process()
        try:
            wait_for_owned_emulator_device(
                process,Path("/adb"),"emulator-5554",Path("/source"),{},190.0)
        except Refuse as error:
            need(error is probe_timeout and len(calls)==1 and not clock.sleeps,
                 "offline_emulator_readiness_probe_timeout_invalid")
        else: raise Refuse("offline_emulator_readiness_probe_timeout_expected_refusal")
        cases+=1

        clock=Clock(); calls=[]
        fixture([positive[2][0]],clock,calls); process=Process()
        wait_for_owned_emulator_device(
            process,Path("/adb"),"emulator-5554",Path("/source"),{},100.25)
        need(len(calls)==1 and math.isclose(calls[0],0.25,rel_tol=0,abs_tol=0.0001),
             "offline_emulator_readiness_global_deadline_invalid")
        cases+=1

        clock=Clock(); calls=[]
        fixture([b"List of devices attached\nprivate-serial\tdevice\n"],clock,calls)
        process=Process()
        try:
            wait_for_owned_emulator_device(
                process,Path("/adb"),"emulator-5554",Path("/source"),{},190.0)
        except Refuse as error:
            encoded=json.dumps({"reason":str(error),"primary":error.primary_failure,
                                "child":error.child_failure})
            need(str(error)=="adb_device_listing_invalid" and
                 "private-serial" not in encoded and len(calls)==1,
                 "offline_emulator_readiness_raw_output_leaked")
        else: raise Refuse("offline_emulator_readiness_listing_expected_refusal")
        cases+=1
        return cases
    finally:
        globals()["run"]=saved_run
        time.monotonic=saved_monotonic
        time.sleep=saved_sleep

def git(root,*args):
    return run(["git",*args],root,os.environ,10,True).decode("ascii").strip()
def source_identity_facts(root,head):
    need(type(head) is str and re.fullmatch(r"[0-9a-f]{40}",head) is not None,
         "source_current_head_invalid")
    ancestry=git(root,"rev-list","--parents","-n","1",head).split()
    need(len(ancestry)==2 and ancestry[0]==head
         and re.fullmatch(r"[0-9a-f]{40}",ancestry[1]) is not None,
         "source_current_parent_invalid")
    current_parent=ancestry[1]
    current_tree=git(root,"rev-parse",head+"^{tree}")
    current_native=git(root,"rev-parse",head+":mobile/shop_pos")
    current_parent_tree=git(root,"rev-parse",current_parent+"^{tree}")
    current_parent_native=git(root,"rev-parse",current_parent+":mobile/shop_pos")
    need(all(type(value) is str and re.fullmatch(r"[0-9a-f]{40}",value) is not None
             for value in (current_tree,current_native,current_parent_tree,
                            current_parent_native)),"source_current_tree_invalid")
    return {"sourceCommit":head,"sourceTree":current_tree,
            "nativeSourceTree":current_native,"sourceParent":current_parent,
            "sourceParentTree":current_parent_tree,
            "sourceParentNativeTree":current_parent_native}

def validate_source_admission(current_head,current_parents,expected_head,
                              current_native,names):
    need(current_head==expected_head and current_parents==[BASE],
         "source_binding_invalid")
    need(current_native==EXPECTED_NATIVE_TREE,
         "source_native_tree_binding_invalid")
    need(type(names) is list and names==[RUNNER_SOURCE_PATH]
         and len(names)<=SOURCE_ADMISSION_MAX_CHANGED_PATHS
         and all(type(name) is str and name and "\\" not in name
                 and not name.startswith("/")
                 and all(part not in ("",".","..") for part in name.split("/"))
                 for name in names)
         and len(names)==len(set(names))
         and all(not name.startswith("mobile/shop_pos/")
                 and name!="mobile/shop_pos"
                 and (name not in SOURCE_ADMISSION_DENIED_PATHS
                      or (name==NATIVE_WORKFLOW.as_posix()
                          and RUNNER_SOURCE_PATH in names
                          and NATIVE_WORKFLOW_SHA==
                              "a3e14f285caf6fc766af82464e91ad04a28389b46f8240a57c83f6bff8bca714"))
                 and not (name.startswith("tools/") and
                          ((name.endswith(".py") and name!=RUNNER_SOURCE_PATH)
                           or name.endswith(TOOLS_IMPORTABLE_BINARY_SUFFIXES)))
                 for name in names),
         "changed_paths_invalid")

def validate_cafe_source_bindings(observed):
    need(type(observed) is dict and observed==CAFE_SOURCE_BINDINGS,
         "cafe_source_bindings_invalid")

def validate_diagnostic_predecessor(value):
    need(value==DIAGNOSTIC_PREDECESSOR,"diagnostic_predecessor_invalid")

def validate_diagnostic_event_binding(before,after,expected_head):
    validate_diagnostic_predecessor(before)
    need(type(after) is str and re.fullmatch(r"[0-9a-f]{40}",after) is not None
         and after==expected_head,"diagnostic_head_invalid")

def validate_private_workflow_context(environment):
    need(type(environment) is dict or environment is os.environ,
         "context_invalid")
    public_only_fields=(
      "QA_PR_NUMBER","QA_BASE_REF","QA_BASE_SHA","QA_HEAD_REF",
      "QA_BASE_REPOSITORY_ID","QA_HEAD_REPOSITORY_ID","QA_DRAFT",
      "QA_DIAGNOSTIC_BEFORE_SHA","QA_DIAGNOSTIC_AFTER_SHA",
    )
    need(all(environment.get(key) in (None,"") for key in public_only_fields),
         "context_invalid")
    workflow_path=".github/workflows/private-shop-android-qa.yml"
    fixed={"QA_EVENT":"workflow_dispatch","QA_ACTION":"",
      "QA_REPOSITORY":"swanhtet01/supermega-shop-builder-bootstrap",
      "QA_REPOSITORY_ID":"1439640138","QA_REPOSITORY_PRIVATE":"true",
      "QA_REF":"refs/heads/main","QA_REF_NAME":"main","QA_REF_TYPE":"branch",
      "QA_WORKFLOW_PATH":workflow_path,
      "QA_WORKFLOW_REF":("swanhtet01/supermega-shop-builder-bootstrap/"+
                         workflow_path+"@refs/heads/main"),
      "QA_ACTOR_ID":"98728123","QA_SENDER_ID":"98728123",
      "QA_SENDER_TYPE":"User","QA_ATTEMPT":"1"}
    need(all(environment.get(k)==v for k,v in fixed.items()),"context_invalid")
    private_head=environment.get("QA_PRIVATE_HEAD_SHA","")
    workflow_sha=environment.get("QA_WORKFLOW_SHA","")
    need(re.fullmatch("[0-9a-f]{40}",private_head) is not None and
         workflow_sha==private_head,"private_workflow_binding_invalid")
    shop_head=environment.get("QA_HEAD_SHA","")
    need(re.fullmatch("[0-9a-f]{40}",shop_head) is not None,
         "private_source_binding_invalid")
    return shop_head

def validate_public_workflow_context(environment):
    need(type(environment) is dict or environment is os.environ,
         "context_invalid")
    private_only_fields=(
      "QA_REPOSITORY_PRIVATE","QA_REF","QA_REF_NAME","QA_REF_TYPE",
      "QA_WORKFLOW_PATH","QA_WORKFLOW_REF","QA_PRIVATE_HEAD_SHA",
      "QA_WORKFLOW_SHA",
    )
    need(all(environment.get(key) in (None,"") for key in private_only_fields),
         "context_invalid")
    fixed={"QA_EVENT":"pull_request","QA_ACTION":"synchronize",
      "QA_REPOSITORY":"swanhtet01/swanhtet01.github.io",
      "QA_REPOSITORY_ID":"1034056731","QA_PR_NUMBER":"752",
      "QA_BASE_REF":BASE_REF,"QA_BASE_SHA":BASE_SHA,
      "QA_HEAD_REF":"codex/postgres17-provenance-integration-20261031",
      "QA_BASE_REPOSITORY_ID":"1034056731",
      "QA_HEAD_REPOSITORY_ID":"1034056731","QA_DRAFT":"true",
      "QA_ACTOR_ID":"98728123","QA_SENDER_ID":"98728123",
      "QA_SENDER_TYPE":"User","QA_ATTEMPT":"1"}
    need(all(environment.get(k)==v for k,v in fixed.items()),"context_invalid")
    public_head=environment.get("QA_HEAD_SHA","")
    need(re.fullmatch("[0-9a-f]{40}",public_head) is not None,
         "public_workflow_binding_invalid")
    return public_head

def validate_workflow_context(environment):
    need(type(environment) is dict or environment is os.environ,
         "context_invalid")
    event=environment.get("QA_EVENT")
    repository=environment.get("QA_REPOSITORY")
    repository_id=environment.get("QA_REPOSITORY_ID")
    if (event,repository,repository_id)==(
        "pull_request","swanhtet01/swanhtet01.github.io","1034056731"):
        return validate_public_workflow_context(environment)
    if (event,repository,repository_id)==(
        "workflow_dispatch","swanhtet01/supermega-shop-builder-bootstrap",
        "1439640138"):
        return validate_private_workflow_context(environment)
    raise Refuse("context_invalid")


# Hash the runner path and content. Mask only its digest declaration
# to avoid self-reference. Raw file digests belong in the detached receipt.
COMPOSITION_SHA256 = "d21e3bdd5423ea57b8611dd4bc233283de652f984eafb3ef11192a85acb521d0"

def composition_digest(root, names):
    digest = hashlib.sha256()
    for name in names:
        path = root / name
        if path.is_symlink() or not path.is_file():
            return None
        data = path.read_bytes()
        if name == RUNNER_SOURCE_PATH:
            pin = ('COMPOSITION_SHA256 = "' + COMPOSITION_SHA256 + '"').encode()
            if data.count(pin) != 1:
                return None
            data = data.replace(pin, b"COMPOSITION_SHA256")
        digest.update(name.encode() + b"\0" + hashlib.sha256(data).digest())
    return digest.hexdigest()

def matches_sync(event, parent, head):
    return (isinstance(event, dict) and event.get("action") == "synchronize"
            and event.get("before") == parent and event.get("after") == head)

OBSERVER_PATHS = (RUNNER_SOURCE_PATH,)

def validate_pg17_identity_chain(parent_commit,entries):
    need(type(parent_commit) is str and "\n\n" in parent_commit,
         "source_pg17_parent_invalid")
    header=parent_commit.split("\n\n",1)[0].splitlines()
    need(header[:2]==["tree "+BASE_TREE,"parent "+PUBLIC_PREDECESSOR]
         and sum(line.startswith("tree ") for line in header)==1
         and sum(line.startswith("parent ") for line in header)==1,
         "source_pg17_parent_invalid")
    expected=["100644 blob "+blob+"\t"+path
              for path,blob in PG17_IDENTITY_POSTIMAGES.items()]
    need(type(entries) is list and entries==expected,
         "source_pg17_postimages_invalid")

def validate_verifier_postimages(entries):
    expected=["100644 blob "+pin[0]+"\t"+path
              for path,pin in VERIFIER_SOURCE_BINDINGS.items()]
    need(type(entries) is list and entries==expected,
         "source_verifier_postimages_invalid")

def check_verifier_worktree(root):
    for name,(_blob,size,digest) in VERIFIER_SOURCE_BINDINGS.items():
        path=root/name
        need(not path.is_symlink() and path.is_file() and
             path.stat().st_size==size,"source_verifier_file_invalid")
        need(hashlib.sha256(path.read_bytes()).hexdigest()==digest,
             "source_verifier_digest_mismatch")

def check_observer(root, head, names):
    need(tuple(names)==OBSERVER_PATHS,"changed_paths_invalid")
    need(git(root,"rev-parse","HEAD^^{tree}")==BASE_TREE and
         git(root,"rev-parse","HEAD^:mobile/shop_pos")==BASE_NATIVE_TREE,
         "source_parent_tree_invalid")
    # fetch-depth: 2 retains exact bf05334b, whose raw header binds public
    # 7f1a6a99. No grandparent fetch or fabricated ancestor is needed. The
    # frozen PG17 postimages stay checked; this grants no rehearsal authority.
    validate_pg17_identity_chain(
        git(root,"cat-file","commit","HEAD^"),
        git(root,"ls-tree","HEAD^","--",*PG17_IDENTITY_POSTIMAGES).splitlines())
    validate_verifier_postimages(
        git(root,"ls-tree","HEAD^","--",*VERIFIER_SOURCE_BINDINGS).splitlines())
    validate_verifier_postimages(
        git(root,"ls-tree","HEAD","--",*VERIFIER_SOURCE_BINDINGS).splitlines())
    check_verifier_worktree(root)
    need(git(root,"diff","--name-status","--no-renames","HEAD^","HEAD").splitlines()
         ==["M\t"+RUNNER_SOURCE_PATH],
         "source_status_invalid")
    entries=git(root,"ls-tree","HEAD","--",*OBSERVER_PATHS).splitlines()
    need(len(entries)==1 and re.fullmatch(
        r"100644 blob [0-9a-f]{40}\t"+re.escape(RUNNER_SOURCE_PATH),entries[0]),
        "source_mode_invalid")
    need(composition_digest(root,names)==COMPOSITION_SHA256,"source_digest_mismatch")
    if os.environ.get("QA_EVENT")=="pull_request":
        try: event=json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes())
        except (KeyError,OSError,ValueError): raise Refuse("source_event_invalid") from None
        need(matches_sync(event,PUBLIC_PREDECESSOR,head),"source_event_invalid")

def check_context(root):
    head=validate_workflow_context(os.environ)
    current_head=git(root,"rev-parse","HEAD")
    ancestry=git(root,"rev-list","--parents","-n","1","HEAD").split()
    need(ancestry and ancestry[0]==current_head,"source_binding_invalid")
    current_parents=ancestry[1:]
    current_native=git(root,"rev-parse","HEAD:mobile/shop_pos")
    names=git(root,"diff-tree","--no-commit-id","--name-only","-r","HEAD").splitlines()
    validate_source_admission(
        current_head,current_parents,head,current_native,names)
    check_observer(root,head,names)
    need(git(root,"status","--porcelain","--untracked-files=all")=="","checkout_dirty")
    return head

def valid_sha(value):
    return type(value) is str and re.fullmatch("[0-9a-f]{64}",value) is not None

def validate_source_digest(actual,expected):
    need(valid_sha(actual) and valid_sha(expected) and actual==expected,
         "source_digest_mismatch")

def check_source(root):
    need(all(valid_sha(v) for v in (TEST_SHA,PUB_SHA,LOCK_SHA,WIDGET_TEST_SHA,ENROLLMENT_STORE_TEST_SHA,CART_HEIGHT_TEST_SHA,SHOP_TODAY_SHA,MAIN_SHA,PRINTER_SERVICES_SHA,RECENT_SALES_SHA,CATALOG_SEARCH_SHA,STOCK_SCREEN_SHA,CATALOG_SEARCH_TEST_SHA,SHOP_TODAY_CASH_SHIFT_TEST_SHA,SHOP_DATABASE_SHA,WORKFLOW_SHA,NATIVE_WORKFLOW_SHA,ANDROID_QA_RETRY_HELPER_SHA,BUILD_IDENTITY_GENERATOR_SHA,CURRENT_STATUS_SHA,IMAGE_SHA256,
         IMAGE_ARCHIVE_SHA256,IMAGE_MANIFEST_SHA256,
         *CAFE_SOURCE_BINDINGS.values())),"source_bindings_pending")
    for path,digest in ((TEST,TEST_SHA),(PUB,PUB_SHA),(LOCK,LOCK_SHA),(WIDGET_TEST,WIDGET_TEST_SHA),(ENROLLMENT_STORE_TEST,ENROLLMENT_STORE_TEST_SHA),(CART_HEIGHT_TEST,CART_HEIGHT_TEST_SHA),(SHOP_TODAY,SHOP_TODAY_SHA),(MAIN,MAIN_SHA),(PRINTER_SERVICES,PRINTER_SERVICES_SHA),(RECENT_SALES,RECENT_SALES_SHA),(CATALOG_SEARCH,CATALOG_SEARCH_SHA),(STOCK_SCREEN,STOCK_SCREEN_SHA),(CATALOG_SEARCH_TEST,CATALOG_SEARCH_TEST_SHA),(SHOP_TODAY_CASH_SHIFT_TEST,SHOP_TODAY_CASH_SHIFT_TEST_SHA),(SHOP_DATABASE,SHOP_DATABASE_SHA),(WORKFLOW,WORKFLOW_SHA),(NATIVE_WORKFLOW,NATIVE_WORKFLOW_SHA),(ANDROID_QA_RETRY_HELPER,ANDROID_QA_RETRY_HELPER_SHA),(BUILD_IDENTITY_GENERATOR,BUILD_IDENTITY_GENERATOR_SHA),(CURRENT_STATUS,CURRENT_STATUS_SHA)):
        full=root/path
        need(full.is_file() and not full.is_symlink(),"source_file_invalid")
        run(["git","ls-files","--error-unmatch",str(path)],root,os.environ,10)
        validate_source_digest(file_sha(full),digest)
    observed_cafe_sources={}
    for relative in CAFE_SOURCE_BINDINGS:
        path=Path(relative); full=root/path
        need(full.is_file() and not full.is_symlink(),"source_file_invalid")
        run(["git","ls-files","--error-unmatch",str(path)],root,os.environ,10)
        observed_cafe_sources[relative]=file_sha(full)
    validate_cafe_source_bindings(observed_cafe_sources)
    test_text=(root/TEST).read_text("utf-8")
    required=("binding.reportData",*sorted(REPORT_KEYS))
    need(all(token in test_text for token in required)
         and "SHOP_AVD_PROFILE_ID" in test_text,"test_report_contract_invalid")
    widget_text=(root/WIDGET_TEST).read_text("utf-8")
    need("task rail keeps every destination reachable at the cash-dialog height" in widget_text
         and "Size(190, 92)" in widget_text
         and "settings.hitTestable()" in widget_text,
         "task_rail_regression_contract_invalid")
    shop_today_text=(root/SHOP_TODAY).read_text("utf-8")
    need("scrollable: true" in shop_today_text
         and "minExtendedWidth: 190" in shop_today_text,
         "task_rail_source_contract_invalid")
    current_status_text=(root/CURRENT_STATUS).read_text("utf-8")
    need("Last verified: 2026-11-30" in current_status_text
         and "database_rehearsal_evidence_stale" in current_status_text
         and "190 × 92 logical dp" in current_status_text,
         "current_status_contract_invalid")
    pub_text=(root/PUB).read_text("utf-8")
    need(re.search(r"(?m)^dev_dependencies:\s*$",pub_text)
         and re.search(r"(?m)^  integration_test:\s*\n    sdk: flutter\s*$",pub_text),
         "integration_test_pubspec_invalid")
    lock_text=(root/LOCK).read_text("utf-8")
    match=re.search(r"(?m)^  integration_test:\r?\n((?:^    [^\n]*\r?\n)+)",lock_text)
    need(match is not None
         and re.search(r"(?m)^    source: sdk\r?$",match.group(1))
         and re.search(r"(?m)^    dependency: [\"']?direct dev[\"']?\r?$",match.group(1)),
         "integration_test_lock_invalid")
    need(len(IMAGE_FILES)==24 and len(set(IMAGE_FILES))==24
         and sum(item[0] for item in IMAGE_FILES.values())==IMAGE_EXPANDED_BYTES
         and IMAGE_ARCHIVE_URL.endswith("/"+IMAGE_ARCHIVE)
         and IMAGE_FILES.get("x86_64/system.img")==
             (1622147072,IMAGE_SHA256),"image_member_manifest_invalid")
    return LOCK_SHA
DRIVER_SOURCE = """import 'dart:convert';
import 'dart:io';
import 'package:integration_test/integration_test_driver.dart';

const reportPrefix = 'SUPERMEGA_FIRST_SALE_REPORT:';
const reportKeys = <String>{
  'scenario',
  'locale',
  'productSeeded',
  'explicitTestTapCalls',
  'textEntryCalls',
  'appMainToSaleCompletionMilliseconds',
  'appMainToFinalDatabaseAssertionsMilliseconds',
  'appMainToSavedReceiptAssertionsMilliseconds',
  'savedReceiptUiBoundToPersistedSale',
  'newConnectionSameOsProcess',
  'osProcessRestartProven',
  'restartCheckpointSha256',
  'merchantAcceptance',
  'promotionEligible',
  'tabletEvidence',
};

const restartReportKeys = <String>{
  'scenario',
  'locale',
  'restartCheckpointSha256',
  'restartAssertionsCompleted',
  'osProcessRestartProven',
  'merchantAcceptance',
  'promotionEligible',
};

const tabletEvidenceKeys = <String>{
  'profileId',
  'portrait',
  'landscape',
  'basketPreservedOnRotation',
  'basketLayoutBeforeRotation',
  'basketLayoutAfterRotation',
  'crossLayoutTransferObserved',
  'basketContentsBeforeRotation',
  'basketContentsAfterRotation',
  'salesBeforeRotation',
  'salesAfterRotation',
  'receiptsBeforeRotation',
  'receiptsAfterRotation',
  'stockBeforeRotation',
  'stockAfterRotation',
  'reviewTargetMinDpBeforeRotation',
  'reviewTargetMinDpAfterRotation',
  'cashTargetMinDpBeforeRotation',
  'cashTargetMinDpAfterRotation',
  'confirmTargetMinDp',
  'receiptTargetMinDp',
  'imeStatus',
  'imeViewInsetsBottom',
  'dialogReachable',
  'primaryCtaReachable',
};

Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 6),
  responseDataCallback: (Map<String, dynamic>? data) async {
    if (data != null &&
        data['scenario'] == 'first_sale_restart_verification') {
      if (data.keys.toSet().length != restartReportKeys.length ||
          !data.keys.toSet().containsAll(restartReportKeys) ||
          data['locale'] is! String ||
          !const {'en', 'my'}.contains(data['locale']) ||
          data['restartCheckpointSha256'] is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(
            data['restartCheckpointSha256'] as String,
          ) ||
          data['restartAssertionsCompleted'] != true ||
          data['osProcessRestartProven'] != false ||
          data['merchantAcceptance'] != 'NOT_RUN' ||
          data['promotionEligible'] != false) {
        throw StateError('restart integration report values invalid');
      }
      stdout.writeln(reportPrefix + jsonEncode(<String, dynamic>{
        for (final String key in restartReportKeys) key: data[key],
      }));
      return;
    }
    if (data == null ||
        data.keys.toSet().length != reportKeys.length ||
        !data.keys.toSet().containsAll(reportKeys)) {
      throw StateError('integration report shape invalid');
    }
    if (data['scenario'] != 'first_product_and_cash_sale' ||
        data['locale'] is! String ||
        data['productSeeded'] != false ||
        data['explicitTestTapCalls'] is! int ||
        data['textEntryCalls'] is! int ||
        data['appMainToSaleCompletionMilliseconds'] is! int ||
        data['appMainToFinalDatabaseAssertionsMilliseconds'] is! int ||
        data['appMainToSavedReceiptAssertionsMilliseconds'] is! int ||
        data['savedReceiptUiBoundToPersistedSale'] != true ||
        data['newConnectionSameOsProcess'] != true ||
        data['osProcessRestartProven'] != false ||
        data['restartCheckpointSha256'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(
          data['restartCheckpointSha256'] as String,
        ) ||
        data['merchantAcceptance'] != 'NOT_RUN' ||
        data['promotionEligible'] != false ||
        data['tabletEvidence'] is! Map) {
      throw StateError('integration report values invalid');
    }
    final tablet = data['tabletEvidence'] as Map;
    final beforeLayout = tablet['basketLayoutBeforeRotation'];
    final afterLayout = tablet['basketLayoutAfterRotation'];
    if (tablet.keys.toSet().length != tabletEvidenceKeys.length ||
        !tablet.keys.toSet().containsAll(tabletEvidenceKeys) ||
        tablet['profileId'] != 'medium_tablet' ||
        !const {'compact', 'split'}.contains(beforeLayout) ||
        !const {'compact', 'split'}.contains(afterLayout) ||
        tablet['crossLayoutTransferObserved'] != (beforeLayout != afterLayout)) {
      throw StateError('tablet report shape invalid');
    }
    stdout.writeln(reportPrefix + jsonEncode(<String, dynamic>{
      for (final String key in reportKeys) key: data[key],
    }));
  },
);
"""

def _unique_json_pairs(pairs):
    result={}
    for key,value in pairs:
        need(key not in result,"report_json_duplicate_key")
        result[key]=value
    return result

TABLET_VIEWPORT_KEYS=frozenset((
 "physicalWidth","physicalHeight","logicalWidth","logicalHeight","devicePixelRatio",
 "paddingLeft","paddingTop","paddingRight","paddingBottom",
 "viewPaddingLeft","viewPaddingTop","viewPaddingRight","viewPaddingBottom",
 "viewInsetsLeft","viewInsetsTop","viewInsetsRight","viewInsetsBottom","textScaleAt14"))
TABLET_BASKET_CONTENT_KEYS=frozenset(("productName","quantity","totalMmk"))
TABLET_EVIDENCE_KEYS=frozenset((
 "profileId","portrait","landscape","basketPreservedOnRotation",
 "basketLayoutBeforeRotation","basketLayoutAfterRotation","crossLayoutTransferObserved",
 "basketContentsBeforeRotation","basketContentsAfterRotation",
 "salesBeforeRotation","salesAfterRotation","receiptsBeforeRotation","receiptsAfterRotation",
 "stockBeforeRotation","stockAfterRotation",
 "reviewTargetMinDpBeforeRotation","reviewTargetMinDpAfterRotation",
 "cashTargetMinDpBeforeRotation","cashTargetMinDpAfterRotation",
 "confirmTargetMinDp","receiptTargetMinDp","imeStatus","imeViewInsetsBottom",
 "dialogReachable","primaryCtaReachable"))
def _finite_number(value):
 return type(value) in (int,float) and math.isfinite(value)
def validate_tablet_evidence(value):
 need(type(value) is dict and set(value)==TABLET_EVIDENCE_KEYS and
      value.get("profileId")==TABLET_DEVICE_ID and
      value.get("basketPreservedOnRotation") is True and
      value.get("dialogReachable") is True and
      value.get("primaryCtaReachable") is True,
      "test_tablet_evidence_invalid")
 for orientation,landscape in (("portrait",False),("landscape",True)):
  view=value.get(orientation)
  need(type(view) is dict and set(view)==TABLET_VIEWPORT_KEYS and
       type(view.get("physicalWidth")) is int and view["physicalWidth"]>0 and
       type(view.get("physicalHeight")) is int and view["physicalHeight"]>0,
       "test_tablet_evidence_invalid")
  numbers=[view[k] for k in TABLET_VIEWPORT_KEYS-{"physicalWidth","physicalHeight"}]
  need(all(_finite_number(x) for x in numbers) and
       view["logicalWidth"]>0 and view["logicalHeight"]>0 and
       view["devicePixelRatio"]>0 and
       abs(view["physicalWidth"]-view["logicalWidth"]*view["devicePixelRatio"])<=1.0 and
       abs(view["physicalHeight"]-view["logicalHeight"]*view["devicePixelRatio"])<=1.0 and
       all(view[k]>=0 for k in TABLET_VIEWPORT_KEYS if k.startswith(("padding","viewPadding","viewInsets"))) and
       view["textScaleAt14"]>=16 and
       ((view["logicalWidth"]>view["logicalHeight"]) is landscape) and
       min(view["logicalWidth"],view["logicalHeight"])>=600 and
       max(view["logicalWidth"],view["logicalHeight"])>=700,
       "test_tablet_evidence_invalid")
 for key in ("salesBeforeRotation","salesAfterRotation","receiptsBeforeRotation",
             "receiptsAfterRotation","stockBeforeRotation","stockAfterRotation"):
  need(type(value.get(key)) is int,"test_tablet_evidence_invalid")
 need(value["salesBeforeRotation"]==value["salesAfterRotation"]==0 and
      value["receiptsBeforeRotation"]==value["receiptsAfterRotation"]==0 and
      value["stockBeforeRotation"]==value["stockAfterRotation"]==3,
      "test_tablet_rotation_effect_invalid")
 before_layout=value.get("basketLayoutBeforeRotation")
 after_layout=value.get("basketLayoutAfterRotation")
 need(before_layout in ("compact","split") and after_layout in ("compact","split") and
      type(value.get("crossLayoutTransferObserved")) is bool and
      value["crossLayoutTransferObserved"] is (before_layout != after_layout),
      "test_tablet_layout_invalid")
 expected_contents={"productName":"Tea","quantity":1,"totalMmk":2500}
 for key in ("basketContentsBeforeRotation","basketContentsAfterRotation"):
  contents=value.get(key)
  need(type(contents) is dict and set(contents)==TABLET_BASKET_CONTENT_KEYS and
       type(contents.get("productName")) is str and
       type(contents.get("quantity")) is int and type(contents.get("totalMmk")) is int and
       contents==expected_contents,
       "test_tablet_basket_contents_invalid")
 need(value["basketContentsBeforeRotation"]==value["basketContentsAfterRotation"],
      "test_tablet_basket_contents_invalid")
 for key,layout in (("reviewTargetMinDpBeforeRotation",before_layout),
                    ("reviewTargetMinDpAfterRotation",after_layout)):
  target=value.get(key)
  if layout=="compact":
   need(_finite_number(target) and target>=48,"test_tablet_target_invalid")
  else:
   need(target is None,"test_tablet_target_invalid")
 for key in ("cashTargetMinDpBeforeRotation","cashTargetMinDpAfterRotation",
             "confirmTargetMinDp","receiptTargetMinDp"):
  need(_finite_number(value.get(key)) and value[key]>=48,"test_tablet_target_invalid")
 need(value.get("imeStatus") in ("observed","NOT_RUN") and
      _finite_number(value.get("imeViewInsetsBottom")) and value["imeViewInsetsBottom"]>=0 and
      ((value["imeStatus"]=="observed" and value["imeViewInsetsBottom"]>0) or
       (value["imeStatus"]=="NOT_RUN" and value["imeViewInsetsBottom"]==0)),
      "test_tablet_ime_invalid")

def parse_report(stdout_bytes,stderr_bytes,locale):
    marker=REPORT_PREFIX.encode("ascii")
    found=[]
    for raw in (stdout_bytes,stderr_bytes):
        for line in raw.splitlines():
            if line.startswith(marker):
                found.append(line[len(marker):])
    need(len(found)==1,"test_report_missing_or_ambiguous")
    try:
        report=json.loads(found[0].decode("utf-8","strict"),
                          object_pairs_hook=_unique_json_pairs)
    except Refuse: raise
    except Exception: raise Refuse("test_report_invalid") from None
    need(type(report) is dict and set(report)==REPORT_KEYS,
         "test_report_shape_invalid")
    validate_tablet_evidence(report.get("tabletEvidence"))
    need(report.get("scenario")=="first_product_and_cash_sale"
         and report.get("locale")==locale and locale in ("en","my")
         and report.get("productSeeded") is False
         and report.get("savedReceiptUiBoundToPersistedSale") is True
         and report.get("newConnectionSameOsProcess") is True
         and report.get("osProcessRestartProven") is False
         and type(report.get("restartCheckpointSha256")) is str
         and re.fullmatch(r"[0-9a-f]{64}",report["restartCheckpointSha256"]) is not None
         and report.get("merchantAcceptance")=="NOT_RUN"
         and report.get("promotionEligible") is False,
         "test_report_values_invalid")
    for key in ("explicitTestTapCalls","textEntryCalls",
                "appMainToSaleCompletionMilliseconds",
                "appMainToFinalDatabaseAssertionsMilliseconds",
                "appMainToSavedReceiptAssertionsMilliseconds"):
        need(type(report.get(key)) is int and 0<=report[key]<=15*60*1000,
             "test_report_metric_invalid")
    need(1<=report["explicitTestTapCalls"]<=128
         and 1<=report["textEntryCalls"]<=128
         and report["appMainToSaleCompletionMilliseconds"]<=
             report["appMainToFinalDatabaseAssertionsMilliseconds"]<=
             report["appMainToSavedReceiptAssertionsMilliseconds"],
         "test_report_metric_invalid")
    return {key:report[key] for key in sorted(REPORT_KEYS)}


def run_kvm_acl_phase_observation_tests():
    global RUN_PROGRESS
    saved_progress=RUN_PROGRESS
    cases=0
    def reset_progress():
        globals()["RUN_PROGRESS"]={
            "currentLocale":None,"phase":"not_started",
            "attemptedLocales":[],"completedLocales":[],
            "completedLocaleEvidence":[],"cleanupProven":True,
            "cleanupFailureStages":[],
        }
    try:
        for locale_order in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER):
            reset_progress()
            for locale in locale_order:
                for phase in KVM_ACL_PHASES:
                    record_kvm_acl_phase_observation(
                        locale,phase,"granted","exact")
                validate_kvm_acl_phase_observations(locale,True)
            observations=RUN_PROGRESS["kvmAclPhaseObservations"]
            encoded=json.dumps(observations,sort_keys=True,separators=(",",":"))
            need(len(observations)==KVM_ACL_PHASE_OBSERVATION_LIMIT and
                 all(set(item)=={
                   "locale","phase","category","difference","rawDetailIncluded"
                 } and item["rawDetailIncluded"] is False
                 for item in observations) and
                 "/dev/kvm" not in encoded and "setfacl" not in encoded,
                 "offline_kvm_acl_phase_complete_invalid")
        cases+=1

        reset_progress()
        for phase in (
          "before_launch","after_boot_device_admission",
          "before_owned_teardown","after_owned_teardown"):
            record_kvm_acl_phase_observation("en",phase,"granted","exact")
        try: validate_kvm_acl_phase_observations("en",True)
        except Refuse as error:
            need(str(error)=="kvm_acl_phase_sequence_incomplete",
                 "offline_kvm_acl_phase_missing_wrong_reason")
        else: raise Refuse("offline_kvm_acl_phase_missing_expected_refusal")
        cases+=1

        for phases in (
          ("before_launch","before_launch"),
          ("after_boot_device_admission","before_launch")):
            reset_progress()
            record_kvm_acl_phase_observation(
                "en",phases[0],"granted","exact")
            try:
                record_kvm_acl_phase_observation(
                    "en",phases[1],"granted","exact")
            except Refuse as error:
                need(str(error)=="kvm_acl_phase_order_invalid",
                     "offline_kvm_acl_phase_order_wrong_reason")
            else: raise Refuse("offline_kvm_acl_phase_order_expected_refusal")
        cases+=1

        reset_progress()
        RUN_PROGRESS["cleanupProven"]=False
        RUN_PROGRESS["cleanupFailureStages"]=["adb_server_stop"]
        RUN_PROGRESS["ownedChildCleanupUncertain"]=True
        for phase in ("before_owned_teardown","after_owned_teardown"):
            record_kvm_acl_phase_observation(
                "my",phase,"acl_read_failed","unclassified")
        validate_kvm_acl_phase_observations("my",False)
        source=Path(__file__).read_text("utf-8")
        locale_source=source[source.rindex("def run_locale("):
                             source.rindex("def bounded_time(")]
        ordered=(
          'kvm.observe_phase(locale,"before_launch")',
          'kvm.observe_phase(locale,"after_boot_device_admission")',
          'kvm.observe_phase(locale,"after_flutter")',
          'kvm.observe_phase(locale,"before_owned_teardown")',
          'kvm.observe_phase(locale,"after_owned_teardown")',
        )
        positions=[locale_source.index(token) for token in ordered]
        need(positions==sorted(positions) and
             RUN_PROGRESS["cleanupProven"] is False and
             RUN_PROGRESS["cleanupFailureStages"]==["adb_server_stop"] and
             RUN_PROGRESS["ownedChildCleanupUncertain"] is True,
             "offline_kvm_acl_phase_cleanup_neutral_invalid")
        cases+=1
    finally:
        RUN_PROGRESS=saved_progress
    return cases

def run_verifier_admission_tests(root):
    # Same check_observer inputs used by the mounted check_context path.
    entries=["100644 blob "+pin[0]+"\t"+name
             for name,pin in VERIFIER_SOURCE_BINDINGS.items()]
    need(list(VERIFIER_SOURCE_BINDINGS)==[
        "docs/SHOP-NATIVE-SIGNING-READBACK.md",
        "tools/verify_shop_android_release_artifact.py",
        "tools/verify_shop_android_release_artifact_test.py"],
        "offline_verifier_paths_invalid")
    validate_verifier_postimages(entries)
    check_verifier_worktree(root)
    cases=2
    mutations=[None,tuple(entries),[],entries[:-1],entries+entries[:1],
               list(reversed(entries)),entries+["100644 blob "+"0"*40+"\textra"]]
    for index in range(len(entries)):
        for altered in (entries[index].replace("100644","100755",1),
                        entries[index].replace("100644","120000",1),
                        entries[index].replace(entries[index].split()[2],"0"*40,1)):
            mutation=list(entries); mutation[index]=altered; mutations.append(mutation)
    for mutation in mutations:
        try: validate_verifier_postimages(mutation)
        except Refuse as error:
            need(str(error)=="source_verifier_postimages_invalid",
                 "offline_verifier_postimage_wrong_reason")
        else: raise Refuse("offline_verifier_postimage_expected_refusal")
        cases+=1
    with tempfile.TemporaryDirectory(prefix="shop-verifier-pins-") as temporary:
        fixture=Path(temporary)
        for name in VERIFIER_SOURCE_BINDINGS:
            path=fixture/name; path.parent.mkdir(parents=True,exist_ok=True)
            path.write_bytes((root/name).read_bytes())
        check_verifier_worktree(fixture); cases+=1
        for name in VERIFIER_SOURCE_BINDINGS:
            path=fixture/name; original=path.read_bytes()
            for mode,reason in (("bytes","source_verifier_digest_mismatch"),
                                ("size","source_verifier_file_invalid"),
                                ("missing","source_verifier_file_invalid"),
                                ("link","source_verifier_file_invalid")):
                if mode=="bytes": path.write_bytes(bytes([original[0]^1])+original[1:])
                elif mode=="size": path.write_bytes(original+b"x")
                elif mode=="missing": path.unlink()
                else:
                    path.unlink(); path.symlink_to(root/name)
                try: check_verifier_worktree(fixture)
                except Refuse as error:
                    need(str(error)==reason,"offline_verifier_file_wrong_reason")
                else: raise Refuse("offline_verifier_file_expected_refusal")
                finally:
                    if path.is_symlink(): path.unlink()
                    path.write_bytes(original)
                cases+=1
    return cases

def run_pg17_identity_chain_tests():
    parent=("tree "+BASE_TREE+"\nparent "+PUBLIC_PREDECESSOR+
            "\nauthor Synthetic Fixture <fixture@example.invalid> 0 +0000\n"+
            "committer Synthetic Fixture <fixture@example.invalid> 0 +0000\n\n"+
            "Reviewed identity parent\n")
    entries=["100644 blob "+blob+"\t"+path
             for path,blob in PG17_IDENTITY_POSTIMAGES.items()]
    need(len(entries)==6 and list(PG17_IDENTITY_POSTIMAGES)==
         sorted(PG17_IDENTITY_POSTIMAGES),"offline_pg17_path_contract_invalid")
    validate_pg17_identity_chain(parent,entries)
    cases=1
    for altered in (
      None,"",parent.replace("\n\n","\n"),
      parent.replace(BASE_TREE,"0"*40),
      parent.replace(PUBLIC_PREDECESSOR,"1"*40),
      parent.replace("parent "+PUBLIC_PREDECESSOR+"\n",""),
      parent.replace("\nauthor ","\nparent "+BASE+"\nauthor "),
      parent.replace("\nauthor ","\ntree "+BASE_TREE+"\nauthor "),
    ):
        try: validate_pg17_identity_chain(altered,entries)
        except Refuse as error:
            need(str(error)=="source_pg17_parent_invalid",
                 "offline_pg17_parent_wrong_reason")
        else: raise Refuse("offline_pg17_parent_expected_refusal")
        cases+=1
    altered_entries=[None,tuple(entries),[],entries[:-1],entries+entries[:1],
                     list(reversed(entries))]
    for index in range(len(entries)):
        mutated=list(entries)
        mutated[index]=mutated[index].replace(
            list(PG17_IDENTITY_POSTIMAGES.values())[index],"0"*40)
        altered_entries.append(mutated)
    for old,new in (("100644","100755"),("100644","120000"),
                    (" blob "," tree "),
                    (next(iter(PG17_IDENTITY_POSTIMAGES)),"unreviewed.json")):
        altered_entries.append([entries[0].replace(old,new),*entries[1:]])
    for altered in altered_entries:
        try: validate_pg17_identity_chain(parent,altered)
        except Refuse as error:
            need(str(error)=="source_pg17_postimages_invalid",
                 "offline_pg17_postimages_wrong_reason")
        else: raise Refuse("offline_pg17_postimages_expected_refusal")
        cases+=1
    return cases

def run_self_tests():
    need(len(IMAGE_FILES)==24 and sum(item[0] for item in IMAGE_FILES.values())==IMAGE_EXPANDED_BYTES
         and IMAGE_FILES["x86_64/system.img"]==(1622147072,IMAGE_SHA256),
         "offline_image_manifest_fixture")
    common_view={"devicePixelRatio":1.0,"paddingLeft":0.0,"paddingTop":24.0,
       "paddingRight":0.0,"paddingBottom":0.0,"viewPaddingLeft":0.0,
       "viewPaddingTop":24.0,"viewPaddingRight":0.0,"viewPaddingBottom":0.0,
       "viewInsetsLeft":0.0,"viewInsetsTop":0.0,"viewInsetsRight":0.0,
       "viewInsetsBottom":0.0,"textScaleAt14":18.2}
    tablet_fixture={"profileId":TABLET_DEVICE_ID,
       "portrait":{**common_view,"physicalWidth":800,"physicalHeight":1280,
                   "logicalWidth":800.0,"logicalHeight":1280.0},
       "landscape":{**common_view,"physicalWidth":1280,"physicalHeight":800,
                    "logicalWidth":1280.0,"logicalHeight":800.0},
       "basketPreservedOnRotation":True,
       "basketLayoutBeforeRotation":"split","basketLayoutAfterRotation":"split",
       "crossLayoutTransferObserved":False,
       "basketContentsBeforeRotation":{"productName":"Tea","quantity":1,"totalMmk":2500},
       "basketContentsAfterRotation":{"productName":"Tea","quantity":1,"totalMmk":2500},
       "salesBeforeRotation":0,"salesAfterRotation":0,
       "receiptsBeforeRotation":0,"receiptsAfterRotation":0,"stockBeforeRotation":3,
       "stockAfterRotation":3,"reviewTargetMinDpBeforeRotation":None,
       "reviewTargetMinDpAfterRotation":None,"cashTargetMinDpBeforeRotation":48.0,
       "cashTargetMinDpAfterRotation":48.0,"confirmTargetMinDp":48.0,
       "receiptTargetMinDp":48.0,"imeStatus":"observed","imeViewInsetsBottom":300.0,
       "dialogReachable":True,"primaryCtaReachable":True}
    valid={"scenario":"first_product_and_cash_sale","locale":"en","productSeeded":False,
       "explicitTestTapCalls":8,"textEntryCalls":5,
       "appMainToSaleCompletionMilliseconds":1000,
       "appMainToFinalDatabaseAssertionsMilliseconds":2000,
       "appMainToSavedReceiptAssertionsMilliseconds":2500,
       "savedReceiptUiBoundToPersistedSale":True,"newConnectionSameOsProcess":True,
       "osProcessRestartProven":False,"restartCheckpointSha256":"a"*64,
       "merchantAcceptance":"NOT_RUN",
       "promotionEligible":False,"tabletEvidence":tablet_fixture}
    encoded=json.dumps(valid,separators=(",",":")).encode()
    parse_report(REPORT_PREFIX.encode()+encoded+b"\n",b"","en")
    cases=2
    completed_evidence_cases=run_completed_locale_evidence_tests(valid)
    need(completed_evidence_cases==11,
         "offline_completed_locale_evidence_case_count")
    cases+=completed_evidence_cases
    restart_cases=run_restart_contract_tests(valid)
    need(restart_cases==77,"offline_restart_contract_case_count")
    cases+=restart_cases
    progress_cases=(
      ({"completedLocales":[],"attemptedLocales":[],"currentLocale":None,
        "phase":"host_preflight","cleanupProven":True},"setup_failed"),
      ({"completedLocales":[],"attemptedLocales":[],"currentLocale":"my",
        "phase":"avd_prepare","cleanupProven":True},"first_locale_failed"),
      ({"completedLocales":[],"attemptedLocales":["my"],"currentLocale":"my",
        "phase":"test_running","cleanupProven":True},"first_locale_failed"),
      ({"completedLocales":["my"],"attemptedLocales":["my"],"currentLocale":None,
        "phase":"locale_complete","cleanupProven":True},"between_locales_failed"),
      ({"completedLocales":["my"],"attemptedLocales":["my"],"currentLocale":"en",
        "phase":"avd_prepare","cleanupProven":True},"second_locale_failed"),
      ({"completedLocales":["my","en"],"attemptedLocales":["my","en"],
        "currentLocale":None,"phase":"locale_complete","cleanupProven":True},
       "both_locales_completed"),
      ({"completedLocales":[],"attemptedLocales":[],"currentLocale":"my",
        "phase":"avd_prepare","cleanupProven":False},"cleanup_unproven"),
      ({"completedLocales":["en"],"attemptedLocales":["en"],"currentLocale":"my",
        "phase":"avd_prepare","cleanupProven":True},"progress_invalid"),
    )
    for progress,classification in progress_cases:
        need(locale_progress_classification(progress,DIAGNOSTIC_LOCALE_ORDER)==
             classification,"offline_locale_order_classification_invalid")
        cases+=1
    need(progress_execution_state(progress_cases[1][0],DIAGNOSTIC_LOCALE_ORDER)==
         "not_started" and
         progress_execution_state(progress_cases[2][0],DIAGNOSTIC_LOCALE_ORDER)==
         "possible" and
         progress_execution_state(progress_cases[5][0],DIAGNOSTIC_LOCALE_ORDER)==
         "completed","offline_locale_order_execution_state_invalid")
    cases+=1
    diagnostic=diagnostic_record("diagnostic_completed",
      runProgress=progress_cases[5][0],authority=True,promotionEligible=True,
      installedQa=True,merchantAcceptance=True,diagnosticOnly=False,
      acceptanceEvaluated=True,firstSaleAccepted=True)
    need(diagnostic["schema"]=="supermega.first_sale_locale_order_diagnostic.v1"
         and diagnostic["classification"]=="both_locales_completed"
         and diagnostic["localeOrder"]==["my","en"]
         and diagnostic["diagnosticOnly"] is True
         and diagnostic["acceptanceEvaluated"] is False
         and diagnostic["firstSaleAccepted"] is False
         and all(diagnostic[key] is False for key in FALSE),
         "offline_locale_order_diagnostic_authority_invalid")
    cases+=1
    root=Path(__file__).resolve().parents[1]
    workflow=(root/WORKFLOW).read_text("utf-8")
    source=Path(__file__).read_text("utf-8")
    execute_source=source[source.rindex("def execute("):
                          source.rindex("def install_cancel_handlers(")]
    need(workflow.count("python3 tools/run_shop_first_sale_integration.py --run")==1
         and workflow.count("--diagnose-locale-order")==1
         and workflow.count("needs: first-sale")==1
         and workflow.count("always() &&")==1
         and workflow.count("needs.first-sale.result == 'success'")==1
         and workflow.count("needs.first-sale.result == 'failure'")==1
         and "needs.first-sale.result == 'cancelled'" not in workflow
         and "needs.first-sale.result == 'skipped'" not in workflow
         and "continue-on-error" not in workflow
         and workflow.count(
             f"github.event.before == '{DIAGNOSTIC_PREDECESSOR}'")==1
         and "55bfab53a8a36287f216e0ab865bb2d0fd695ec5" not in workflow
         and workflow.count(
             "github.event.after == github.event.pull_request.head.sha")==1
         and "QA_DIAGNOSTIC_BEFORE_SHA: ${{ github.event.before }}" in workflow
         and "QA_DIAGNOSTIC_AFTER_SHA: ${{ github.event.after }}" in workflow
         and "actions/upload-artifact" not in workflow
         and "for locale in locale_order:" in execute_source
         and "execute(root,head,lock,ACCEPTANCE_LOCALE_ORDER)" in source
         and "execute(root,head,lock,DIAGNOSTIC_LOCALE_ORDER)" in source
         and "head=validate_workflow_context(os.environ)" in source,
         "offline_locale_order_workflow_contract_invalid")
    cases+=1
    saved_git=git
    fixture_head="1"*40
    fixture_tree="2"*40
    fixture_native="3"*40
    fixture_parent="4"*40
    fixture_parent_tree="5"*40
    fixture_parent_native="6"*40
    def fixture_git(_root,*args):
        if args==("rev-list","--parents","-n","1",fixture_head):
            return fixture_head+" "+fixture_parent
        if args==("rev-parse",fixture_head+"^{tree}"): return fixture_tree
        if args==("rev-parse",fixture_head+":mobile/shop_pos"): return fixture_native
        if args==("rev-parse",fixture_parent+"^{tree}"): return fixture_parent_tree
        if args==("rev-parse",fixture_parent+":mobile/shop_pos"):
            return fixture_parent_native
        raise Refuse("offline_source_identity_unexpected_query")
    def invalid_tree_git(_root,*args):
        if args==("rev-list","--parents","-n","1",fixture_head):
            return fixture_head+" "+fixture_parent
        return "invalid"
    try:
        globals()["git"]=fixture_git
        identity=source_identity_facts(Path("."),fixture_head)
        need(identity=={"sourceCommit":fixture_head,"sourceTree":fixture_tree,
             "nativeSourceTree":fixture_native,"sourceParent":fixture_parent,
             "sourceParentTree":fixture_parent_tree,
             "sourceParentNativeTree":fixture_parent_native}
             and identity["sourceTree"]!=BASE_TREE
             and identity["nativeSourceTree"]!=BASE_NATIVE_TREE
             and identity["sourceParent"]!=BASE,
             "offline_source_identity_current_parent_confused")
        cases+=1
        for action,reason in (
          (lambda:source_identity_facts(Path("."),"invalid"),"source_current_head_invalid"),
          (lambda:(globals().__setitem__("git",lambda *_args:fixture_head),
                   source_identity_facts(Path("."),fixture_head)),
                   "source_current_parent_invalid"),
          (lambda:(globals().__setitem__("git",invalid_tree_git),
                   source_identity_facts(Path("."),fixture_head)),"source_current_tree_invalid")):
            try: action()
            except Refuse as error: need(str(error)==reason,"offline_source_identity_wrong_reason")
            else: raise Refuse("offline_source_identity_expected_refusal")
            cases+=1
    finally:
        globals()["git"]=saved_git
    private_sha="7"*40
    private_context={
      "QA_EVENT":"workflow_dispatch","QA_ACTION":"",
      "QA_REPOSITORY":"swanhtet01/supermega-shop-builder-bootstrap",
      "QA_REPOSITORY_ID":"1439640138","QA_REPOSITORY_PRIVATE":"true",
      "QA_REF":"refs/heads/main","QA_REF_NAME":"main","QA_REF_TYPE":"branch",
      "QA_WORKFLOW_PATH":".github/workflows/private-shop-android-qa.yml",
      "QA_WORKFLOW_REF":("swanhtet01/supermega-shop-builder-bootstrap/"
        ".github/workflows/private-shop-android-qa.yml@refs/heads/main"),
      "QA_ACTOR_ID":"98728123","QA_SENDER_ID":"98728123",
      "QA_SENDER_TYPE":"User","QA_ATTEMPT":"1",
      "QA_PRIVATE_HEAD_SHA":private_sha,"QA_WORKFLOW_SHA":private_sha,
      "QA_HEAD_SHA":fixture_head,"QA_PR_NUMBER":"",
      "UNRELATED_OS_VALUE":"retained",
    }
    need(validate_private_workflow_context(private_context)==fixture_head,
         "offline_private_context_positive")
    cases+=1
    need(validate_workflow_context(private_context)==fixture_head,
         "offline_private_context_selection_positive")
    cases+=1
    for key,value,reason in (
      ("QA_EVENT","pull_request","context_invalid"),
      ("QA_REPOSITORY_ID","1034056731","context_invalid"),
      ("QA_REPOSITORY_PRIVATE","false","context_invalid"),
      ("QA_REF","refs/heads/other","context_invalid"),
      ("QA_WORKFLOW_REF","other/workflow@refs/heads/main","context_invalid"),
      ("QA_ACTOR_ID","1","context_invalid"),
      ("QA_WORKFLOW_SHA","8"*40,"private_workflow_binding_invalid"),
      ("QA_HEAD_SHA","invalid","private_source_binding_invalid"),
    ):
        altered={**private_context,key:value}
        try: validate_private_workflow_context(altered)
        except Refuse as error:
            need(str(error)==reason,"offline_private_context_wrong_reason")
        else: raise Refuse("offline_private_context_expected_refusal")
        cases+=1
    for key in (
      "QA_PR_NUMBER","QA_BASE_REF","QA_BASE_SHA","QA_HEAD_REF",
      "QA_BASE_REPOSITORY_ID","QA_HEAD_REPOSITORY_ID","QA_DRAFT",
      "QA_DIAGNOSTIC_BEFORE_SHA","QA_DIAGNOSTIC_AFTER_SHA",
    ):
        altered={**private_context,key:"opposite-context"}
        try: validate_workflow_context(altered)
        except Refuse as error:
            need(str(error)=="context_invalid",
                 "offline_private_opposite_context_wrong_reason")
        else: raise Refuse("offline_private_opposite_context_accepted")
        cases+=1
    public_context={
      "QA_EVENT":"pull_request","QA_ACTION":"synchronize",
      "QA_REPOSITORY":"swanhtet01/swanhtet01.github.io",
      "QA_REPOSITORY_ID":"1034056731","QA_PR_NUMBER":"752",
      "QA_BASE_REF":BASE_REF,"QA_BASE_SHA":BASE_SHA,
      "QA_HEAD_REF":"codex/postgres17-provenance-integration-20261031",
      "QA_BASE_REPOSITORY_ID":"1034056731",
      "QA_HEAD_REPOSITORY_ID":"1034056731","QA_DRAFT":"true",
      "QA_ACTOR_ID":"98728123","QA_SENDER_ID":"98728123",
      "QA_SENDER_TYPE":"User","QA_ATTEMPT":"1",
      "QA_HEAD_SHA":fixture_head,"QA_PRIVATE_HEAD_SHA":"",
      "UNRELATED_OS_VALUE":"retained",
    }
    need(validate_public_workflow_context(public_context)==fixture_head and
         validate_workflow_context(public_context)==fixture_head,
         "offline_public_context_positive")
    cases+=1
    for key,value,reason in (
      ("QA_ACTION","opened","context_invalid"),
      ("QA_PR_NUMBER","753","context_invalid"),
      ("QA_BASE_SHA","8"*40,"context_invalid"),
      ("QA_HEAD_REPOSITORY_ID","1439640138","context_invalid"),
      ("QA_ACTOR_ID","1","context_invalid"),
      ("QA_HEAD_SHA","invalid","public_workflow_binding_invalid"),
    ):
        altered={**public_context,key:value}
        try: validate_public_workflow_context(altered)
        except Refuse as error:
            need(str(error)==reason,"offline_public_context_wrong_reason")
        else: raise Refuse("offline_public_context_expected_refusal")
        cases+=1
    for key in (
      "QA_REPOSITORY_PRIVATE","QA_REF","QA_REF_NAME","QA_REF_TYPE",
      "QA_WORKFLOW_PATH","QA_WORKFLOW_REF","QA_PRIVATE_HEAD_SHA",
      "QA_WORKFLOW_SHA",
    ):
        altered={**public_context,key:"opposite-context"}
        try: validate_workflow_context(altered)
        except Refuse as error:
            need(str(error)=="context_invalid",
                 "offline_public_opposite_context_wrong_reason")
        else: raise Refuse("offline_public_opposite_context_accepted")
        cases+=1
    for invalid in (
      {},
      {**public_context,"QA_REPOSITORY":
        "swanhtet01/supermega-shop-builder-bootstrap"},
      {**private_context,"QA_REPOSITORY_ID":"1034056731"},
    ):
        try: validate_workflow_context(invalid)
        except Refuse as error:
            need(str(error)=="context_invalid",
                 "offline_workflow_context_selection_wrong_reason")
        else: raise Refuse("offline_workflow_context_selection_expected_refusal")
        cases+=1
    saved_git=git
    saved_environment=dict(os.environ)
    context_overrides={}
    def context_git(_root,*args):
        if args in context_overrides: return context_overrides[args]
        if args==("rev-parse","HEAD"): return fixture_head
        if args==("rev-list","--parents","-n","1","HEAD"):
            return fixture_head+" "+BASE
        if args==("rev-parse","HEAD:mobile/shop_pos"): return EXPECTED_NATIVE_TREE
        if args==("diff-tree","--no-commit-id","--name-only","-r","HEAD"):
            return "\n".join(OBSERVER_PATHS)
        if args==("rev-parse","HEAD^^{tree}"): return BASE_TREE
        if args==("rev-parse","HEAD^:mobile/shop_pos"): return BASE_NATIVE_TREE
        if args==("cat-file","commit","HEAD^"):
            return "tree "+BASE_TREE+"\nparent "+PUBLIC_PREDECESSOR+"\n\nfixture"
        if args==("ls-tree","HEAD^","--",*PG17_IDENTITY_POSTIMAGES):
            return "\n".join("100644 blob "+blob+"\t"+path
                             for path,blob in PG17_IDENTITY_POSTIMAGES.items())
        if args in (("ls-tree","HEAD^","--",*VERIFIER_SOURCE_BINDINGS),
                    ("ls-tree","HEAD","--",*VERIFIER_SOURCE_BINDINGS)):
            return "\n".join("100644 blob "+pin[0]+"\t"+path
                             for path,pin in VERIFIER_SOURCE_BINDINGS.items())
        if args==("diff","--name-status","--no-renames","HEAD^","HEAD"):
            return "M\t"+RUNNER_SOURCE_PATH
        if args==("ls-tree","HEAD","--",*OBSERVER_PATHS):
            return "\n".join("100644 blob "+"a"*40+"\t"+n for n in OBSERVER_PATHS)
        if args==("status","--porcelain","--untracked-files=all"): return ""
        raise Refuse("offline_context_unexpected_git_query")
    try:
        globals()["git"]=context_git
        os.environ.clear(); os.environ.update(private_context)
        need(check_context(root)==fixture_head,
             "offline_private_check_context_positive")
        cases+=1
        # Exercise the mounted admission path, not just a summary predicate.
        for query,value,reason in (
          (("rev-list","--parents","-n","1","HEAD"),
           fixture_head+" "+PUBLIC_PREDECESSOR,"source_binding_invalid"),
          (("rev-parse","HEAD^^{tree}"),"0"*40,"source_parent_tree_invalid"),
          (("rev-parse","HEAD^:mobile/shop_pos"),"0"*40,"source_parent_tree_invalid"),
          (("rev-parse","HEAD:mobile/shop_pos"),"0"*40,"source_native_tree_binding_invalid"),
          (("diff-tree","--no-commit-id","--name-only","-r","HEAD"),
           RUNNER_SOURCE_PATH+"\ntools/extra.py","changed_paths_invalid"),
          (("cat-file","commit","HEAD^"),
           "tree "+BASE_TREE+"\nparent "+"0"*40+"\n\nfixture",
           "source_pg17_parent_invalid"),
          (("ls-tree","HEAD^","--",*PG17_IDENTITY_POSTIMAGES),"",
           "source_pg17_postimages_invalid"),
          (("ls-tree","HEAD^","--",*VERIFIER_SOURCE_BINDINGS),"",
           "source_verifier_postimages_invalid"),
          (("ls-tree","HEAD","--",*VERIFIER_SOURCE_BINDINGS),"",
           "source_verifier_postimages_invalid"),
          (("diff","--name-status","--no-renames","HEAD^","HEAD"),
           "M\t"+RUNNER_SOURCE_PATH+"\nA\textra","source_status_invalid"),
          (("ls-tree","HEAD","--",*OBSERVER_PATHS),
           "100755 blob "+"a"*40+"\t"+RUNNER_SOURCE_PATH,"source_mode_invalid"),
          (("status","--porcelain","--untracked-files=all"),"?? extra",
           "checkout_dirty"),
        ):
            context_overrides[query]=value
            try: check_context(root)
            except Refuse as error:
                need(str(error)==reason,"offline_verifier_context_wrong_reason")
            else: raise Refuse("offline_verifier_context_expected_refusal")
            finally: context_overrides.clear()
            cases+=1
        os.environ["QA_HEAD_SHA"]=private_sha
        try: check_context(root)
        except Refuse as error:
            need(str(error)=="source_binding_invalid",
                 "offline_private_check_context_wrong_shop_head_reason")
        else: raise Refuse("offline_private_check_context_wrong_shop_head_accepted")
        cases+=1
        with tempfile.TemporaryDirectory(prefix="shop-pg17-event-") as temporary:
            event_path=Path(temporary)/"event.json"
            event={"action":"synchronize","before":PUBLIC_PREDECESSOR,
                   "after":fixture_head}
            event_path.write_text(json.dumps(event),encoding="utf-8")
            os.environ.clear(); os.environ.update(public_context)
            os.environ["GITHUB_EVENT_PATH"]=str(event_path)
            need(check_context(root)==fixture_head,
                 "offline_public_pg17_check_context_positive")
            cases+=1
            for altered in (
              {**event,"before":BASE},
              {**event,"before":"6dccae36e3854d9439ec5203ee9d4143fd64f093"},
              {**event,"after":"0"*40},
              {**event,"action":"opened"},
              {"action":"synchronize","after":fixture_head},
            ):
                event_path.write_text(json.dumps(altered),encoding="utf-8")
                try: check_context(root)
                except Refuse as error:
                    need(str(error)=="source_event_invalid",
                         "offline_public_pg17_event_wrong_reason")
                else: raise Refuse("offline_public_pg17_event_expected_refusal")
                cases+=1
    finally:
        globals()["git"]=saved_git
        os.environ.clear(); os.environ.update(saved_environment)
    verifier_cases=run_verifier_admission_tests(root)
    need(verifier_cases==31,"offline_verifier_admission_case_count")
    cases+=verifier_cases
    cases+=run_pg17_identity_chain_tests()
    need(BASE=="bf05334b602f3761cb42e071c4ad53e7df9367cf"
         and BASE_TREE=="129a7fdaf10d26de7ceba2a07fedbdf85123565a"
         and PUBLIC_PREDECESSOR=="7f1a6a99f4fd918805eb86ebcb958def443b87bc"
         and BASE_NATIVE_TREE=="f8a322bf6af42ceafea21872ebe7da7d09598eb7"
         and EXPECTED_NATIVE_TREE=="f8a322bf6af42ceafea21872ebe7da7d09598eb7"
         and WORKFLOW==Path(".github/workflows/shop-first-sale-integration.yml")
         and WORKFLOW_SHA=="44e5578ba445b7065186b1246d8e42fb4b21d23872ea2092e58c0d1aa006252f"
         and NATIVE_WORKFLOW==Path(".github/workflows/shop-native-ci.yml")
         and NATIVE_WORKFLOW_SHA=="a3e14f285caf6fc766af82464e91ad04a28389b46f8240a57c83f6bff8bca714"
         and RUNNER_SOURCE_PATH=="tools/run_shop_first_sale_integration.py"
         and BUILD_IDENTITY_GENERATOR==Path("tools/generate_shop_build_identity.mjs")
         and BUILD_IDENTITY_GENERATOR_SHA==
             "64d48808d22315b758adb8aa9280779de89f612fb12a8eac98dc06f1d933ed80"
         and SOURCE_ADMISSION_MAX_CHANGED_PATHS==256
         and TOOLS_IMPORTABLE_BINARY_SUFFIXES==(".pyc",".pyo",".so",".pyd")
         and SOURCE_ADMISSION_DENIED_PATHS=={
           ".gitattributes",".gitmodules",
           ".github/workflows/shop-first-sale-integration.yml",
           ".github/workflows/shop-native-ci.yml",
           "tools/retry_shop_android_qa_build.py",
           "tools/generate_shop_build_identity.mjs","CURRENT.md"},
         "offline_source_admission_contract_invalid")
    cases+=1
    exact_paths=[RUNNER_SOURCE_PATH]
    validate_source_admission(
        fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,exact_paths)
    cases+=1
    event={"action":"synchronize","before":PUBLIC_PREDECESSOR,"after":fixture_head}
    need(matches_sync(event,PUBLIC_PREDECESSOR,fixture_head),"offline_sync_invalid")
    cases+=1
    for key,value in (("action","opened"),("before","2"*40),("after","3"*40)):
        need(not matches_sync({**event,key:value},PUBLIC_PREDECESSOR,fixture_head),
             "offline_sync_mismatch_accepted")
        cases+=1
    native_budget_paths=exact_paths+[
      NATIVE_WORKFLOW.as_posix(),
      "tools/verify_shop_native_ci_contract.mjs",
      "tools/verify_shop_native_ci_contract.test.mjs",
    ]
    saved_native_workflow_sha=NATIVE_WORKFLOW_SHA
    try:
        globals()["NATIVE_WORKFLOW_SHA"]="0"*64
        try:
            validate_source_admission(
                fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
                native_budget_paths)
        except Refuse as error:
            need(str(error)=="changed_paths_invalid",
                 "offline_native_workflow_sha_wrong_reason")
        else: raise Refuse("offline_native_workflow_sha_accepted")
        cases+=1
    finally:
        globals()["NATIVE_WORKFLOW_SHA"]=saved_native_workflow_sha
    non_native_paths=exact_paths+[
      ".github/workflows/postgres17-windows-evidence.yml",
      "hq/research/postgres17-toolchain-profile.json",
      "hq/research/postgres17-windows-bootstrap-policy.json",
      "tools/postgres17_toolchain_profile.test.mjs",
      "tools/postgres17_windows_evidence_bootstrap.ps1",
      "tools/postgres17_windows_evidence_bootstrap.test.mjs",
      "tools/postgres17_windows_evidence_contract.mjs",
    ]
    # The final runner admission is a source-only child of the frozen native
    # candidate. UI and widget-test edits belong in its parent, never here.
    admission_failures=(
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+[NATIVE_WORKFLOW.as_posix()],"changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       native_budget_paths,"changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       non_native_paths,"changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       [".github/workflows/shop-normal-apk-qa.yml",
        "qa/shop_normal_apk/verify_apk.py",RUNNER_SOURCE_PATH],"changed_paths_invalid"),
      (fixture_head,[],fixture_head,EXPECTED_NATIVE_TREE,exact_paths,
       "source_binding_invalid"),
      (fixture_head,[BASE,"6"*40],fixture_head,EXPECTED_NATIVE_TREE,exact_paths,
       "source_binding_invalid"),
      (fixture_head,["6"*40],fixture_head,EXPECTED_NATIVE_TREE,exact_paths,
       "source_binding_invalid"),
      (fixture_head,[PUBLIC_PREDECESSOR],fixture_head,EXPECTED_NATIVE_TREE,exact_paths,
       "source_binding_invalid"),
      (fixture_head,["6dccae36e3854d9439ec5203ee9d4143fd64f093"],
       fixture_head,EXPECTED_NATIVE_TREE,exact_paths,"source_binding_invalid"),
      ("4"*40,[BASE],fixture_head,EXPECTED_NATIVE_TREE,exact_paths,
       "source_binding_invalid"),
      (fixture_head,[BASE],fixture_head,"5"*40,exact_paths,
       "source_native_tree_binding_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,[],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       [NATIVE_WORKFLOW.as_posix()],"changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       native_budget_paths[1:],"changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["mobile/shop_pos/lib/main.dart"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["mobile/shop_pos/test/widget_test_support.dart"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["mobile/shop_pos/test/visual_capture_test.dart"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+[".github/workflows/shop-first-sale-integration.yml"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["tools/json.py"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["tools/json.pyc"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["tools/json.pyo"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["tools/json.cpython-313-x86_64-linux-gnu.so"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["tools/json.pyd"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["tools/generate_shop_build_identity.mjs"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+["../outside"],
       "changed_paths_invalid"),
      (fixture_head,[BASE],fixture_head,EXPECTED_NATIVE_TREE,
       exact_paths+exact_paths,
       "changed_paths_invalid"),
    )
    for (current_head,current_parents,expected_head,current_native,names,
         reason) in admission_failures:
        try:
            validate_source_admission(
              current_head,current_parents,expected_head,current_native,names)
        except Refuse as error:
            need(str(error)==reason,"offline_source_admission_wrong_reason")
        else:
            raise Refuse("offline_source_admission_expected_refusal")
        cases+=1
    validate_cafe_source_bindings(dict(CAFE_SOURCE_BINDINGS))
    cases+=1
    first_cafe_path=next(iter(CAFE_SOURCE_BINDINGS))
    cafe_binding_failures=[]
    missing_binding=dict(CAFE_SOURCE_BINDINGS); missing_binding.pop(first_cafe_path)
    cafe_binding_failures.append(missing_binding)
    cafe_binding_failures.append({**CAFE_SOURCE_BINDINGS,
                                  "synthetic/extra":"0"*64})
    cafe_binding_failures.append({**CAFE_SOURCE_BINDINGS,
                                  first_cafe_path:"0"*64})
    for observed in cafe_binding_failures:
        try:
            validate_cafe_source_bindings(observed)
        except Refuse as error:
            need(str(error)=="cafe_source_bindings_invalid",
                 "offline_cafe_source_bindings_wrong_reason")
        else:
            raise Refuse("offline_cafe_source_bindings_expected_refusal")
        cases+=1
    validate_diagnostic_predecessor(DIAGNOSTIC_PREDECESSOR)
    cases+=1
    for predecessor in (
      "7652304c3b4d6bdd7639bfd6986d6d61e8a5e13c",
      "cdce244628b928982cb05aae3bc8a33b7b2e5970",
      "55bfab53a8a36287f216e0ab865bb2d0fd695ec5","7"*40):
        try:
            validate_diagnostic_predecessor(predecessor)
        except Refuse as error:
            need(str(error)=="diagnostic_predecessor_invalid",
                 "offline_diagnostic_predecessor_wrong_reason")
        else:
            raise Refuse("offline_diagnostic_predecessor_expected_refusal")
        cases+=1
    validate_diagnostic_event_binding(DIAGNOSTIC_PREDECESSOR,
                                      fixture_head,fixture_head)
    cases+=1
    for before,after,reason in (
      (DIAGNOSTIC_PREDECESSOR,"8"*40,"diagnostic_head_invalid"),
      (DIAGNOSTIC_PREDECESSOR,"invalid","diagnostic_head_invalid"),
      ("7"*40,fixture_head,"diagnostic_predecessor_invalid")):
        try:
            validate_diagnostic_event_binding(before,after,fixture_head)
        except Refuse as error:
            need(str(error)==reason,
                 "offline_diagnostic_event_binding_wrong_reason")
        else:
            raise Refuse("offline_diagnostic_event_binding_expected_refusal")
        cases+=1
    source_digest=hashlib.sha256(b"synthetic source").hexdigest()
    altered_digest=hashlib.sha256(b"synthetic source\n").hexdigest()
    validate_source_digest(source_digest,source_digest)
    cases+=1
    try:
        validate_source_digest(altered_digest,source_digest)
    except Refuse as error:
        need(str(error)=="source_digest_mismatch",
             "offline_source_digest_wrong_reason")
    else:
        raise Refuse("offline_source_digest_expected_refusal")
    cases+=1
    with tempfile.TemporaryDirectory() as generator_directory:
        generator_fixture=Path(generator_directory)/"generate_shop_build_identity.mjs"
        generator_fixture.write_bytes(b"synthetic identity generator")
        generator_digest=file_sha(generator_fixture)
        validate_source_digest(file_sha(generator_fixture),generator_digest)
        cases+=1
        generator_fixture.write_bytes(b"synthetic identity generator mutated")
        try:
            validate_source_digest(file_sha(generator_fixture),generator_digest)
        except Refuse as error:
            need(str(error)=="source_digest_mismatch",
                 "offline_build_identity_generator_mutation_wrong_reason")
        else:
            raise Refuse("offline_build_identity_generator_mutation_accepted")
        cases+=1
    compact_fixture={**tablet_fixture,
       "basketLayoutBeforeRotation":"compact","basketLayoutAfterRotation":"compact",
       "reviewTargetMinDpBeforeRotation":48.0,"reviewTargetMinDpAfterRotation":48.0}
    validate_tablet_evidence(compact_fixture)
    cases+=1
    transfer_fixture={**tablet_fixture,
       "basketLayoutBeforeRotation":"compact","basketLayoutAfterRotation":"split",
       "crossLayoutTransferObserved":True,"reviewTargetMinDpBeforeRotation":48.0,
       "reviewTargetMinDpAfterRotation":None}
    validate_tablet_evidence(transfer_fixture)
    cases+=1
    profile_listing=(b"---------\n"
      b"id: 14 or \"medium_tablet\"\nName: Medium Tablet\nOEM : Generic\n"
      b"Tag : default\n---------\n")
    need(parse_tablet_profile_listing(profile_listing)=={
      "profileId":"medium_tablet","name":"Medium Tablet","oem":"Generic"},
      "offline_tablet_profile_positive")
    cases+=1
    invalid_profiles=(
      (b"", "tablet_profile_listing_invalid"),
      (b"id: 1 or \"pixel_2\"\nName: Pixel 2\nOEM : Google", "tablet_profile_unavailable"),
      (profile_listing+profile_listing, "tablet_profile_unavailable"),
      (b"x"*(1024*1024+1), "tablet_profile_listing_invalid"),
      (b"\xff", "tablet_profile_listing_invalid"),
    )
    for raw,reason in invalid_profiles:
        try: parse_tablet_profile_listing(raw)
        except Refuse as error: need(str(error)==reason,"offline_tablet_profile_wrong_reason")
        else: raise Refuse("offline_tablet_profile_expected_refusal")
        cases+=1
    display=parse_tablet_display(b"Physical size: 1280x800\n",
      b"Physical density: 160\n",b"1.3\n")
    need(display=={"physicalWidth":1280,"physicalHeight":800,
      "densityDpi":160,"fontScale":1.3},"offline_tablet_display_positive")
    cases+=1
    invalid_displays=(
      (b"Override size: 1280x800",b"Physical density: 160",b"1.3","tablet_display_invalid"),
      (b"Physical size: 1280x800",b"Physical density: 160",b"1.0","tablet_display_invalid"),
      (b"Physical size: 1280x800",b"Physical density: 160",b"nan","tablet_display_invalid"),
      (b"Physical size: 1280x800",b"Physical density: 0",b"1.3","tablet_display_invalid"),
    )
    for size_raw,density_raw,scale_raw,reason in invalid_displays:
        try: parse_tablet_display(size_raw,density_raw,scale_raw)
        except Refuse as error: need(str(error)==reason,"offline_tablet_display_wrong_reason")
        else: raise Refuse("offline_tablet_display_expected_refusal")
        cases+=1
    cases+=1
    need(PULSE_QUERY_FORMAT=="-f="+"$"+"{db:Status-Abbrev}\t"+"$"+"{Version}",
         "offline_libpulse_format_fixture")
    cases+=1
    pulse_cases=(
        (("ii \t"+PULSE).encode("ascii"),"installed_exact"),
        (b"","absent"),
        (b"un \t","absent"),
        (("ii  "+PULSE).encode("ascii"),"invalid"),
        (("ii \t"+PULSE+"\n").encode("ascii"),"invalid"),
        (("ii \t"+PULSE+"\textra").encode("ascii"),"invalid"),
        (("ii \t1:16.1+dfsg1-2ubuntu10.0").encode("ascii"),"invalid"),
        (("iF \t"+PULSE).encode("ascii"),"invalid"),
    )
    for raw,expected in pulse_cases:
        need(libpulse_query_state(raw)==expected,"offline_libpulse_query_fixture")
        cases+=1
    # Diagnostics use a fixed phase/category schema and never serialize exception text.
    evidence=internal_failure_evidence(OSError(13,"synthetic-secret-path"),"image_install")
    need(evidence=={"phase":"image_install","exceptionCategory":"OSError","errno":13}
         and "synthetic-secret-path" not in json.dumps(evidence),
         "offline_internal_failure_os_fixture")
    cases+=1
    evidence=internal_failure_evidence(ValueError("synthetic-secret-message"),"flutter_version")
    need(evidence=={"phase":"flutter_version","exceptionCategory":"ValueError","errno":None}
         and "synthetic-secret-message" not in json.dumps(evidence),
         "offline_internal_failure_builtin_fixture")
    cases+=1
    evidence=internal_failure_evidence(TypeError("secret"),"not_a_phase")
    need(evidence=={"phase":"unknown","exceptionCategory":"TypeError","errno":None}
         and "secret" not in json.dumps(evidence),
         "offline_internal_failure_phase_fixture")
    cases+=1
    package_arg=flutter_driver_package_argument(Path("/workspace/repository"))
    need(package_arg=="--test-arguments=--packages=/workspace/repository/mobile/shop_pos/.dart_tool/package_config.json",
         "offline_flutter_drive_package_argument")
    cases+=1
    try: flutter_driver_package_argument(Path("relative/repository"))
    except Refuse as error: need(str(error)=="flutter_drive_package_root_invalid",
                                 "offline_flutter_drive_package_root_wrong_reason")
    else: raise Refuse("offline_flutter_drive_package_root_expected_refusal")
    cases+=1
    for ignore in (False,True):
        for fixed in ("default","enabled","disabled","enabled_if_no_auto_rotation"):
            raw=("ignoreOrientationRequest "+str(ignore).lower()+" for displayId=0\n").encode()
            need(parse_tablet_rotation_policy(raw,(fixed+"\n").encode())==
                 {"displayId":0,"ignoreOrientationRequests":ignore,"fixedToUserRotation":fixed},
                 "offline_tablet_rotation_policy_positive")
            cases+=1
    for ignore_raw,fixed_raw in (
        (b"",b"disabled"),(b"x"*257,b"disabled"),
        (b"ignoreOrientationRequest true for displayId=1",b"disabled"),
        (b"ignoreOrientationRequest 1 for displayId=0",b"disabled"),
        (b"ignoreOrientationRequest false for displayId=0\nprivate-value",b"disabled"),
        (b"ignoreOrientationRequest false for displayId=0",b"private-value"),
        (b"ignoreOrientationRequest false for displayId=0",b"disabled\nprivate-value"),
        (b"ignoreOrientationRequest false for displayId=0",b"x"*257),
        (b"\xff",b"disabled"),("private-value",b"disabled"),
        (b"ignoreOrientationRequest false for displayId=0",None),
    ):
        try: parse_tablet_rotation_policy(ignore_raw,fixed_raw)
        except Refuse as error: need(str(error)=="tablet_rotation_policy_invalid",
                                     "offline_tablet_rotation_policy_wrong_reason")
        else: raise Refuse("offline_tablet_rotation_policy_expected_refusal")
        cases+=1
    for operation in ("adb_read_ignore_orientation","adb_read_fixed_rotation",
                      "adb_allow_orientation_requests","adb_unfix_user_rotation"):
        need(child_failure_record(operation,1)=={"operation":operation,"exitCode":1},
             "offline_tablet_rotation_operation_not_admitted")
        cases+=1
    saved_run=globals()["run"]
    saved_progress=dict(RUN_PROGRESS)
    saved_progress["cleanupFailureStages"]=list(
        RUN_PROGRESS.get("cleanupFailureStages",[]))
    expected_rotation_commands=(
        ("get-ignore-orientation-request",), ("fixed-to-user-rotation",),
        ("set-ignore-orientation-request","true"), ("fixed-to-user-rotation","disabled"),
        ("get-ignore-orientation-request",), ("fixed-to-user-rotation",))
    try:
        for refusal_mode in ("none","readback","setter"):
            rotation_calls=[]
            def rotation_fixture_run(args,*unused,**kwargs):
                command=tuple(args[5:])
                index=len(rotation_calls)
                need(args[:5]==["/adb","-s","emulator-5554","shell","wm"] and
                     index<len(expected_rotation_commands) and
                     command==expected_rotation_commands[index],"offline_tablet_rotation_command_invalid")
                rotation_calls.append((command,kwargs.get("operation")))
                if refusal_mode=="setter" and index==3: raise Refuse("child_failed")
                if index in (0,4):
                    ignore=(index==0 or refusal_mode!="readback")
                    return ("ignoreOrientationRequest "+str(ignore).lower()+" for displayId=0\n").encode()
                if index in (1,5): return b"default\n" if index==1 else b"disabled\n"
                return b""
            globals()["run"]=rotation_fixture_run
            RUN_PROGRESS.clear()
            if refusal_mode=="none":
                policy=configure_tablet_rotation(Path("/adb"),"emulator-5554",Path("/source"),{},time.monotonic()+60)
                need(policy==RUN_PROGRESS.get("tabletRotationPolicy") and
                     policy["before"]=={"displayId":0,"ignoreOrientationRequests":True,"fixedToUserRotation":"default"} and
                     policy["after"]=={"displayId":0,"ignoreOrientationRequests":True,"fixedToUserRotation":"disabled"},
                     "offline_tablet_rotation_configuration_proof_invalid")
            else:
                expected="tablet_rotation_policy_not_rotatable" if refusal_mode=="readback" else "child_failed"
                try: configure_tablet_rotation(Path("/adb"),"emulator-5554",Path("/source"),{},time.monotonic()+60)
                except Refuse as error: need(str(error)==expected,"offline_tablet_rotation_configuration_wrong_reason")
                else: raise Refuse("offline_tablet_rotation_configuration_expected_refusal")
                if refusal_mode=="setter":
                    need(RUN_PROGRESS["tabletRotationPolicy"]["after"] is None,
                         "offline_tablet_rotation_partial_false_proof")
            operations=[op for command,op in rotation_calls]
            expected_operations=["adb_read_ignore_orientation","adb_read_fixed_rotation",
                "adb_allow_orientation_requests","adb_unfix_user_rotation",
                "adb_read_ignore_orientation","adb_read_fixed_rotation"]
            need(operations==expected_operations[:len(operations)] and
                 len(operations)==(4 if refusal_mode=="setter" else 6),
                 "offline_tablet_rotation_operations_invalid")
            cases+=1
        rotation_calls=[]
        try: configure_tablet_rotation(Path("/adb"),"physical-device",Path("/source"),{},time.monotonic()+60)
        except Refuse as error: need(str(error)=="tablet_rotation_device_invalid" and not rotation_calls,
                                     "offline_tablet_rotation_physical_device_not_refused")
        else: raise Refuse("offline_tablet_rotation_physical_device_expected_refusal")
        cases+=1
    finally:
        globals()["run"]=saved_run
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update(saved_progress)
    drive_fixtures=(
        (b"Error: Couldn't resolve the package 'integration_test' in 'package:integration_test/integration_test_driver.dart'. /private/path","driver_package_import_unresolved"),
        (b"Test file not found: /private/driver-en/first_sale_persistence_test.dart","driver_file_not_found"),
        (b"The file path passed to --target should be an app entrypoint: /private/path","driver_target_is_driver_file"),
        (b"Application failed to start. Will not run test. Quitting. /private/path","flutter_app_start_failed"),
        (b"access_token=private-value /private/path","unclassified"),
    )
    for raw,expected in drive_fixtures:
        diagnostic=flutter_drive_diagnostics(raw,b"")
        need(diagnostic["schema"]=="supermega.flutter_drive_diagnostic.v6" and
             diagnostic["signals"]==[expected] and
             diagnostic["stdoutBytes"]==len(raw) and diagnostic["stderrBytes"]==0 and
             set(diagnostic)=={"schema","stdoutBytes","stderrBytes","signals","sourceLocations","firstSaleStage","tabletViewport","tabletLandscapeViewport","tabletException","tabletStructuredFlex","cashPathObservation","rawOutputIncluded"} and
             diagnostic["firstSaleStage"]=={"status":"not_observed"} and
             diagnostic["tabletLandscapeViewport"]=={"status":"not_observed"} and
             diagnostic["tabletException"]=={"status":"not_observed"} and
             diagnostic["tabletStructuredFlex"]=={"status":"not_observed"} and
             diagnostic["cashPathObservation"]=={"status":"not_observed"} and
             not diagnostic["rawOutputIncluded"] and
             all(secret not in json.dumps(diagnostic) for secret in
                 ("private","access_token","integration_test_driver.dart")),
             "offline_flutter_drive_diagnostic_redacted")
        cases+=1
    stage_raw=b"\n".join(
        b"I/flutter ( 123): "+FIRST_SALE_STAGE_PREFIX+stage.encode("ascii")
        for stage in FIRST_SALE_STAGES)
    need(flutter_drive_diagnostics(stage_raw,b"")["firstSaleStage"]==
         {"status":"captured","lastObserved":"portrait_basket_verified",
          "observedCount":len(FIRST_SALE_STAGES)},
         "offline_first_sale_stage_complete")
    cases+=1
    partial_stage=(FIRST_SALE_STAGE_PREFIX+b"portrait_ready\n"+
                   FIRST_SALE_STAGE_PREFIX+b"setup_start_tapped\n"+
                   FIRST_SALE_STAGE_PREFIX+b"setup_start_tapped\nprivate-secret")
    diagnostic=flutter_drive_diagnostics(partial_stage,b"")
    need(diagnostic["firstSaleStage"]==
         {"status":"captured","lastObserved":"setup_start_tapped",
          "observedCount":2} and "private" not in json.dumps(diagnostic),
         "offline_first_sale_stage_partial_private")
    cases+=1
    for invalid in (
        FIRST_SALE_STAGE_PREFIX+b"setup_start_tapped",
        FIRST_SALE_STAGE_PREFIX+b"unknown_private_stage",
        b"private-secret "+FIRST_SALE_STAGE_PREFIX+b"portrait_ready",
    ):
        need(flutter_drive_diagnostics(invalid,b"")["firstSaleStage"]==
             {"status":"invalid_sequence"},"offline_first_sale_stage_invalid")
        cases+=1
    need(flutter_drive_diagnostics(b"",FIRST_SALE_STAGE_PREFIX+b"portrait_ready")
         ["firstSaleStage"]=={"status":"not_observed"},
         "offline_first_sale_stage_stdout_only")
    cases+=1
    try: flutter_drive_diagnostics(b"x"*(OUTPUT_LIMIT+1),b"")
    except Refuse as error: need(str(error)=="flutter_drive_diagnostic_output_invalid",
                                 "offline_flutter_drive_diagnostic_wrong_reason")
    else: raise Refuse("offline_flutter_drive_diagnostic_expected_refusal")
    cases+=1
    drive_more_fixtures=(
        (b"FAILURE: Build failed with an exception. /private/path",["gradle_build_failed"]),
        (b"/private/file.dart:9:2: Error: private-value",["dart_compilation_error"]),
        (b"Compilation failed private-value",["dart_compilation_failed"]),
        (b"Unhandled exception: private-value",["dart_unhandled_exception"]),
        (b"TestFailure private-value",["dart_test_failure"]),
        (b"EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK private-value",["flutter_test_exception"]),
        (b"Some tests failed private-value",["flutter_some_tests_failed"]),
        (b"Driver tests failed private-value",["flutter_driver_tests_failed"]),
        (b"Unable to load asset: private-value",["flutter_asset_load_failed"]),
        (b"Error connecting to the service protocol: private-value",["dart_service_connection_failed"]),
        (b"Bad state: integration report shape invalid private-value",["driver_report_shape_invalid"]),
        (b"Bad state: integration report values invalid private-value",["driver_report_values_invalid"]),
        (b"Bad state: tablet report shape invalid private-value",["driver_tablet_report_shape_invalid"]),
        (b"Gradle task assembleProductionDebug failed with exit code 1 private-value",["gradle_task_failed"]),
        (b"Running Gradle task assembleProductionDebug private-value",["unclassified"]),
        (b"failed with exit code 1 private-value",["unclassified"]),
    )
    for raw,expected in drive_more_fixtures:
        diagnostic=flutter_drive_diagnostics(raw,b"")
        need(diagnostic["signals"]==expected and diagnostic["sourceLocations"]==[] and
             "private" not in json.dumps(diagnostic),"offline_flutter_drive_more_labels")
        cases+=1
    location_fixtures=(
        (b"/private/repo/integration_test/first_sale_persistence_test.dart:123:4",
         [{"source":"integration_test","line":123,"column":4}]),
        (b"file:///private/driver-en/first_sale_persistence_test.dart:9:2",
         [{"source":"driver_en","line":9,"column":2}]),
        (b"C:\\private\\driver-my\\first_sale_persistence_test.dart 15:3",
         [{"source":"driver_my","line":15,"column":3}]),
        (b"/private/unknown.dart:10:20 private-value",[]),
        (b"unknown-integration_test/first_sale_persistence_test.dart:1:2",[]),
        (b"integration_test/first_sale_persistence_test.dart:0:2",[]),
        (b"integration_test/first_sale_persistence_test.dart:2:0",[]),
        (b"integration_test/first_sale_persistence_test.dart:1000000:2",[]),
        (b"integration_test/first_sale_persistence_test.dart:2:1000000",[]),
        (b"driver-my/first_sale_persistence_test.dart:999999:999999",
         [{"source":"driver_my","line":999999,"column":999999}]),
        (b"\xff\xfe access_token=private-value",[]),
    )
    for raw,expected in location_fixtures:
        diagnostic=flutter_drive_diagnostics(raw,b"")
        need(diagnostic["sourceLocations"]==expected and
             diagnostic["signals"]==["unclassified"] and
             all(secret not in json.dumps(diagnostic) for secret in
                 ("private","unknown.dart","access_token","first_sale_persistence_test.dart")),
             "offline_flutter_drive_source_location_privacy")
        cases+=1
    repeated=b"\n".join(b"driver-en/first_sale_persistence_test.dart:2:3" for _ in range(12))
    need(flutter_drive_diagnostics(repeated,b"")["sourceLocations"]==[
         {"source":"driver_en","line":2,"column":3}],"offline_flutter_drive_location_unique")
    cases+=1
    many=b"\n".join(b"driver-en/first_sale_persistence_test.dart:"+str(i).encode()+b":2"
                     for i in range(1,20))
    need(flutter_drive_diagnostics(many,b"")["sourceLocations"]==[
         {"source":"driver_en","line":i,"column":2} for i in range(1,9)],
         "offline_flutter_drive_location_cap")
    cases+=1
    for bad_stdout,bad_stderr in (("private",b""),(b"",None),(bytearray(b"private"),b"")):
        try: flutter_drive_diagnostics(bad_stdout,bad_stderr)
        except Refuse as error: need(str(error)=="flutter_drive_diagnostic_output_invalid",
                                     "offline_flutter_drive_diagnostic_type_reason")
        else: raise Refuse("offline_flutter_drive_diagnostic_type_expected_refusal")
        cases+=1
    viewport={"stage":"setup_portrait","physicalWidth":1600,"physicalHeight":2560,
              "logicalWidth":800.0,"logicalHeight":1280.0,
              "devicePixelRatio":2.0,"textScaleAt14":18.2}
    viewport_marker=b"SUPERMEGA_TABLET_VIEWPORT_V1:"
    viewport_raw=viewport_marker+json.dumps(viewport).encode("ascii")
    need(tablet_viewport_diagnostic(b"private-prefix "+viewport_raw+b" private-suffix")==
         {"status":"captured","value":viewport},"offline_tablet_numeric_positive")
    cases+=1
    for changed in (
        {**viewport,"logicalWidth":0},
        {**viewport,"physicalWidth":0,"physicalHeight":0,"logicalWidth":0,"logicalHeight":0},
        {**viewport,"physicalWidth":16384,"logicalWidth":16384},
    ):
        need(tablet_viewport_diagnostic(viewport_marker+json.dumps(changed).encode())==
             {"status":"captured","value":changed},"offline_tablet_numeric_zero_bound")
        cases+=1
    for changed in (
        {**viewport,"stage":"private-value"},
        {**viewport,"customer":"private-value"},
        {k:v for k,v in viewport.items() if k!="logicalWidth"},
        {**viewport,"physicalWidth":True},
        {**viewport,"physicalWidth":1.5},
        {**viewport,"physicalWidth":-1},
        {**viewport,"physicalWidth":16385},
        {**viewport,"logicalWidth":-1},
        {**viewport,"logicalHeight":float("inf")},
        {**viewport,"logicalWidth":float("nan")},
        {**viewport,"logicalWidth":"private-value"},
        {**viewport,"devicePixelRatio":0},
        {**viewport,"devicePixelRatio":17},
        {**viewport,"textScaleAt14":141},
        {**viewport,"textScaleAt14":True},
    ):
        diagnostic=tablet_viewport_diagnostic(viewport_marker+json.dumps(changed).encode())
        need(diagnostic=={"status":"invalid"} and "private" not in json.dumps(diagnostic),
             "offline_tablet_numeric_invalid_redacted")
        cases+=1
    for raw,status in (
        (b"private-value", "not_observed"),
        (viewport_marker+b"{private-value}","invalid"),
        (viewport_marker+b"[]", "invalid"),
        (viewport_marker+b'{"stage":"setup_portrait","stage":"private-value"}',"invalid"),
        (viewport_raw*5,"ambiguous"),
        (viewport_raw+viewport_marker+json.dumps({**viewport,"logicalWidth":600}).encode(),"ambiguous"),
    ):
        need(tablet_viewport_diagnostic(raw)=={"status":status},
             "offline_tablet_numeric_marker_bounds")
        cases+=1
    need(tablet_viewport_diagnostic(viewport_raw+b"\n"+viewport_raw)==
         {"status":"captured","value":viewport},"offline_tablet_numeric_repeat_identical")
    cases+=1
    need(flutter_drive_diagnostics(viewport_raw,b"")["tabletViewport"]==
         {"status":"captured","value":viewport},"offline_tablet_numeric_child_binding")
    cases+=1
    for bad in ("private",None,b"x"*(OUTPUT_LIMIT+2)):
        try: tablet_viewport_diagnostic(bad)
        except Refuse as error: need(str(error)=="tablet_viewport_diagnostic_input_invalid",
                                     "offline_tablet_numeric_input_reason")
        else: raise Refuse("offline_tablet_numeric_input_expected_refusal")
        cases+=1
    gradle_banner=b"FAILURE: Build failed with an exception.\n"
    gradle_composites=(
        (b"Could not resolve all artifacts for configuration private-path. Could not resolve all files for configuration private-path. Could not get resource https://private/token. Received status code 429 from server.",
         {"gradle_build_failed","gradle_dependency_resolution_failed","gradle_repository_resource_failed","http_status_429"}),
        (b"LicenseNotAcceptedException: licenses have not been accepted private-sdk-path",
         {"gradle_build_failed","android_sdk_license_missing"}),
        (b"Gradle build daemon disappeared unexpectedly: java heap space; GC overhead limit exceeded private-log-path",
         {"gradle_build_failed","gradle_daemon_disappeared","gradle_heap_exhausted"}),
        (b"Unable to start the daemon process. Could not reserve enough space private-value",
         {"gradle_build_failed","gradle_daemon_start_failed","gradle_heap_reservation_failed"}),
        (b"[CXX1101] NDK at private-path did not have a source.properties file",
         {"gradle_build_failed","android_ndk_source_properties"}),
        (b"Could not download private-url. SSLHandshakeException: PKIX path building failed",
         {"gradle_build_failed","gradle_dependency_download_failed","network_tls_failed"}),
        (b"No space left on device private-path",
         {"gradle_build_failed","disk_no_space"}),
        (b"private-secret-value=private-path",
         {"gradle_build_failed"}),
    )
    for raw,expected in gradle_composites:
        diagnostic=flutter_drive_diagnostics(gradle_banner+raw,b"")
        need(set(diagnostic["signals"])==expected and
             len(diagnostic["signals"])==len(expected) and
             all(value not in json.dumps(diagnostic) for value in
                 ("private","https://","source.properties","token")),
             "offline_gradle_composite_privacy_or_classification")
        cases+=1
    need(flutter_drive_diagnostics(b"UnknownHostException private-path",b"")["signals"]==["unclassified"],
         "offline_gradle_context_required")
    cases+=1
    drive_failure=child_failed_refusal(
        "flutter_drive",23,stdout=b"",stderr=b"Error: access_token=private-value")
    need(drive_failure.child_failure=={
             "operation":"flutter_drive","exitCode":23,
             "flutterDriveDiagnostics":{
                 "schema":"supermega.flutter_drive_diagnostic.v6","stdoutBytes":0,
                 "stderrBytes":len(b"Error: access_token=private-value"),
                 "signals":["unclassified"],"sourceLocations":[],
                 "firstSaleStage":{"status":"not_observed"},
                 "tabletViewport":{"status":"not_observed"},
                 "tabletLandscapeViewport":{"status":"not_observed"},
                 "tabletException":{"status":"not_observed"},
                 "tabletStructuredFlex":{"status":"not_observed"},
                 "cashPathObservation":{"status":"not_observed"},
                 "rawOutputIncluded":False}},
         "offline_flutter_drive_child_failure")
    cases+=1
    diagnostic=avd_create_diagnostics(b"private-stdout-path",b"Error: Package path is not valid. private-stderr-path")
    need(diagnostic=={"schema":"supermega.avd_create_diagnostic.v1",
         "stdoutBytes":19,"stderrBytes":53,"signals":["package_path_not_valid"],
         "rawOutputIncluded":False} and "private-" not in json.dumps(diagnostic),
         "offline_avd_diagnostic_redacted")
    cases+=1
    markers=(
        (b"CONTAINS NO SYSTEM IMAGES. VALID SYSTEM IMAGE PATHS ARE:","package_has_no_system_images"),
        (b"No device found matching --device medium_tablet.","device_not_found"),
        (b"AVD not created.","avd_not_created"),
        (b'Error: "emulator" package must be installed!',"emulator_package_missing"),
        (b"The Android Emulator is not installed.","emulator_package_missing"),
        (b"This package has more than one ABI.","multiple_abis"),
        (b"Invalid --abi x86_64 for the selected package.","invalid_abi"),
        (b"Invalid --tag default for the selected package.","invalid_tag"),
        (b"The tools directory property is not set", "tools_directory_missing"),
        (b"The working directory does not seem to be valid: 'private-path'","working_directory_invalid"),
        (b"unknown-private-error-value","unclassified"),
        (b"", "unclassified"),
    )
    for raw,expected in markers:
        need(avd_create_diagnostics(b"",raw)["signals"]==[expected],
             "offline_avd_diagnostic_classification")
        cases+=1
    sdk_failure_fixtures=(
        (b"Unable to find a 'userdata.img' file for ABI x86_64 to copy into the AVD folder.","userdata_source_missing"),
        (b"Unable to create 'userdata.img' file in the AVD folder.","userdata_copy_failed"),
        (b"Unable to create '/private/path/userdata.img' file in the AVD folder.","userdata_copy_failed"),
        (b"Failed to set image path properties in the AVD folder.","image_path_setup_failed"),
        (b"Failed to create the SD card.","sd_card_create_failed"),
        (b"Failed to create sdcard in the AVD folder.","sd_card_create_failed"),
        (b"SD Card size must be in the range 9 MiB..1023 GiB.","sd_card_size_invalid"),
        (b"Unable to parse SD Card size", "sd_card_size_invalid"),
        (b"Base device information incomplete or missing.","base_device_incomplete"),
        (b"Exception during AvdManager initialization: private-exception", "avd_initialization_exception"),
        (b"An error occurred while creating AVD: private-exception", "avd_initialization_exception"),
        (b"System image not found in /private/path.","avd_system_image_missing"),
        (b"The selected system image (/private/path) is not inside the SDK.","avd_system_image_outside_sdk"),
        (b"ABI private-abi is not supported by this version of the SDK Tools", "unsupported_image_abi"),
        (b"Failed to delete /private/path: private-exception", "avd_cleanup_failed"),
        (b"Failed 'chattr' for /private/path:", "avd_cow_flag_warning"),
        (b"java.nio.file.AccessDeniedException: /private/path", "filesystem_access_denied"),
        (b"Permission denied: /private/path", "filesystem_access_denied"),
        (b"java.nio.file.NoSuchFileException: /private/path", "filesystem_path_missing"),
        (b"java.io.FileNotFoundException: /private/path", "filesystem_path_missing"),
        (b"java.io.IOException: private-reason", "filesystem_io_exception"),
        (b"No space left on device /private/path", "filesystem_space_exhausted"),
        (b"AndroidLocationsException: private-location", "android_location_exception"),
    )
    for raw,expected in sdk_failure_fixtures:
        diagnostic=avd_create_diagnostics(raw,b"Error: AVD not created.")
        need(diagnostic["signals"]==[expected,"avd_not_created"] and
             set(diagnostic)=={"schema","stdoutBytes","stderrBytes","signals","rawOutputIncluded"} and
             not diagnostic["rawOutputIncluded"] and "private-" not in json.dumps(diagnostic),
             "offline_sdk_fixed_error_family")
        cases+=1
    for raw in (b"Error: access_token=unknown-value",b"Error: client_secret=unknown-value",
                b"Error: /unrecognized path/ unknown-value",b"Error: unknown-value\x00\xff"):
        diagnostic=avd_create_diagnostics(raw,b"")
        need(diagnostic["signals"]==["unclassified"] and
             "unknown-value" not in json.dumps(diagnostic) and
             set(diagnostic)=={"schema","stdoutBytes","stderrBytes","signals","rawOutputIncluded"},
             "offline_unknown_sdk_text_never_emitted")
        cases+=1
    combined=avd_create_diagnostics(b"AVD not created.",b"Package path is not valid.")
    need(combined["signals"]==["package_path_not_valid","avd_not_created"],
         "offline_avd_diagnostic_multiple_signals")
    cases+=1
    for stdout,stderr in (("text",b""),(b"",bytearray()),(b"x"*(OUTPUT_LIMIT+1),b"")):
        try: avd_create_diagnostics(stdout,stderr)
        except Refuse as error: need(str(error)=="avd_diagnostic_output_invalid",
                                     "offline_avd_diagnostic_wrong_reason")
        else: raise Refuse("offline_avd_diagnostic_expected_refusal")
        cases+=1
    enriched=child_failed_refusal("avd_create",1,stdout=b"",stderr=b"AVD not created.")
    need(enriched.child_failure["avdDiagnostics"]["signals"]==["avd_not_created"]
         and str(enriched)=="child_failed","offline_avd_diagnostic_refusal")
    cases+=1
    ordinary=child_failed_refusal("adb_start_server",1,stdout=b"private",stderr=b"private")
    need(ordinary.child_failure=={"operation":"adb_start_server","exitCode":1},
         "offline_avd_diagnostic_operation_scope")
    cases+=1
    saved_progress=dict(RUN_PROGRESS)
    saved_progress["cleanupFailureStages"]=list(RUN_PROGRESS.get("cleanupFailureStages",[]))
    saved_popen=subprocess.Popen
    saved_stop_group=stop_group
    class CleanupFixtureProcess:
        stdin=None; stdout=None; stderr=None; returncode=1
        def wait(self,timeout=None): return self.returncode
    def uncertain_stop(_process,stage="child_process_group_stop"):
        raise RuntimeError("private-cleanup-detail")
    try:
        fixture_progress=dict(saved_progress)
        fixture_progress["cleanupFailureStages"]=list(
            saved_progress.get("cleanupFailureStages",[]))
        globals()["RUN_PROGRESS"]={**fixture_progress,"cleanupProven":True}
        subprocess.Popen=lambda *_args,**_kwargs:CleanupFixtureProcess()
        globals()["stop_group"]=uncertain_stop
        try: run(["source-only-fixture"],Path("."),{},operation="adb_start_server")
        except Refuse as error:
            need(str(error)=="owned_cleanup_unproven" and
                 error.primary_failure=={"kind":"runner_refusal","reasonCode":"child_failed"} and
                 error.child_failure=={"operation":"adb_start_server","exitCode":1} and
                 error.cleanup_failure_stages==("child_process_group_stop",),
                 "offline_uncertain_cleanup_semantics_invalid")
        else: raise Refuse("offline_uncertain_cleanup_expected_failure")
        need(RUN_PROGRESS.get("cleanupProven") is False and
             RUN_PROGRESS.get("ownedChildCleanupUncertain") is True and
             RUN_PROGRESS.get("cleanupFailureStages")==["child_process_group_stop"],
             "offline_uncertain_cleanup_false_pass")
        globals()["stop_group"]=lambda _process,stage="child_process_group_stop":None
        CleanupFixtureProcess.returncode=0
        run(["source-only-fixture"],Path("."),{},operation="adb_start_server")
        need(mark_cleanup_proven() is False and
             RUN_PROGRESS.get("cleanupProven") is False and
             RUN_PROGRESS.get("ownedChildCleanupUncertain") is True and
             RUN_PROGRESS.get("cleanupFailureStages")==["child_process_group_stop"],
             "offline_uncertain_cleanup_cleared_by_later_child")
    finally:
        subprocess.Popen=saved_popen
        globals()["stop_group"]=saved_stop_group
        globals()["RUN_PROGRESS"]=saved_progress
    cases+=1
    # Synthetic registration XML is a test fixture, never written by runtime setup.
    metadata_fixture=(b'<repository xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
      b'<localPackage path="emulator"><type-details xsi:type="generic:genericDetailsType"/>'
      b'<revision><major>37</major><minor>3</minor><micro>10</micro></revision>'
      b'</localPackage></repository>')
    need(parse_registered_emulator_metadata(metadata_fixture)=={
      "package":"emulator","revision":EMU_VERSION,
      "metadataScope":"sdkmanager_generated_registration_only"},
      "offline_registered_metadata_positive")
    cases+=1
    invalid_registered_metadata=(
      (b"","emulator_sdk_metadata_invalid"),
      (None,"emulator_sdk_metadata_invalid"),
      ("text","emulator_sdk_metadata_invalid"),
      (b"<broken>","emulator_sdk_metadata_invalid"),
      (metadata_fixture.replace(b'path="emulator"',b'path="platform-tools"'),"emulator_sdk_package_identity"),
      (metadata_fixture.replace(b"<micro>10</micro>",b"<micro>9</micro>"),"emulator_sdk_package_identity"),
      (metadata_fixture.replace(b"genericDetailsType",b"otherDetailsType"),"emulator_sdk_package_identity"),
      (metadata_fixture.replace(b"</localPackage>",b"</localPackage><localPackage path='emulator'/>"),"emulator_sdk_package_identity"),
      (b'<!DOCTYPE repository>'+metadata_fixture,"emulator_sdk_metadata_invalid"),
      (b"x"*262145,"emulator_sdk_metadata_invalid"),
    )
    for raw,reason in invalid_registered_metadata:
        try: parse_registered_emulator_metadata(raw)
        except Refuse as error: need(str(error)==reason,"offline_registered_metadata_wrong_reason")
        else: raise Refuse("offline_registered_metadata_expected_refusal")
        cases+=1
    child=child_failure_record("avd_create",17)
    refusal=child_failed_refusal("avd_create",17)
    ordinary=child_failed_refusal(None,17)
    need(child=={"operation":"avd_create","exitCode":17}
         and str(refusal)=="child_failed" and refusal.child_failure==child
         and str(ordinary)=="child_failed" and ordinary.child_failure is None
         and "secret-path" not in json.dumps(child),
         "offline_child_failure_detail_fixture")
    cases+=1
    for operation,code,reason in (("avd_create /secret-path",17,"child_operation_invalid"),
                                  ("adb_start_server",True,"child_exit_code_invalid"),
                                  ("adb_boot_probe",256,"child_exit_code_invalid")):
        try: child_failure_record(operation,code)
        except Refuse as error: need(str(error)==reason,"offline_child_failure_wrong_reason")
        else: raise Refuse("offline_child_failure_expected_refusal")
        cases+=1
    class SyntheticUnexpected(Exception): pass
    evidence=internal_failure_evidence(SyntheticUnexpected("secret"),"identity_prepare")
    need(evidence=={"phase":"identity_prepare","exceptionCategory":"Other","errno":None}
         and "SyntheticUnexpected" not in json.dumps(evidence)
         and "secret" not in json.dumps(evidence),
         "offline_internal_failure_other_fixture")
    cases+=1
    # These pins are the exact vendor source.properties member bytes, not a synthesized file.
    metadata=parse_emulator_source_properties(EMU_SOURCE_PROPERTIES)
    need(len(EMU_SOURCE_PROPERTIES)==103 and
         hashlib.sha256(EMU_SOURCE_PROPERTIES).hexdigest()==EMU_METADATA_SHA256 and
         metadata==EMU_METADATA_FIELDS,
         "offline_emulator_metadata_positive")
    cases+=1
    metadata_cases=(
        (EMU_SOURCE_PROPERTIES.replace(b"37.3.10",b"37.2.12"),"emulator_revision_invalid"),
        (EMU_SOURCE_PROPERTIES.replace(b"16970787",b"16740728"),"emulator_revision_invalid"),
        (b"\n".join(line for line in EMU_SOURCE_PROPERTIES.splitlines()
                      if not line.startswith(b"Pkg.BuildId=")),"emulator_revision_invalid"),
        (EMU_SOURCE_PROPERTIES+b"\nPkg.Path=emulator","emulator_metadata_duplicate"),
        (EMU_SOURCE_PROPERTIES+b"\n","emulator_metadata_digest_invalid"),
        (b"", "emulator_metadata_size_invalid"),
        (b"x"*(EMU_METADATA_LIMIT+1),"emulator_metadata_size_invalid"),
    )
    for raw,reason in metadata_cases:
        try:
            parse_emulator_source_properties(raw)
        except Refuse as error:
            need(str(error)==reason,"offline_emulator_metadata_wrong_reason")
        else:
            raise Refuse("offline_emulator_metadata_expected_refusal")
        cases+=1
    invalid=[]
    invalid.append((b"no report",b"","test_report_missing_or_ambiguous","en"))
    invalid.append((REPORT_PREFIX.encode()+encoded+b"\n"+REPORT_PREFIX.encode()+encoded,b"",
                    "test_report_missing_or_ambiguous","en"))
    invalid.append((REPORT_PREFIX.encode()+json.dumps({**valid,"locale":"my"}).encode(),b"",
                    "test_report_values_invalid","en"))
    bad_portrait={**tablet_fixture["portrait"],"logicalWidth":411.0}
    bad_profile={**tablet_fixture,"profileId":"medium_phone"}
    bad_viewport={**tablet_fixture,"portrait":bad_portrait}
    short_viewports=[]
    for logical_width in (480.0,533.0):
        short_viewports.append({**tablet_fixture["portrait"],
          "logicalWidth":logical_width,"devicePixelRatio":2.0,
          "physicalWidth":int(logical_width*2),"physicalHeight":2560})
    bad_effect={**tablet_fixture,"salesAfterRotation":1}
    bad_target={**tablet_fixture,"confirmTargetMinDp":47.0}
    bad_layout_claim={**tablet_fixture,"basketLayoutBeforeRotation":"compact"}
    bad_contents={**tablet_fixture,"basketContentsAfterRotation":
                  {"productName":"Tea","quantity":2,"totalMmk":5000}}
    bad_split_review={**tablet_fixture,"reviewTargetMinDpBeforeRotation":48.0}
    bad_compact_review={**compact_fixture,"reviewTargetMinDpBeforeRotation":None}
    bad_ime={**tablet_fixture,"imeViewInsetsBottom":0.0}
    for tablet,reason in ((bad_profile,"test_tablet_evidence_invalid"),
                          (bad_viewport,"test_tablet_evidence_invalid"),
                          *[( {**tablet_fixture,"portrait":view},
                              "test_tablet_evidence_invalid") for view in short_viewports],
                          (bad_effect,"test_tablet_rotation_effect_invalid"),
                          (bad_target,"test_tablet_target_invalid"),
                          (bad_layout_claim,"test_tablet_layout_invalid"),
                          (bad_contents,"test_tablet_basket_contents_invalid"),
                          (bad_split_review,"test_tablet_target_invalid"),
                          (bad_compact_review,"test_tablet_target_invalid"),
                          (bad_ime,"test_tablet_ime_invalid")):
        invalid.append((REPORT_PREFIX.encode()+json.dumps({**valid,"tabletEvidence":tablet}).encode(),
                        b"",reason,"en"))
    invalid.append((REPORT_PREFIX.encode()+json.dumps({**valid,"extra":"x"}).encode(),b"",
                    "test_report_shape_invalid","en"))
    invalid.append((REPORT_PREFIX.encode()+json.dumps({**valid,"explicitTestTapCalls":True}).encode(),b"",
                    "test_report_metric_invalid","en"))
    invalid.append((REPORT_PREFIX.encode()+json.dumps({**valid,
                    "restartCheckpointSha256":True}).encode(),b"",
                    "test_report_values_invalid","en"))
    invalid.append((REPORT_PREFIX.encode()+json.dumps({**valid,
                    "restartCheckpointSha256":"b"*63}).encode(),b"",
                    "test_report_values_invalid","en"))
    invalid.append((REPORT_PREFIX.encode()+json.dumps({**valid,
                    "appMainToFinalDatabaseAssertionsMilliseconds":500}).encode(),b"",
                    "test_report_metric_invalid","en"))
    invalid.append((REPORT_PREFIX.encode()+b'{"scenario":"x","scenario":"y"}',b"",
                    "report_json_duplicate_key","en"))
    invalid.append((REPORT_PREFIX.encode()+encoded,b"","test_report_values_invalid","my"))
    for out,err,reason,locale in invalid:
        try: parse_report(out,err,locale)
        except Refuse as error: need(str(error)==reason,"offline_fixture_wrong_reason")
        else: raise Refuse("offline_fixture_expected_refusal")
        cases+=1
    cases+=run_tablet_user_rotation_tests()
    cases+=run_tablet_exception_diagnostic_tests()
    cases+=run_tablet_structured_render_flex_tests()
    cases+=run_cash_handler_preservation_source_test()
    cash_path_cases=run_cash_path_observation_tests()
    need(cash_path_cases==32,"offline_cash_path_observation_case_count")
    cases+=cash_path_cases
    cases+=run_cash_path_observation_source_test()
    widget_diagnostic_cases=run_flutter_widget_diagnostic_tests()
    need(widget_diagnostic_cases==9,"offline_widget_diagnostic_case_count")
    cases+=widget_diagnostic_cases
    apk_build_diagnostic_cases=run_flutter_apk_build_diagnostic_tests()
    need(apk_build_diagnostic_cases==23,
         "offline_flutter_apk_build_diagnostic_case_count")
    cases+=apk_build_diagnostic_cases
    fs_cases=run_emulator_metadata_filesystem_tests()
    need(fs_cases==6,"offline_emulator_metadata_fs_case_count")
    cases+=fs_cases
    process_cases=run_child_diagnostic_process_tests()
    need(process_cases==13,"offline_child_process_case_count")
    cases+=process_cases
    deadline_process_cases=run_flutter_drive_deadline_process_tests()
    need(deadline_process_cases==7,"offline_drive_deadline_process_case_count")
    cases+=deadline_process_cases
    stderr_cases=run_emulator_stderr_diagnostic_tests()
    need(stderr_cases==32,"offline_emulator_stderr_case_count")
    cases+=stderr_cases
    readiness_cases=run_emulator_readiness_tests()
    need(readiness_cases==21,"offline_emulator_readiness_case_count")
    cases+=readiness_cases
    registered_fs_cases=run_registered_emulator_filesystem_tests()
    need(registered_fs_cases==12,"offline_registered_fs_case_count")
    cases+=registered_fs_cases
    home_fs_cases=run_android_home_environment_filesystem_tests()
    need(home_fs_cases==4,"offline_android_home_case_count")
    cases+=home_fs_cases
    cleanup_cases=run_cleanup_failure_tests()
    need(cleanup_cases==12,"offline_cleanup_failure_case_count")
    cases+=cleanup_cases
    task_remove_cases=run_owned_task_directory_removal_tests()
    need(task_remove_cases==21,"offline_owned_task_remove_case_count")
    cases+=task_remove_cases
    task_failure_evidence_cases=run_task_directory_cleanup_failure_evidence_tests()
    need(task_failure_evidence_cases==8,
         "offline_task_directory_cleanup_failure_evidence_case_count")
    cases+=task_failure_evidence_cases
    port_cases=run_adb_server_port_check_tests()
    need(port_cases==7,"offline_adb_server_port_case_count")
    cases+=port_cases
    fixed_port_cases=run_emulator_fixed_port_tests()
    need(fixed_port_cases==33,"offline_emulator_fixed_port_case_count")
    cases+=fixed_port_cases
    acceleration_cases=run_locale_acceleration_admission_tests()
    need(acceleration_cases==9,"offline_locale_acceleration_case_count")
    cases+=acceleration_cases
    kvm_scope_cases=run_scoped_kvm_lifecycle_tests()
    need(kvm_scope_cases==52,"offline_kvm_scope_case_count")
    cases+=kvm_scope_cases
    kvm_phase_cases=run_kvm_acl_phase_observation_tests()
    need(kvm_phase_cases==4,"offline_kvm_acl_phase_case_count")
    cases+=kvm_phase_cases
    port_mapping_cases=run_adb_server_port_mapping_tests()
    need(port_mapping_cases==5,"offline_adb_server_port_mapping_case_count")
    cases+=port_mapping_cases
    print(json.dumps({"schema":"supermega.first_sale_runner_offline.v1",
                      "status":"passed","cases":cases},sort_keys=True,
                     separators=(",",":")))

def child_env(task,port,locale="setup"):
    name=locale or "setup"
    tmp=task/"tmp"/name
    avdhome=task/"avd-home"/name
    legacyhome=task/"android-user"/name
    prefshome=legacyhome/".android"
    for path in (tmp,avdhome,task/"pub-cache",task/"gradle",legacyhome,prefshome):
        path.mkdir(parents=True,exist_ok=True,mode=0o700)
    keys=("PATH","HOME","RUNNER_TEMP","ANDROID_HOME","ANDROID_SDK_ROOT","JAVA_HOME",
          "FLUTTER_ROOT","HTTP_PROXY","HTTPS_PROXY","NO_PROXY","ALL_PROXY",
          "SSL_CERT_FILE","SSL_CERT_DIR","CURL_CA_BUNDLE")
    e={k:os.environ[k] for k in keys if k in os.environ}
    sdk=os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME")
    need(sdk and Path(sdk).is_dir() and not Path(sdk).is_symlink(),"android_sdk_missing")
    e.update({"ANDROID_HOME":sdk,"ANDROID_SDK_ROOT":sdk,
      "ANDROID_SDK_HOME":str(legacyhome),
      "ANDROID_USER_HOME":str(prefshome),
      "ANDROID_AVD_HOME":str(avdhome),"GRADLE_USER_HOME":str(task/"gradle"),
      "GRADLE_OPTS":"-Dorg.gradle.daemon=false -Dorg.gradle.vfs.watch=false",
      "PUB_CACHE":str(task/"pub-cache"),"TMPDIR":str(tmp),
      "ANDROID_ADB_SERVER_PORT":str(port),"CI":"true",
      "SHOP_CONNECTED_ORDERS_ENABLED":"","SUPABASE_URL":"",
      "SUPABASE_PUBLISHABLE_KEY":"","SHOP_API_BASE_URL":"",
      "ORG_GRADLE_PROJECT_SHOP_ANDROID_KEYSTORE_PATH":"",
      "ORG_GRADLE_PROJECT_SHOP_ANDROID_KEY_ALIAS":"",
      "ORG_GRADLE_PROJECT_SHOP_ANDROID_STORE_PASSWORD":"",
      "ORG_GRADLE_PROJECT_SHOP_ANDROID_KEY_PASSWORD":""})
    return e
def run_android_home_environment_filesystem_tests():
    # Android SDK compares SDK_HOME/.android with USER_HOME and rejects conflicts.
    # Exercise our actual producer on private filesystem fixtures; never invoke SDK.
    saved_env=dict(os.environ)
    try:
        with tempfile.TemporaryDirectory(prefix="shopqa-home-contract-") as temp:
            root=Path(temp); sdk=root/"synthetic-sdk"; sdk.mkdir()
            os.environ.clear()
            os.environ.update({"ANDROID_HOME":str(sdk),"ANDROID_SDK_ROOT":str(sdk),
                               "ANDROID_PREFS_ROOT":"untrusted-inherited-value",
                               "JAVA_TOOL_OPTIONS":"untrusted-inherited-value",
                               "GRADLE_OPTS":"untrusted-inherited-value"})
            homes=[]; cases=0
            for locale in ("setup","en","my"):
                env=child_env(root/"task",19000,locale)
                legacy=Path(env["ANDROID_SDK_HOME"])
                current=Path(env["ANDROID_USER_HOME"])
                need(legacy/".android"==current and legacy.is_dir() and current.is_dir()
                     and current.is_relative_to(root/"task") and
                     "ANDROID_PREFS_ROOT" not in env and "JAVA_TOOL_OPTIONS" not in env and
                     env.get("GRADLE_OPTS")==
                       "-Dorg.gradle.daemon=false -Dorg.gradle.vfs.watch=false",
                     "offline_android_home_contract")
                homes.append(current); cases+=1
            need(len(set(homes))==3,"offline_android_home_locale_isolation")
            return cases+1
    finally:
        os.environ.clear(); os.environ.update(saved_env)

def extract_checked(archive,dest,deadline):
    base=Path(dest).resolve()
    with zipfile.ZipFile(archive) as z:
        items=z.infolist(); seen=set(); expanded=0
        need(0<len(items)<=12000,"emulator_archive_entries")
        for i in items:
            n=i.filename; parts=n.rstrip("/").split("/")
            need(n and not n.startswith("/") and "\\" not in n and "\0" not in n
                 and all(p not in ("",".","..") for p in parts),"emulator_archive_path")
            key="/".join(parts).casefold()
            need(key not in seen,"emulator_archive_alias"); seen.add(key)
            mode=(i.external_attr>>16)&0xffff; kind=stat.S_IFMT(mode)
            need(kind in (0,stat.S_IFREG,stat.S_IFDIR)
                 and not(i.is_dir() and kind==stat.S_IFREG)
                 and not(not i.is_dir() and kind==stat.S_IFDIR),"emulator_archive_type")
            expanded+=i.file_size; need(expanded<=2*1024**3,"emulator_archive_expansion")
        for i in items:
            need(time.monotonic()<deadline,"job_budget")
            target=base.joinpath(*i.filename.rstrip("/").split("/"))
            need(target.resolve(strict=False).is_relative_to(base),"emulator_archive_path")
            if i.is_dir():
                target.mkdir(parents=True,exist_ok=True,mode=0o700); os.chmod(target,0o700)
            else:
                target.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
                fd=os.open(target,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
                try:
                    with os.fdopen(fd,"wb",closefd=False) as dst,z.open(i) as src:
                        while True:
                            need(time.monotonic()<deadline,"job_budget")
                            chunk=src.read(1024*1024)
                            if not chunk: break
                            dst.write(chunk)
                    mode=(i.external_attr>>16)&0o111
                    os.fchmod(fd,0o700 if mode else 0o600)
                finally: os.close(fd)
def parse_emulator_source_properties(raw):
    need(type(raw) is bytes and 0<len(raw)<=EMU_METADATA_LIMIT,
         "emulator_metadata_size_invalid")
    try:
        text=raw.decode("ascii","strict")
    except UnicodeDecodeError:
        raise Refuse("emulator_metadata_invalid") from None
    fields={}
    for line in text.splitlines():
        need(line and "=" in line,"emulator_metadata_invalid")
        key,value=line.split("=",1)
        need(key and key not in fields,"emulator_metadata_duplicate")
        fields[key]=value
    need(fields==EMU_METADATA_FIELDS,"emulator_revision_invalid")
    need(len(raw)==EMU_METADATA_SIZE and
         hashlib.sha256(raw).hexdigest()==EMU_METADATA_SHA256,
         "emulator_metadata_digest_invalid")
    return fields

def read_emulator_source_properties(path,deadline):
    fd=None
    try:
        before_path=os.stat(path,follow_symlinks=False)
        need(stat.S_ISREG(before_path.st_mode) and
             0<before_path.st_size<=EMU_METADATA_LIMIT,
             "emulator_metadata_file_invalid")
        fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_CLOEXEC)
        before=os.fstat(fd)
        need(stat.S_ISREG(before.st_mode) and
             (before.st_dev,before.st_ino,before.st_size)==
             (before_path.st_dev,before_path.st_ino,before_path.st_size),
             "emulator_metadata_identity_invalid")
        raw=bytearray()
        while True:
            need(time.monotonic()<deadline,"job_budget")
            chunk=os.read(fd,min(1024,EMU_METADATA_LIMIT+1-len(raw)))
            if not chunk: break
            raw.extend(chunk)
            need(len(raw)<=EMU_METADATA_LIMIT,"emulator_metadata_size_invalid")
        after=os.fstat(fd)
        after_path=os.stat(path,follow_symlinks=False)
        need(len(raw)==before.st_size and
             (before.st_dev,before.st_ino,before.st_size,before.st_mtime_ns,before.st_ctime_ns)==
             (after.st_dev,after.st_ino,after.st_size,after.st_mtime_ns,after.st_ctime_ns) and
             (after.st_dev,after.st_ino,after.st_size)==
             (after_path.st_dev,after_path.st_ino,after_path.st_size),
             "emulator_metadata_identity_changed")
        return parse_emulator_source_properties(bytes(raw))
    except Refuse:
        raise
    except OSError:
        raise Refuse("emulator_metadata_file_invalid") from None
    finally:
        if fd is not None: os.close(fd)

def expect_metadata_refusal(action,reason):
    try:
        action()
    except Refuse as error:
        need(str(error)==reason,"offline_emulator_metadata_fs_wrong_reason")
    else:
        raise Refuse("offline_emulator_metadata_fs_expected_refusal")

def run_emulator_metadata_filesystem_tests():
    count=0
    with tempfile.TemporaryDirectory(prefix="shop-emulator-metadata-") as temporary:
        root=Path(temporary)
        regular=root/"source.properties"
        regular.write_bytes(EMU_SOURCE_PROPERTIES)
        need(read_emulator_source_properties(regular,time.monotonic()+5)==EMU_METADATA_FIELDS,
             "offline_emulator_metadata_fs_regular")
        count+=1
        symlink=root/"source-link.properties"
        symlink.symlink_to(regular.name)
        expect_metadata_refusal(
            lambda:read_emulator_source_properties(symlink,time.monotonic()+5),
            "emulator_metadata_file_invalid")
        count+=1
        expect_metadata_refusal(
            lambda:read_emulator_source_properties(root/"missing.properties",time.monotonic()+5),
            "emulator_metadata_file_invalid")
        count+=1
        directory=root/"directory.properties"
        directory.mkdir()
        expect_metadata_refusal(
            lambda:read_emulator_source_properties(directory,time.monotonic()+5),
            "emulator_metadata_file_invalid")
        count+=1
        oversized=root/"oversized.properties"
        oversized.write_bytes(b"x"*(EMU_METADATA_LIMIT+1))
        expect_metadata_refusal(
            lambda:read_emulator_source_properties(oversized,time.monotonic()+5),
            "emulator_metadata_file_invalid")
        count+=1
        expect_metadata_refusal(
            lambda:read_emulator_source_properties(regular,time.monotonic()-1),
            "job_budget")
        count+=1
    return count

def install_emulator(root,sdk,task,e,deadline):
    archive=task/"emulator.zip"
    import urllib.request
    try:
        req=urllib.request.Request(EMU_URL,headers={"User-Agent":"shop-first-sale-qa/1"})
        with urllib.request.urlopen(req,timeout=30) as r,archive.open("xb") as f:
            need(r.geturl()==EMU_URL,"emulator_redirect")
            size=0; h=hashlib.sha256()
            while True:
                need(time.monotonic()<deadline,"job_budget")
                b=r.read(1024*1024)
                if not b: break
                size+=len(b); need(size<=EMU_SIZE,"emulator_size")
                h.update(b); f.write(b)
        need(size==EMU_SIZE and h.hexdigest()==EMU_SHA,"emulator_digest")
    except Refuse: raise
    except Exception: raise Refuse("emulator_unavailable") from None
    # AVD Manager reads default hardware definitions from the registered SDK package.
    # Do not invent package.xml or execute a different/unverified installed emulator.
    target=Path(sdk)/"emulator"
    license_file=Path(sdk)/"licenses/android-sdk-license"
    need(license_file.is_file() and not license_file.is_symlink(),
         "android_license_not_preaccepted")
    set_phase("emulator_sdk_registration")
    if target.exists() or target.is_symlink():
        need(target.is_dir() and not target.is_symlink(),"emulator_sdk_root_invalid")
    else:
        manager=Path(sdk)/"cmdline-tools/latest/bin/sdkmanager"
        run([str(manager),"--sdk_root="+str(sdk),"--channel=0","--install","emulator"],
            root,e,bounded_time(deadline,300),operation="sdkmanager_install_emulator")
    registered=verify_registered_emulator(archive,target,deadline)
    need(registered["verifiedVendorFiles"]==398 and
         registered["verifiedVendorBytes"]==892942977,"emulator_sdk_archive_invalid")
    metadata=read_emulator_source_properties(target/EMU_METADATA_PATH,deadline)
    binary=target/"emulator"
    need(metadata["Pkg.Path"]=="emulator" and
         metadata["Pkg.Revision"]==EMU_VERSION and
         metadata["Pkg.BuildId"]==EMU_BUILD_ID and
         binary.is_file() and not binary.is_symlink() and os.access(binary,os.X_OK),
         "emulator_revision_invalid")
    return binary
def xml_name(element):
    return element.tag.rsplit("}",1)[-1]
def xml_child(element,name):
    return next((child for child in list(element) if xml_name(child)==name),None)
def xml_text(element,name,default=""):
    child=xml_child(element,name)
    return (child.text or "").strip() if child is not None else default

def parse_registered_emulator_metadata(raw):
    need(type(raw) is bytes and 0<len(raw)<=262144 and
         b"<!DOCTYPE" not in raw.upper() and b"<!ENTITY" not in raw.upper(),
         "emulator_sdk_metadata_invalid")
    try: root=ET.fromstring(raw)
    except ET.ParseError: raise Refuse("emulator_sdk_metadata_invalid") from None
    local=[node for node in root.iter() if xml_name(node)=="localPackage"]
    need(len(local)==1 and local[0].get("path")=="emulator",
         "emulator_sdk_package_identity")
    revision=xml_child(local[0],"revision")
    details=xml_child(local[0],"type-details")
    kind=details.get("{http://www.w3.org/2001/XMLSchema-instance}type","") if details is not None else ""
    need(revision is not None and
         tuple(xml_text(revision,key,"0") for key in ("major","minor","micro"))==
             tuple(EMU_VERSION.split(".")) and
         kind.split(":")[-1]=="genericDetailsType",
         "emulator_sdk_package_identity")
    return {"package":"emulator","revision":EMU_VERSION,
            "metadataScope":"sdkmanager_generated_registration_only"}

def read_registered_emulator_metadata(path):
    fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_CLOEXEC)
    try:
        before=os.fstat(fd)
        need(stat.S_ISREG(before.st_mode) and 0<before.st_size<=262144,
             "emulator_sdk_metadata_invalid")
        raw=bytearray()
        while len(raw)<=262144:
            chunk=os.read(fd,65536)
            if not chunk: break
            raw.extend(chunk)
        after=os.fstat(fd)
        need((before.st_dev,before.st_ino,before.st_size,before.st_mtime_ns)==
             (after.st_dev,after.st_ino,after.st_size,after.st_mtime_ns) and
             len(raw)==before.st_size,"emulator_sdk_metadata_changed")
    finally: os.close(fd)
    return parse_registered_emulator_metadata(bytes(raw))

def verify_registered_emulator(archive,target,deadline):
    # This proves a byte comparison only. The caller separately pins the full archive.
    need(target.is_dir() and not target.is_symlink(),"emulator_sdk_root_invalid")
    root_info=os.stat(target,follow_symlinks=False)
    with zipfile.ZipFile(archive) as z:
        expected={}; seen=set(); expected_dirs={"."}; expanded=0
        entries=z.infolist()
        need(0<len(entries)<=12000,"emulator_sdk_archive_invalid")
        for entry in entries:
            name=entry.filename
            parts=name.rstrip("/").split("/")
            mode=(entry.external_attr>>16)&0xffff
            need(not name.startswith("/") and "\\" not in name and ":" not in name
                 and "\0" not in name and parts[0]=="emulator"
                 and all(part not in ("",".","..") for part in parts)
                 and stat.S_IFMT(mode) in (0,stat.S_IFREG,stat.S_IFDIR),
                 "emulator_sdk_archive_invalid")
            alias="/".join(parts).casefold()
            need(alias not in seen,"emulator_sdk_archive_invalid"); seen.add(alias)
            if entry.is_dir():
                for count in range(2,len(parts)+1):
                    expected_dirs.add("/".join(parts[1:count]))
                continue
            need(len(parts)>1,"emulator_sdk_archive_invalid")
            rel="/".join(parts[1:]); expected[rel]=entry
            expanded+=entry.file_size
            need(expanded<=2*1024**3,"emulator_sdk_archive_invalid")
            for count in range(2,len(parts)):
                expected_dirs.add("/".join(parts[1:count]))
        need({"emulator","source.properties","lib/hardware-properties.ini"}<=set(expected)
             and "package.xml" not in expected,"emulator_sdk_archive_invalid")
        files=set()
        def walk_error(_error): raise Refuse("emulator_sdk_tree_unreadable")
        for current,dirs,names in os.walk(target,topdown=True,followlinks=False,onerror=walk_error):
            current_path=Path(current)
            rel_dir="." if current_path==target else current_path.relative_to(target).as_posix()
            need(rel_dir in expected_dirs,"emulator_sdk_unexpected_directory")
            for dirname in dirs:
                info=os.stat(current_path/dirname,follow_symlinks=False)
                need(stat.S_ISDIR(info.st_mode) and info.st_dev==root_info.st_dev,
                     "emulator_sdk_directory_invalid")
            for filename in names:
                path=current_path/filename
                rel=path.relative_to(target).as_posix()
                info=os.stat(path,follow_symlinks=False)
                need(stat.S_ISREG(info.st_mode) and info.st_dev==root_info.st_dev,
                     "emulator_sdk_file_invalid")
                need(rel in expected or rel=="package.xml","emulator_sdk_unexpected_file")
                need(rel not in files,"emulator_sdk_unexpected_file"); files.add(rel)
        need(files==set(expected)|{"package.xml"},"emulator_sdk_member_set_incomplete")
        for rel,entry in expected.items():
            need(time.monotonic()<deadline,"job_budget")
            digest=hashlib.sha256(); size=0
            with z.open(entry) as source:
                while True:
                    need(time.monotonic()<deadline,"job_budget")
                    chunk=source.read(1024*1024)
                    if not chunk: break
                    size+=len(chunk); need(size<=entry.file_size,"emulator_sdk_archive_invalid")
                    digest.update(chunk)
            need(size==entry.file_size and
                 stable_file_digest(target/rel,size,deadline)==digest.hexdigest(),
                 "emulator_sdk_vendor_file_mismatch")
        metadata=read_registered_emulator_metadata(target/"package.xml")
    return {**metadata,"verifiedVendorFiles":len(expected),"verifiedVendorBytes":expanded}

def run_registered_emulator_filesystem_tests():
    # Tiny synthetic ZIP/SDK trees only; no SDK Manager, emulator, AVD or network.
    cases=0
    fixture_xml=(b'<repository xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
      b'<localPackage path="emulator"><type-details xsi:type="generic:genericDetailsType"/>'
      b'<revision><major>37</major><minor>3</minor><micro>10</micro></revision>'
      b'</localPackage></repository>')
    variants=("valid","tamper","extra","missing_vendor","wrong_revision",
              "missing_metadata","root_link","file_link","extra_directory",
              "oversize_metadata","foreign_archive_path","vendor_package_xml")
    for variant in variants:
        with tempfile.TemporaryDirectory(prefix="shop-sdk-emulator-fixture-") as temp:
            fixture=Path(temp); target=fixture/"sdk-emulator"; target.mkdir()
            (target/"lib").mkdir()
            vendor={"emulator":b"SYNTHETIC_EMULATOR_BYTES\n",
                    "source.properties":EMU_SOURCE_PROPERTIES,
                    "lib/hardware-properties.ini":b"SYNTHETIC_HARDWARE_DEFINITIONS\n"}
            for rel,data in vendor.items(): (target/rel).write_bytes(data)
            (target/"package.xml").write_bytes(fixture_xml)
            archive=fixture/"vendor.zip"
            with zipfile.ZipFile(archive,"w") as z:
                for rel,data in vendor.items(): z.writestr("emulator/"+rel,data)
                if variant=="foreign_archive_path": z.writestr("other/file",b"x")
                if variant=="vendor_package_xml": z.writestr("emulator/package.xml",fixture_xml)
            expected=None; checked_target=target
            if variant=="tamper":
                (target/"emulator").write_bytes(b"synthetic_emulator_bytes\n")
                expected="emulator_sdk_vendor_file_mismatch"
            elif variant=="extra":
                (target/"unexpected.bin").write_bytes(b"x"); expected="emulator_sdk_unexpected_file"
            elif variant=="missing_vendor":
                (target/"emulator").unlink(); expected="emulator_sdk_member_set_incomplete"
            elif variant=="wrong_revision":
                (target/"package.xml").write_bytes(fixture_xml.replace(b"<micro>10</micro>",b"<micro>9</micro>"))
                expected="emulator_sdk_package_identity"
            elif variant=="missing_metadata":
                (target/"package.xml").unlink(); expected="emulator_sdk_member_set_incomplete"
            elif variant=="root_link":
                checked_target=fixture/"root-link"; checked_target.symlink_to(target,target_is_directory=True)
                expected="emulator_sdk_root_invalid"
            elif variant=="file_link":
                outside=fixture/"outside"; outside.write_bytes(vendor["emulator"])
                (target/"emulator").unlink(); (target/"emulator").symlink_to(outside)
                expected="emulator_sdk_file_invalid"
            elif variant=="extra_directory":
                (target/"unexpected-dir").mkdir(); expected="emulator_sdk_unexpected_directory"
            elif variant=="oversize_metadata":
                (target/"package.xml").write_bytes(b"x"*262145); expected="emulator_sdk_metadata_invalid"
            elif variant in ("foreign_archive_path","vendor_package_xml"):
                expected="emulator_sdk_archive_invalid"
            try:
                result=verify_registered_emulator(archive,checked_target,time.monotonic()+10)
            except Refuse as error:
                need(expected is not None and str(error)==expected,
                     "offline_registered_fs_wrong_reason")
            else:
                need(expected is None and result["verifiedVendorFiles"]==3 and
                     result["revision"]==EMU_VERSION,"offline_registered_fs_false_pass")
            cases+=1
    return cases

def verify_official_image_manifest(deadline):
    import urllib.request
    request=urllib.request.Request(IMAGE_MANIFEST_URL,
       headers={"User-Agent":"shop-first-sale-qa/1"})
    try:
        chunks=[]; total=0
        with urllib.request.urlopen(request,timeout=min(15,max(1,deadline-time.monotonic()))) as response:
            need(response.geturl()==IMAGE_MANIFEST_URL,"image_manifest_redirect")
            while True:
                need(time.monotonic()<deadline,"job_budget")
                chunk=response.read(min(65536,IMAGE_MANIFEST_SIZE+1-total))
                if not chunk: break
                total+=len(chunk); need(total<=IMAGE_MANIFEST_SIZE,"image_manifest_size_limit")
                chunks.append(chunk)
        data=b"".join(chunks)
    except Refuse: raise
    except Exception: raise Refuse("image_manifest_unavailable") from None
    need(len(data)==IMAGE_MANIFEST_SIZE and
         hashlib.sha256(data).hexdigest()==IMAGE_MANIFEST_SHA256,
         "image_manifest_digest_mismatch")
    try: root=ET.fromstring(data)
    except ET.ParseError: raise Refuse("image_manifest_invalid") from None
    packages=[node for node in root.iter()
              if xml_name(node)=="remotePackage" and node.get("path")==IMAGE]
    need(len(packages)==1,"image_manifest_package_missing")
    package=packages[0]
    revision=xml_child(package,"revision")
    details=xml_child(package,"type-details")
    tag=xml_child(details,"tag") if details is not None else None
    abi=xml_text(details,"abi") if details is not None else ""
    licenses=[node.get("ref") for node in list(package)
              if xml_name(node)=="uses-license"]
    archive_nodes=[node for node in package.iter() if xml_name(node)=="archive"]
    complete=[xml_child(node,"complete") for node in archive_nodes]
    complete=[node for node in complete if node is not None]
    need(revision is not None and
         (xml_text(revision,"major","0"),xml_text(revision,"minor","0"),
          xml_text(revision,"micro","0"))==("2","0","0")
         and details is not None and xml_text(details,"api-level")==IMAGE_API_LEVEL
         and xml_text(details,"extension-level")==IMAGE_EXTENSION_LEVEL
         and abi==IMAGE_ABI and tag is not None and xml_text(tag,"id")=="default"
         and licenses==[IMAGE_LICENSE] and len(complete)==1,
         "image_manifest_identity_mismatch")
    record=complete[0]
    checksums=[node for node in list(record)
               if xml_name(node)=="checksum" and node.get("type")=="sha1"]
    need(xml_text(record,"url")==IMAGE_ARCHIVE and
         IMAGE_ARCHIVE_URL=="https://dl.google.com/android/repository/sys-img/android/"+IMAGE_ARCHIVE and
         xml_text(record,"size")==str(IMAGE_ARCHIVE_SIZE) and
         len(checksums)==1 and (checksums[0].text or "").strip()==IMAGE_ARCHIVE_SHA1,
         "image_manifest_archive_mismatch")
    return {"manifestSha256":IMAGE_MANIFEST_SHA256,
            "archiveSha256StaticPin":IMAGE_ARCHIVE_SHA256,
            "archiveBytes":IMAGE_ARCHIVE_SIZE,"archiveSha1":IMAGE_ARCHIVE_SHA1}

def stable_file_digest(path,expected_size,deadline):
    fd=None
    try:
        before_path=os.stat(path,follow_symlinks=False)
        need(stat.S_ISREG(before_path.st_mode),"image_file_kind_invalid")
        need(before_path.st_size==expected_size,"image_file_size_mismatch")
        fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_CLOEXEC)
        before=os.fstat(fd)
        need(stat.S_ISREG(before.st_mode) and
             (before.st_dev,before.st_ino,before.st_size)==
             (before_path.st_dev,before_path.st_ino,expected_size),
             "image_file_identity_invalid")
        h=hashlib.sha256(); total=0
        while True:
            need(time.monotonic()<deadline,"job_budget")
            chunk=os.read(fd,1024*1024)
            if not chunk: break
            total+=len(chunk)
            need(total<=expected_size,"image_file_size_changed")
            h.update(chunk)
        after=os.fstat(fd); after_path=os.stat(path,follow_symlinks=False)
        need(total==expected_size and
             (before.st_dev,before.st_ino,before.st_size,before.st_mtime_ns,before.st_ctime_ns)==
             (after.st_dev,after.st_ino,after.st_size,after.st_mtime_ns,after.st_ctime_ns) and
             (after.st_dev,after.st_ino,after.st_size)==
             (after_path.st_dev,after_path.st_ino,after_path.st_size),
             "image_file_changed_during_hash")
        return h.hexdigest()
    except Refuse: raise
    except OSError: raise Refuse("image_file_unavailable") from None
    finally:
        if fd is not None: os.close(fd)

def verify_installed_image(image,deadline):
    need(image.is_dir() and not image.is_symlink(),"image_root_invalid")
    root_info=os.stat(image,follow_symlinks=False)
    expected_files={}
    for vendor_path,pin in IMAGE_FILES.items():
        need(vendor_path.startswith("x86_64/") and len(vendor_path)>len("x86_64/"),
             "image_manifest_path_invalid")
        expected_files[vendor_path[len("x86_64/"):]]=pin
    expected_dirs={"."}
    for rel in expected_files:
        parts=Path(rel).parts
        for count in range(1,len(parts)):
            expected_dirs.add(Path(*parts[:count]).as_posix())
    verified=set(); package_metadata=None; package_count=0
    def onerror(_error):
        raise Refuse("image_tree_unreadable")
    for current,dirs,files in os.walk(image,topdown=True,followlinks=False,onerror=onerror):
        current_path=Path(current)
        relative_dir="." if current_path==image else current_path.relative_to(image).as_posix()
        need(relative_dir in expected_dirs,"image_unexpected_directory")
        for dirname in list(dirs):
            path=current_path/dirname
            info=os.stat(path,follow_symlinks=False)
            need(stat.S_ISDIR(info.st_mode) and info.st_dev==root_info.st_dev,
                 "image_directory_kind_or_device_invalid")
        for filename in files:
            path=current_path/filename
            rel=path.relative_to(image).as_posix()
            info=os.stat(path,follow_symlinks=False)
            need(stat.S_ISREG(info.st_mode) and info.st_dev==root_info.st_dev,
                 "image_file_kind_or_device_invalid")
            if rel=="package.xml":
                package_count+=1
                need(package_count==1 and info.st_size<=262144,
                     "image_package_metadata_invalid")
                raw=bytearray()
                fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_CLOEXEC)
                try:
                    while len(raw)<=262144:
                        chunk=os.read(fd,65536)
                        if not chunk: break
                        raw.extend(chunk)
                finally: os.close(fd)
                need(len(raw)<=262144,"image_package_metadata_oversize")
                try: package_metadata=ET.fromstring(bytes(raw))
                except ET.ParseError: raise Refuse("image_package_metadata_invalid") from None
                continue
            need(rel in expected_files and rel not in verified,"image_unexpected_file")
            size,digest=expected_files[rel]
            need(info.st_size==size and stable_file_digest(path,size,deadline)==digest,
                 "image_member_pin_mismatch")
            verified.add(rel)
    need(verified==set(expected_files) and package_count==1 and
         package_metadata is not None,"image_member_set_incomplete")
    local=[node for node in package_metadata.iter() if xml_name(node)=="localPackage"]
    need(len(local)==1 and local[0].get("path")==IMAGE,
         "image_installed_package_identity")
    revision=xml_child(local[0],"revision")
    details=xml_child(local[0],"type-details")
    tag=xml_child(details,"tag") if details is not None else None
    need(revision is not None and
         (xml_text(revision,"major","0"),xml_text(revision,"minor","0"),
          xml_text(revision,"micro","0"))==("2","0","0")
         and details is not None and xml_text(details,"api-level")==IMAGE_API_LEVEL
         and xml_text(details,"extension-level")==IMAGE_EXTENSION_LEVEL
         and xml_text(details,"abi")==IMAGE_ABI and tag is not None
         and xml_text(tag,"id")=="default",
         "image_installed_package_identity")
    return {"verifiedVendorFiles":len(verified),"packageMetadataOnly":True,
            "systemImageBytes":IMAGE_FILES["x86_64/system.img"][0],
            "systemImageSha256":IMAGE_SHA256}

def kvm_device_identity():
    info=os.stat("/dev/kvm",follow_symlinks=False)
    need(stat.S_ISCHR(info.st_mode),"kvm_device_invalid")
    return (info.st_dev,info.st_ino,info.st_rdev,info.st_uid,info.st_gid,
            stat.S_IFMT(info.st_mode))

def kvm_device_access_ready():
    return os.access("/dev/kvm",os.R_OK|os.W_OK)

def parse_kvm_acl_semantics(raw):
    need(type(raw) is bytes and 0<len(raw)<=64*1024,"kvm_acl_unknown")
    try: text=raw.decode("utf-8","strict")
    except UnicodeDecodeError: raise Refuse("kvm_acl_unknown") from None
    headers={}; entries={}
    for line in text.splitlines():
        line=line.strip()
        if not line: continue
        if line.startswith("#"):
            match=re.fullmatch(r"# (file|owner|group|flags): (.+)",line)
            need(match is not None and match.group(1) not in headers,
                 "kvm_acl_unknown")
            headers[match.group(1)]=match.group(2)
            continue
        token=line.split(None,1)[0]
        fields=token.split(":")
        need(len(fields)==3 and fields[0] in ("user","group","mask","other") and
             re.fullmatch(r"[r-][w-][x-]",fields[2]) is not None,
             "kvm_acl_unknown")
        kind,qualifier,permissions=fields
        need((kind in ("user","group") or qualifier=="") and
             not (kind in ("mask","other") and qualifier) and
             (kind,qualifier) not in entries,"kvm_acl_unknown")
        entries[(kind,qualifier)]=permissions
    need(set(headers) in ({"file","owner","group"},
                          {"file","owner","group","flags"}) and
         headers["file"]=="/dev/kvm" and
         ("user","") in entries and ("group","") in entries and
         ("other","") in entries,"kvm_acl_unknown")
    return headers,entries

def classify_kvm_acl_difference(current,before,granted,own_grant_key=None):
    try:
        current_headers,current_entries=parse_kvm_acl_semantics(current)
        before_headers,before_entries=parse_kvm_acl_semantics(before)
        granted_headers,granted_entries=parse_kvm_acl_semantics(granted)
    except Refuse:
        return "unclassified"
    if ((current_headers,current_entries)==(before_headers,before_entries)):
        return "format_only_original"
    if ((current_headers,current_entries)==(granted_headers,granted_entries)):
        return "format_only_granted"
    grant_keys={key for key in set(before_entries)|set(granted_entries)
                if key[0]=="user" and key[1] and
                before_entries.get(key)!=granted_entries.get(key)}
    if own_grant_key is None:
        own_grant_key=next(iter(grant_keys)) if len(grant_keys)==1 else None
    classes=set()
    if current_headers.get("owner")!=granted_headers.get("owner"):
        classes.add("owner_identity_changed")
    if current_headers.get("group")!=granted_headers.get("group"):
        classes.add("group_identity_changed")
    if current_headers.get("flags")!=granted_headers.get("flags"):
        classes.add("flags_changed")
    for kind,qualifier in set(current_entries)|set(granted_entries):
        if current_entries.get((kind,qualifier))==granted_entries.get((kind,qualifier)):
            continue
        if kind=="user" and qualifier=="": classes.add("owner_permissions_changed")
        elif kind=="group" and qualifier=="": classes.add("group_permissions_changed")
        elif kind=="mask": classes.add("mask_changed")
        elif kind=="other": classes.add("other_permissions_changed")
        elif own_grant_key is None:
            classes.add("named_entry_changed")
        elif (kind,qualifier)==own_grant_key:
            classes.add("own_grant_removed" if (kind,qualifier) not in current_entries
                        else "own_grant_permissions_changed")
        elif (kind,qualifier) not in granted_entries:
            classes.add("other_named_entry_added")
        elif (kind,qualifier) not in current_entries:
            classes.add("other_named_entry_removed")
        else:
            classes.add("other_named_entry_permissions_changed")
    return next(iter(classes)) if len(classes)==1 else "multiple_changed"

def kvm_acl_permissions_union(left,right):
    need(re.fullmatch(r"[r-][w-][x-]",left) is not None and
         re.fullmatch(r"[r-][w-][x-]",right) is not None,
         "kvm_acl_unknown")
    return "".join(letter if letter in left or letter in right else "-"
                   for letter in "rwx")

def kvm_acl_permissions_intersection(left,right):
    need(re.fullmatch(r"[r-][w-][x-]",left) is not None and
         re.fullmatch(r"[r-][w-][x-]",right) is not None,
         "kvm_acl_unknown")
    return "".join(letter if letter in left and letter in right else "-"
                   for letter in "rwx")

def derive_kvm_acl_grant(raw,uid):
    need(type(uid) is int and uid>0,"kvm_acl_runner_identity_invalid")
    headers,entries=parse_kvm_acl_semantics(raw)
    own_key=("user",str(uid))
    need(own_key not in entries,"kvm_acl_preexisting_runner_entry")
    baseline_mask=entries.get(("mask",""),entries[("group","")])
    grant_mask=kvm_acl_permissions_union(baseline_mask,"rw-")
    target=dict(entries)
    target[own_key]="rw-"
    target[("mask","")]=grant_mask
    for key,permissions in entries.items():
        if key==own_key or key[0] not in ("user","group") or key==("user",""):
            continue
        before_effective=kvm_acl_permissions_intersection(
            permissions,baseline_mask)
        target_effective=kvm_acl_permissions_intersection(
            permissions,grant_mask)
        need(before_effective==target_effective,
             "kvm_acl_grant_would_broaden")
    need(kvm_acl_permissions_intersection(target[own_key],grant_mask)=="rw-",
         "kvm_acl_grant_insufficient")
    revoked=dict(target); del revoked[own_key]
    return (headers,entries,target,revoked,baseline_mask,grant_mask,own_key,
            ("mask","") in entries)

class ScopedKvm:
    def __init__(self,root,task,e):
        self.root=root; self.task=task; self.e=e; self.changed=False
        self.identity=None; self.before=None; self.granted=None
        self.before_headers=None; self.before_entries=None
        self.granted_headers=None; self.granted_entries=None
        self.revoked_entries=None; self.baseline_mask=None
        self.grant_mask=None; self.own_key=None; self.uid=None
        self.baseline_has_mask=False
        self.boot_admitted_locales=set(); self.completed_locales=set()
        self.mutation_uncertain=False; self.close_attempted=False
    def _read_acl(self):
        value=run(["getfacl","-n","-p","--","/dev/kvm"],
                  self.root,self.e,10,True)
        need(b"# file: /dev/kvm" in value,"kvm_acl_unknown")
        return value
    def _require_identity(self):
        need(self.identity is not None and kvm_device_identity()==self.identity,
             "kvm_device_changed")
    def _state(self,current):
        if current==self.before: return "B"
        if current==self.granted: return "G"
        try: headers,entries=parse_kvm_acl_semantics(current)
        except Refuse: return "X"
        if (headers==self.granted_headers and
            entries==self.revoked_entries):
            return "R"
        return "X"
    def _public_state(self,current):
        state=self._state(current)
        if state=="B": return state,"original","exact"
        if state=="G": return state,"granted","exact"
        if state=="R": return state,"unexpected","own_grant_removed"
        return (state,"unexpected",
                classify_kvm_acl_difference(
                    current,self.before,self.granted,self.own_key))
    def _record(self,stage,locale,current):
        state,category,difference=self._public_state(current)
        record_kvm_acl_transition(stage,locale,category,difference)
        return state
    def _verified_acl_read(self):
        self._require_identity()
        current=self._read_acl()
        self._require_identity()
        return current
    def _apply_grant(self,stage,locale=None):
        need(not self.mutation_uncertain,"kvm_acl_mutation_uncertain")
        self._require_identity()
        self.mutation_uncertain=True
        try:
            run(["sudo","-n","setfacl","--no-mask","-m",
                 "u:"+str(self.uid)+":rw-,m::"+self.grant_mask,
                 "--","/dev/kvm"],self.root,self.e,10)
        except BaseException:
            raise
        try:
            self._require_identity()
            after=self._read_acl()
            self._require_identity()
        except BaseException:
            raise
        headers,entries=parse_kvm_acl_semantics(after)
        need(headers==self.before_headers and entries==self.granted_entries,
             "kvm_acl_grant_changed")
        if self.granted is None:
            self.granted=after; self.granted_headers=headers
        else:
            need(after==self.granted,"kvm_acl_grant_changed")
        self.mutation_uncertain=False
        state=self._record(stage,locale,after)
        need(state=="G","kvm_acl_grant_changed")
        need(kvm_device_access_ready(),"kvm_acl_denied")
    def open(self):
        need(not self.changed and not self.close_attempted,
             "kvm_acl_scope_reopened")
        self.identity=kvm_device_identity()
        self.before=self._read_acl()
        self._require_identity()
        self.uid=os.getuid()
        (self.before_headers,self.before_entries,self.granted_entries,
         self.revoked_entries,self.baseline_mask,self.grant_mask,
         self.own_key,self.baseline_has_mask)=derive_kvm_acl_grant(
             self.before,self.uid)
        need(not kvm_device_access_ready(),"kvm_acl_baseline_accessible")
        self._record("open_original",None,self.before)
        self.changed=True
        self._apply_grant("open_granted")
    def ensure_granted(self,locale):
        need(self.changed and self.before is not None and self.granted is not None,
             "kvm_acl_scope_inactive")
        need(locale in ACCEPTANCE_LOCALE_ORDER and
             locale not in self.completed_locales,
             "kvm_acl_transition_invalid")
        current=self._verified_acl_read()
        state=self._record("pre_locale",locale,current)
        if not self.completed_locales:
            need(state=="G","kvm_acl_drift")
            need(kvm_device_access_ready(),"kvm_acl_denied")
            return False
        need(state=="B","kvm_acl_drift")
        self._apply_grant("regrant",locale)
        return True
    def observe_phase(self,locale,phase):
        need(self.changed and self.before is not None and self.granted is not None,
             "kvm_acl_scope_inactive")
        try: current=self._verified_acl_read()
        except BaseException as error:
            category=("device_changed" if isinstance(error,Refuse) and
                      str(error)=="kvm_device_changed" else "acl_read_failed")
            record_kvm_acl_phase_observation(
                locale,phase,category,"unclassified")
            raise
        state,category,difference=self._public_state(current)
        record_kvm_acl_phase_observation(
            locale,phase,category,difference)
        if phase=="before_launch":
            need(state=="G" and kvm_device_access_ready(),"kvm_acl_drift")
            return
        if phase=="after_boot_device_admission":
            need(state in ("B","G","R"),"kvm_acl_drift")
            self.boot_admitted_locales.add(locale)
            return
        need(locale in self.boot_admitted_locales and
             state in ("B","G","R"),"kvm_acl_drift")
    def _reconcile_to_baseline(self,current,close_context):
        state=self._state(current)
        need(state in ("G","R"),"kvm_acl_drift")
        need(not self.mutation_uncertain,"kvm_acl_mutation_uncertain")
        args=["sudo","-n","setfacl","--no-mask"]
        if not self.baseline_has_mask:
            remove=("u:"+str(self.uid)+",m" if state=="G" else "m")
            args.extend(["-x",remove])
        else:
            if state=="G": args.extend(["-x","u:"+str(self.uid)])
            args.extend(["-m","m::"+self.baseline_mask])
        args.extend(["--","/dev/kvm"])
        self._require_identity()
        self.mutation_uncertain=True
        try: run(args,self.root,self.e,10)
        except BaseException:
            if close_context: record_kvm_acl_close_state("reconcile_command_failed")
            raise
        try: self._require_identity()
        except BaseException:
            if close_context: record_kvm_acl_close_state("reconcile_identity_changed")
            raise
        try:
            after=self._read_acl()
            self._require_identity()
        except BaseException as error:
            if close_context:
                state_name=("reconcile_identity_changed"
                            if isinstance(error,Refuse) and
                               str(error)=="kvm_device_changed"
                            else "reconcile_acl_read_failed")
                record_kvm_acl_close_state(state_name)
            raise
        if after!=self.before:
            if close_context: record_kvm_acl_close_state("reconcile_mismatch")
            raise Refuse("kvm_acl_restore_unproven")
        self.mutation_uncertain=False
        return after
    def checkpoint(self,locale):
        need(self.changed and locale in ACCEPTANCE_LOCALE_ORDER and
             locale in self.boot_admitted_locales and
             locale not in self.completed_locales,
             "kvm_acl_scope_inactive")
        current=self._verified_acl_read()
        state=self._record("post_locale",locale,current)
        need(state in ("B","G","R"),"kvm_acl_drift")
        if state in ("G","R"):
            current=self._reconcile_to_baseline(current,False)
        need(current==self.before,"kvm_acl_restore_unproven")
        self.completed_locales.add(locale)
    def _revoke_owned_entry_from_drift(self,current):
        headers,entries=parse_kvm_acl_semantics(current)
        need(entries.get(self.own_key)=="rw-","kvm_acl_drift")
        expected=dict(entries); del expected[self.own_key]
        self._require_identity()
        self.mutation_uncertain=True
        try:
            run(["sudo","-n","setfacl","--no-mask","-x",
                 "u:"+str(self.uid),"--","/dev/kvm"],
                self.root,self.e,10)
        except BaseException:
            record_kvm_acl_close_state("own_revoke_command_failed")
            raise
        try: self._require_identity()
        except BaseException:
            record_kvm_acl_close_state("own_revoke_identity_changed")
            raise
        try:
            after=self._read_acl()
            self._require_identity()
        except BaseException as error:
            state_name=("own_revoke_identity_changed"
                        if isinstance(error,Refuse) and
                           str(error)=="kvm_device_changed"
                        else "own_revoke_acl_read_failed")
            record_kvm_acl_close_state(state_name)
            raise
        try: after_headers,after_entries=parse_kvm_acl_semantics(after)
        except Refuse:
            record_kvm_acl_close_state("own_revoke_mismatch")
            raise
        if after_headers!=headers or after_entries!=expected:
            record_kvm_acl_close_state("own_revoke_mismatch")
            raise Refuse("kvm_acl_owned_revoke_unproven")
        self.mutation_uncertain=False
        self.changed=False
        record_kvm_acl_close_state("own_revoked_acl_unresolved")
        raise Refuse("kvm_acl_drift")
    def close(self):
        if not self.changed: return
        need(not self.close_attempted,"kvm_acl_close_retried")
        self.close_attempted=True
        if self.mutation_uncertain:
            record_kvm_acl_close_state("mutation_uncertain")
            raise Refuse("kvm_acl_mutation_uncertain")
        try: current=self._verified_acl_read()
        except BaseException as error:
            record_kvm_acl_close_state(
                "device_changed" if isinstance(error,Refuse) and
                str(error)=="kvm_device_changed" else "acl_read_failed")
            raise
        state=self._record("close",None,current)
        if state=="B":
            record_kvm_acl_close_state("already_original")
            self.changed=False
            return
        if state in ("G","R"):
            self._reconcile_to_baseline(current,True)
            record_kvm_acl_close_state("restored_original")
            self.changed=False
            return
        try:
            _headers,entries=parse_kvm_acl_semantics(current)
        except Refuse:
            entries={}
        if entries.get(self.own_key)=="rw-":
            self._revoke_owned_entry_from_drift(current)
        record_kvm_acl_close_state("unexpected_acl")
        raise Refuse("kvm_acl_drift")

def kvm_device_admission_state():
    try: info=os.stat("/dev/kvm",follow_symlinks=False)
    except FileNotFoundError: return "missing"
    except OSError: return "uninspectable"
    if not stat.S_ISCHR(info.st_mode): return "wrong_kind"
    try:
        if not os.access("/dev/kvm",os.R_OK|os.W_OK): return "access_denied"
    except OSError: return "uninspectable"
    return "ready"

def record_locale_acceleration_admission(
        locale,locale_order,kvm_state,emulator_check):
    try: locale_order=tuple(locale_order)
    except TypeError: raise Refuse("locale_order_invalid") from None
    need(locale_order in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER) and
         locale in locale_order and kvm_state in LOCALE_ACCELERATION_STATES and
         emulator_check in ("passed","failed","not_run"),
         "locale_acceleration_admission_invalid")
    records=RUN_PROGRESS.get("localeAccelerationChecks")
    if records is None:
        records=[]; RUN_PROGRESS["localeAccelerationChecks"]=records
    need(type(records) is list and len(records)<len(locale_order) and
         locale==locale_order[len(records)],
         "locale_acceleration_admission_order")
    record={"locale":locale,"kvmState":kvm_state,
            "emulatorCheck":emulator_check,"rawDetailIncluded":False}
    records.append(record)
    return record

def check_locale_acceleration_admission(
        emulator,root,e,deadline,locale,locale_order):
    state=kvm_device_admission_state()
    if state!="ready":
        record_locale_acceleration_admission(
            locale,locale_order,state,"not_run")
        raise Refuse("locale_kvm_admission_failed")
    try:
        run([str(emulator),"-accel-check"],root,e,bounded_time(deadline,15),True,
            operation="emulator_acceleration_check")
    except BaseException:
        record_locale_acceleration_admission(
            locale,locale_order,state,"failed")
        raise
    return record_locale_acceleration_admission(
        locale,locale_order,state,"passed")

def run_locale_acceleration_admission_tests():
    saved_state=kvm_device_admission_state
    saved_run=globals()["run"]
    saved_progress=json.loads(json.dumps(RUN_PROGRESS))
    cases=0; calls=[]
    def reset():
        RUN_PROGRESS.clear()
        RUN_PROGRESS.update({"cleanupProven":True,"cleanupFailureStages":[]})
    def passing_run(args,cwd,env,timeout=60,capture=False,*_args,operation=None,**_kwargs):
        need(args==["/emulator","-accel-check"] and cwd==Path("/source") and
             env=={"SAFE":"1"} and 0<timeout<=15 and capture is True and
             operation=="emulator_acceleration_check",
             "offline_locale_acceleration_command_invalid")
        calls.append((tuple(args),operation)); return b"accel-ok"
    try:
        globals()["kvm_device_admission_state"]=lambda:"ready"
        globals()["run"]=passing_run
        for order in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER):
            reset(); calls.clear()
            for locale in order:
                check_locale_acceleration_admission(
                    Path("/emulator"),Path("/source"),{"SAFE":"1"},
                    time.monotonic()+30,locale,order)
            need([record["locale"] for record in
                  RUN_PROGRESS["localeAccelerationChecks"]]==list(order) and
                 all(record=={
                   "locale":locale,"kvmState":"ready","emulatorCheck":"passed",
                   "rawDetailIncluded":False}
                   for record,locale in zip(
                     RUN_PROGRESS["localeAccelerationChecks"],order)) and
                 len(calls)==2,
                 "offline_locale_acceleration_sequence_invalid")
            cases+=1

        for state in ("missing","wrong_kind","access_denied","uninspectable"):
            reset(); calls.clear()
            globals()["kvm_device_admission_state"]=lambda value=state:value
            try:
                check_locale_acceleration_admission(
                    Path("/emulator"),Path("/source"),{"SAFE":"1"},
                    time.monotonic()+30,"en",ACCEPTANCE_LOCALE_ORDER)
            except Refuse as error:
                need(str(error)=="locale_kvm_admission_failed" and not calls and
                     RUN_PROGRESS["localeAccelerationChecks"]==[{
                       "locale":"en","kvmState":state,"emulatorCheck":"not_run",
                       "rawDetailIncluded":False}],
                     "offline_locale_acceleration_kvm_refusal_invalid")
            else: raise Refuse("offline_locale_acceleration_kvm_refusal_expected")
            cases+=1

        reset(); calls.clear()
        globals()["kvm_device_admission_state"]=lambda:"ready"
        def failing_run(*_args,**_kwargs):
            raise child_failed_refusal("emulator_acceleration_check",1)
        globals()["run"]=failing_run
        try:
            check_locale_acceleration_admission(
                Path("/emulator"),Path("/source"),{"SAFE":"1"},
                time.monotonic()+30,"en",ACCEPTANCE_LOCALE_ORDER)
        except Refuse as error:
            need(str(error)=="child_failed" and
                 RUN_PROGRESS["localeAccelerationChecks"]==[{
                   "locale":"en","kvmState":"ready","emulatorCheck":"failed",
                   "rawDetailIncluded":False}],
                 "offline_locale_acceleration_emulator_refusal_invalid")
        else: raise Refuse("offline_locale_acceleration_emulator_refusal_expected")
        cases+=1

        reset(); globals()["run"]=passing_run
        try:
            check_locale_acceleration_admission(
                Path("/emulator"),Path("/source"),{"SAFE":"1"},
                time.monotonic()+30,"my",ACCEPTANCE_LOCALE_ORDER)
        except Refuse as error:
            need(str(error)=="locale_acceleration_admission_order",
                 "offline_locale_acceleration_order_wrong_reason")
        else: raise Refuse("offline_locale_acceleration_order_expected_refusal")
        cases+=1

        source=Path(__file__).read_text("utf-8")
        locale_source=source[source.rindex("def run_locale("):
                             source.rindex("def bounded_time(")]
        need(locale_source.index("kvm.ensure_granted(locale)")<
             locale_source.index("check_locale_acceleration_admission(")<
             locale_source.index("proc=subprocess.Popen"),
             "offline_locale_acceleration_lifecycle_invalid")
        cases+=1
        return cases
    finally:
        globals()["kvm_device_admission_state"]=saved_state
        globals()["run"]=saved_run
        RUN_PROGRESS.clear(); RUN_PROGRESS.update(saved_progress)

def run_scoped_kvm_lifecycle_tests():
    saved_run=globals()["run"]
    saved_identity=globals()["kvm_device_identity"]
    saved_access=globals()["kvm_device_access_ready"]
    saved_getuid=os.getuid
    saved_progress=json.loads(json.dumps(RUN_PROGRESS))
    fixture_uid="1001"; foreign_uid="1002"
    own_line=b"user:"+fixture_uid.encode("ascii")+b":rw-"
    original=(17,23,10,0,108,stat.S_IFCHR)
    before=(b"# file: /dev/kvm\n# owner: 0\n# group: 108\n"
            b"user::rw-\ngroup::r--\nother::---\n")
    granted=(b"# file: /dev/kvm\n# owner: 0\n# group: 108\n"
             b"user::rw-\n"+own_line+b"\n"
             b"group::r--\nmask::rw-\nother::---\n")
    revoked=granted.replace(own_line+b"\n",b"")
    cases=0; state={}; commands=[]
    def reset(acl=before):
        state.clear(); state.update({
            "identity":original,"acl":acl,"access":False,
            "grant_mode":"ok","mutation_mode":"ok",
            "read_mode":"ok","post_mutation_read_fail":False,
            "mutation_done":False,"change_identity_after_read":False,
            "reconcile_target":before,
        })
        commands.clear()
        for key in ("kvmAclCloseState","kvmAclTransitions",
                    "kvmAclPhaseObservations","ownedChildCleanupUncertain",
                    "cleanupFailureStages","cleanupProven"):
            RUN_PROGRESS.pop(key,None)
    def fake_run(args,cwd,env,timeout=60,capture=False,*_args,**_kwargs):
        need(cwd==Path("/source") and env=={"SAFE":"1"} and timeout==10,
             "offline_kvm_command_context_invalid")
        if args==["getfacl","-n","-p","--","/dev/kvm"]:
            need(capture is True,"offline_kvm_getfacl_capture_invalid")
            commands.append(("read",tuple(args)))
            if state["read_mode"]=="fail" or (
                state["mutation_done"] and state["post_mutation_read_fail"]
            ):
                state["post_mutation_read_fail"]=False
                raise Refuse("offline_kvm_getfacl_failed")
            value=state["acl"]
            if state["change_identity_after_read"]:
                state["identity"]=(17,24,10,0,108,stat.S_IFCHR)
                state["change_identity_after_read"]=False
            return value
        need(capture is False and args[:4]==
             ["sudo","-n","setfacl","--no-mask"],
             "offline_kvm_command_invalid")
        if "-m" in args and any(
            isinstance(item,str) and item.startswith("u:"+fixture_uid+":rw-")
            for item in args
        ):
            commands.append(("grant",tuple(args)))
            mode=state["grant_mode"]
            if mode=="fail": raise Refuse("offline_kvm_grant_failed")
            if mode=="ok":
                state["acl"]=granted; state["access"]=True
            elif mode=="no_access":
                state["acl"]=granted; state["access"]=False
            elif mode=="broad":
                state["acl"]=granted.replace(
                    b"group::r--\n",
                    b"group::r--\nuser:"+foreign_uid.encode("ascii")+b":rw-\n")
                state["access"]=True
            elif mode=="identity":
                state["acl"]=granted; state["access"]=True
                state["identity"]=(17,24,10,0,108,stat.S_IFCHR)
            elif mode!="unchanged":
                raise Refuse("offline_kvm_fixture_invalid")
            return b""
        commands.append(("mutate",tuple(args)))
        mode=state["mutation_mode"]
        state["mutation_done"]=True
        if mode=="fail": raise Refuse("offline_kvm_mutation_failed")
        if mode=="identity":
            state["identity"]=(17,24,10,0,108,stat.S_IFCHR)
            return b""
        if mode=="unchanged": return b""
        if args==["sudo","-n","setfacl","--no-mask","-x",
                  "u:"+fixture_uid,"--","/dev/kvm"]:
            state["acl"]=state["acl"].replace(own_line+b"\n",b"")
        else:
            state["acl"]=state["reconcile_target"]
        state["access"]=False
        return b""
    def new_scope():
        scope=ScopedKvm(Path("/source"),Path("/task"),{"SAFE":"1"})
        scope.open()
        return scope
    def observe_remaining(scope,locale):
        for phase in ("after_flutter","before_owned_teardown",
                      "after_owned_teardown"):
            scope.observe_phase(locale,phase)
    try:
        globals()["run"]=fake_run
        globals()["kvm_device_identity"]=lambda:state["identity"]
        globals()["kvm_device_access_ready"]=lambda:state["access"]
        os.getuid=lambda:1001

        for order in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER):
            reset(); scope=new_scope()
            first,second=order
            need(scope.ensure_granted(first) is False,
                 "offline_kvm_first_grant_result_invalid")
            scope.observe_phase(first,"before_launch")
            state["acl"]=revoked; state["access"]=False
            scope.observe_phase(first,"after_boot_device_admission")
            observe_remaining(scope,first); scope.checkpoint(first)
            need(state["acl"]==before and
                 scope.ensure_granted(second) is True,
                 "offline_kvm_second_grant_result_invalid")
            scope.observe_phase(second,"before_launch")
            scope.observe_phase(second,"after_boot_device_admission")
            observe_remaining(scope,second); scope.checkpoint(second)
            scope.close()
            need(state["acl"]==before and not state["access"] and
                 RUN_PROGRESS.get("kvmAclCloseState")=="already_original" and
                 validate_kvm_acl_phase_observations(first,True)==KVM_ACL_PHASES and
                 validate_kvm_acl_phase_observations(second,True)==KVM_ACL_PHASES and
                 len([item for item in commands if item[0]=="grant"])==2 and
                 len([item for item in commands if item[0]=="mutate"])==2 and
                 all("--restore" not in " ".join(item[1]) for item in commands),
                 "offline_kvm_two_locale_lifecycle_invalid")
            cases+=1

        for admitted_state in ("G","B","R"):
            reset(); scope=new_scope(); scope.ensure_granted("en")
            scope.observe_phase("en","before_launch")
            if admitted_state=="B":
                state["acl"]=before; state["access"]=False
            elif admitted_state=="R":
                state["acl"]=revoked; state["access"]=False
            scope.observe_phase("en","after_boot_device_admission")
            observe_remaining(scope,"en"); scope.checkpoint("en"); scope.close()
            need(state["acl"]==before,
                 "offline_kvm_postboot_state_control_invalid")
            cases+=1

        reset(); scope=new_scope()
        state["acl"]=revoked; state["access"]=False
        grant_count=len([item for item in commands if item[0]=="grant"])
        try: scope.ensure_granted("en")
        except Refuse as error:
            need(str(error)=="kvm_acl_drift" and
                 len([item for item in commands if item[0]=="grant"])==grant_count,
                 "offline_kvm_revoked_pre_locale_invalid")
        else: raise Refuse("offline_kvm_revoked_pre_locale_expected_refusal")
        cases+=1

        reset(); scope=new_scope(); scope.ensure_granted("en")
        state["acl"]=revoked; state["access"]=False
        try: scope.observe_phase("en","before_launch")
        except Refuse as error:
            need(str(error)=="kvm_acl_drift",
                 "offline_kvm_revoked_before_launch_invalid")
        else: raise Refuse("offline_kvm_revoked_before_launch_expected_refusal")
        cases+=1

        reset(); scope=new_scope(); scope.ensure_granted("en")
        scope.observe_phase("en","before_launch")
        scope.observe_phase("en","after_boot_device_admission")
        observe_remaining(scope,"en"); scope.checkpoint("en")
        state["acl"]=revoked; state["access"]=False
        grant_count=len([item for item in commands if item[0]=="grant"])
        try: scope.ensure_granted("my")
        except Refuse as error:
            need(str(error)=="kvm_acl_drift" and
                 len([item for item in commands if item[0]=="grant"])==grant_count,
                 "offline_kvm_revoked_second_locale_invalid")
        else: raise Refuse("offline_kvm_revoked_second_locale_expected_refusal")
        cases+=1

        reset(); scope=new_scope()
        try: scope.checkpoint("en")
        except Refuse as error:
            need(str(error)=="kvm_acl_scope_inactive",
                 "offline_kvm_checkpoint_before_admission_invalid")
        else: raise Refuse("offline_kvm_checkpoint_before_admission_expected_refusal")
        cases+=1

        reset(); scope=new_scope(); scope.ensure_granted("en")
        scope.observe_phase("en","before_launch")
        state["acl"]=granted.replace(
            b"group::r--\n",
            b"group::r--\nuser:"+foreign_uid.encode("ascii")+b":r--\n")
        try: scope.observe_phase("en","after_boot_device_admission")
        except Refuse as error:
            need(str(error)=="kvm_acl_drift" and
                 RUN_PROGRESS["kvmAclPhaseObservations"][-1]["category"]==
                    "unexpected",
                 "offline_kvm_foreign_phase_invalid")
        else: raise Refuse("offline_kvm_foreign_phase_expected_refusal")
        cases+=1

        broaden=(b"# file: /dev/kvm\n# owner: 0\n# group: 108\n"
                 b"user::rw-\nuser:"+foreign_uid.encode("ascii")+b":rw-\n"
                 b"group::r--\nmask::r--\nother::---\n")
        try: derive_kvm_acl_grant(broaden,1001)
        except Refuse as error:
            need(str(error)=="kvm_acl_grant_would_broaden",
                 "offline_kvm_mask_broadening_reason_invalid")
        else: raise Refuse("offline_kvm_mask_broadening_expected_refusal")
        cases+=1

        existing=before.replace(b"group::r--\n",own_line+b"\ngroup::r--\n")
        try: derive_kvm_acl_grant(existing,1001)
        except Refuse as error:
            need(str(error)=="kvm_acl_preexisting_runner_entry",
                 "offline_kvm_existing_entry_reason_invalid")
        else: raise Refuse("offline_kvm_existing_entry_expected_refusal")
        cases+=1

        try: derive_kvm_acl_grant(before,0)
        except Refuse as error:
            need(str(error)=="kvm_acl_runner_identity_invalid",
                 "offline_kvm_root_identity_reason_invalid")
        else: raise Refuse("offline_kvm_root_identity_expected_refusal")
        cases+=1

        headers,entries,target,revoked_entries,base_mask,grant_mask,own_key,has_mask=(
            derive_kvm_acl_grant(before,1001))
        need(headers["file"]=="/dev/kvm" and base_mask=="r--" and
             grant_mask=="rw-" and target[own_key]=="rw-" and
             own_key not in revoked_entries and not has_mask,
             "offline_kvm_grant_derivation_invalid")
        cases+=1

        before_masked=before.replace(
            b"group::r--\n",b"group::r--\nmask::r--\n")
        masked_values=derive_kvm_acl_grant(before_masked,1001)
        need(masked_values[4]=="r--" and masked_values[5]=="rw-" and
             masked_values[7] is True,
             "offline_kvm_existing_mask_derivation_invalid")
        cases+=1
        for current in ("G","R"):
            reset(); state["reconcile_target"]=before_masked
            state["acl"]=granted if current=="G" else revoked
            scope=ScopedKvm(Path("/source"),Path("/task"),{"SAFE":"1"})
            scope.identity=original; scope.before=before_masked
            scope.uid=1001
            (scope.before_headers,scope.before_entries,scope.granted_entries,
             scope.revoked_entries,scope.baseline_mask,scope.grant_mask,
             scope.own_key,scope.baseline_has_mask)=masked_values
            scope.granted=granted; scope.granted_headers=scope.before_headers
            scope.changed=True
            scope._reconcile_to_baseline(state["acl"],False)
            mutation=[item[1] for item in commands if item[0]=="mutate"][-1]
            need(state["acl"]==before_masked and "-m" in mutation and
                 "m::r--" in mutation and
                 not ("-x" in mutation and "m" in mutation),
                 "offline_kvm_existing_mask_reconcile_invalid")
            cases+=1

        reset(); state["access"]=True
        scope=ScopedKvm(Path("/source"),Path("/task"),{"SAFE":"1"})
        try: scope.open()
        except Refuse as error:
            need(str(error)=="kvm_acl_baseline_accessible" and
                 not any(item[0]=="grant" for item in commands),
                 "offline_kvm_baseline_accessible_invalid")
        else: raise Refuse("offline_kvm_baseline_accessible_expected_refusal")
        cases+=1

        for mode,reason,uncertain in (
            ("unchanged","kvm_acl_grant_changed",True),
            ("broad","kvm_acl_grant_changed",True),
            ("no_access","kvm_acl_denied",False),
            ("identity","kvm_device_changed",True),
            ("fail","offline_kvm_grant_failed",True),
        ):
            reset(); state["grant_mode"]=mode
            scope=ScopedKvm(Path("/source"),Path("/task"),{"SAFE":"1"})
            try: scope.open()
            except Refuse as error:
                need(str(error)==reason and
                     scope.mutation_uncertain is uncertain,
                     "offline_kvm_grant_failure_invalid")
            else: raise Refuse("offline_kvm_grant_failure_expected_refusal")
            if uncertain:
                try: scope.close()
                except Refuse as error:
                    need(str(error)=="kvm_acl_mutation_uncertain" and
                         RUN_PROGRESS.get("kvmAclCloseState")==
                            "mutation_uncertain",
                         "offline_kvm_uncertain_close_invalid")
                else:
                    raise Refuse(
                        "offline_kvm_uncertain_close_expected_refusal")
            else:
                scope.close()
                need(RUN_PROGRESS.get("kvmAclCloseState")==
                         "restored_original",
                     "offline_kvm_denied_cleanup_invalid")
            cases+=1

        for current in ("G","R","B"):
            reset(); scope=new_scope(); scope.ensure_granted("en")
            scope.observe_phase("en","before_launch")
            if current=="R":
                state["acl"]=revoked; state["access"]=False
            elif current=="B":
                state["acl"]=before; state["access"]=False
            scope.observe_phase("en","after_boot_device_admission")
            observe_remaining(scope,"en"); scope.checkpoint("en")
            need(state["acl"]==before and "en" in scope.completed_locales,
                 "offline_kvm_checkpoint_reconcile_invalid")
            scope.close(); cases+=1

        for mode,reason in (
            ("fail","offline_kvm_mutation_failed"),
            ("identity","kvm_device_changed"),
            ("unchanged","kvm_acl_restore_unproven"),
        ):
            reset(); scope=new_scope(); scope.ensure_granted("en")
            scope.observe_phase("en","before_launch")
            scope.observe_phase("en","after_boot_device_admission")
            observe_remaining(scope,"en"); state["mutation_mode"]=mode
            try: scope.checkpoint("en")
            except Refuse as error:
                need(str(error)==reason and scope.mutation_uncertain,
                     "offline_kvm_checkpoint_failure_invalid")
            else: raise Refuse("offline_kvm_checkpoint_failure_expected_refusal")
            cases+=1

        reset(); scope=new_scope(); scope.ensure_granted("en")
        scope.observe_phase("en","before_launch")
        scope.observe_phase("en","after_boot_device_admission")
        observe_remaining(scope,"en")
        state["post_mutation_read_fail"]=True
        try: scope.checkpoint("en")
        except Refuse as error:
            need(str(error)=="offline_kvm_getfacl_failed" and
                 scope.mutation_uncertain,
                 "offline_kvm_checkpoint_read_failure_invalid")
        else: raise Refuse("offline_kvm_checkpoint_read_expected_refusal")
        cases+=1

        for current,expected_close in (
            ("G","restored_original"),("R","restored_original"),
            ("B","already_original"),
        ):
            reset(); scope=new_scope()
            if current=="R":
                state["acl"]=revoked; state["access"]=False
            elif current=="B":
                state["acl"]=before; state["access"]=False
            scope.close()
            need(state["acl"]==before and
                 RUN_PROGRESS.get("kvmAclCloseState")==expected_close,
                 "offline_kvm_close_control_invalid")
            cases+=1

        reset(); scope=new_scope(); state["identity"]=(17,24,10,0,108,stat.S_IFCHR)
        try: scope.close()
        except Refuse as error:
            need(str(error)=="kvm_device_changed" and
                 RUN_PROGRESS.get("kvmAclCloseState")=="device_changed",
                 "offline_kvm_close_identity_invalid")
        else: raise Refuse("offline_kvm_close_identity_expected_refusal")
        cases+=1

        reset(); scope=new_scope(); state["read_mode"]="fail"
        try: scope.close()
        except Refuse as error:
            need(str(error)=="offline_kvm_getfacl_failed" and
                 RUN_PROGRESS.get("kvmAclCloseState")=="acl_read_failed",
                 "offline_kvm_close_read_invalid")
        else: raise Refuse("offline_kvm_close_read_expected_refusal")
        cases+=1

        for mode,reason,close_state in (
            ("fail","offline_kvm_mutation_failed","reconcile_command_failed"),
            ("identity","kvm_device_changed","reconcile_identity_changed"),
            ("unchanged","kvm_acl_restore_unproven","reconcile_mismatch"),
        ):
            reset(); scope=new_scope(); state["mutation_mode"]=mode
            try: scope.close()
            except Refuse as error:
                need(str(error)==reason and
                     RUN_PROGRESS.get("kvmAclCloseState")==close_state,
                     "offline_kvm_close_reconcile_failure_invalid")
            else: raise Refuse("offline_kvm_close_reconcile_expected_refusal")
            cases+=1

        reset(); scope=new_scope(); state["post_mutation_read_fail"]=True
        try: scope.close()
        except Refuse as error:
            need(str(error)=="offline_kvm_getfacl_failed" and
                 RUN_PROGRESS.get("kvmAclCloseState")==
                    "reconcile_acl_read_failed",
                 "offline_kvm_close_reconcile_read_invalid")
        else: raise Refuse("offline_kvm_close_reconcile_read_expected_refusal")
        cases+=1

        foreign=(granted.replace(
            b"group::r--\n",
            b"group::r--\nuser:"+foreign_uid.encode("ascii")+b":r--\n"))
        reset(); scope=new_scope()
        state["acl"]=foreign; state["access"]=True
        try: scope.close()
        except Refuse as error:
            need(str(error)=="kvm_acl_drift" and
                 RUN_PROGRESS.get("kvmAclCloseState")==
                    "own_revoked_acl_unresolved" and
                 own_line not in state["acl"] and
                 b"user:"+foreign_uid.encode("ascii")+b":r--" in state["acl"],
                 "offline_kvm_foreign_owned_revoke_invalid")
        else: raise Refuse("offline_kvm_foreign_owned_revoke_expected_refusal")
        cases+=1

        foreign_without=foreign.replace(own_line+b"\n",b"")
        reset(); scope=new_scope(); state["acl"]=foreign_without
        mutation_count=len([item for item in commands if item[0]=="mutate"])
        try: scope.close()
        except Refuse as error:
            need(str(error)=="kvm_acl_drift" and
                 RUN_PROGRESS.get("kvmAclCloseState")=="unexpected_acl" and
                 len([item for item in commands if item[0]=="mutate"])==
                    mutation_count,
                 "offline_kvm_foreign_without_owned_invalid")
        else: raise Refuse("offline_kvm_foreign_without_owned_expected_refusal")
        cases+=1

        wrong_owned=foreign.replace(own_line,own_line.replace(b"rw-",b"r--"))
        reset(); scope=new_scope(); state["acl"]=wrong_owned
        try: scope.close()
        except Refuse as error:
            need(str(error)=="kvm_acl_drift" and
                 RUN_PROGRESS.get("kvmAclCloseState")=="unexpected_acl",
                 "offline_kvm_wrong_owned_entry_invalid")
        else: raise Refuse("offline_kvm_wrong_owned_entry_expected_refusal")
        cases+=1

        for mode,reason,close_state in (
            ("fail","offline_kvm_mutation_failed","own_revoke_command_failed"),
            ("identity","kvm_device_changed","own_revoke_identity_changed"),
            ("unchanged","kvm_acl_owned_revoke_unproven",
             "own_revoke_mismatch"),
        ):
            reset(); scope=new_scope(); state["acl"]=foreign
            state["mutation_mode"]=mode
            try: scope.close()
            except Refuse as error:
                need(str(error)==reason and
                     RUN_PROGRESS.get("kvmAclCloseState")==close_state,
                     "offline_kvm_owned_revoke_failure_invalid")
            else: raise Refuse("offline_kvm_owned_revoke_failure_expected_refusal")
            cases+=1

        reset(); scope=new_scope(); state["acl"]=foreign
        state["post_mutation_read_fail"]=True
        try: scope.close()
        except Refuse as error:
            need(str(error)=="offline_kvm_getfacl_failed" and
                 RUN_PROGRESS.get("kvmAclCloseState")==
                    "own_revoke_acl_read_failed",
                 "offline_kvm_owned_revoke_read_invalid")
        else: raise Refuse("offline_kvm_owned_revoke_read_expected_refusal")
        cases+=1

        reset()
        reordered=(b"# group: 108\n# file: /dev/kvm\n# owner: 0\n"
                   b"other::---\nmask::rw-\ngroup::r--\n"+own_line+
                   b"\nuser::rw-\n")
        need(classify_kvm_acl_difference(
                 reordered,before,granted,("user",fixture_uid))==
                 "format_only_granted" and
             classify_kvm_acl_difference(
                 revoked,before,granted,("user",fixture_uid))==
                 "own_grant_removed" and
             classify_kvm_acl_difference(
                 granted.replace(b"mask::rw-",b"mask::r--"),
                 before,granted,("user",fixture_uid))=="mask_changed",
             "offline_kvm_classifier_controls_invalid")
        cases+=3

        RUN_PROGRESS["cleanupProven"]=False
        RUN_PROGRESS["cleanupFailureStages"]=["kvm_acl_close"]
        need(owned_task_directory_cleanup_allowed(),
             "offline_kvm_acl_failure_blocked_task_cleanup")
        cases+=1
        RUN_PROGRESS["ownedChildCleanupUncertain"]=True
        need(not owned_task_directory_cleanup_allowed(),
             "offline_kvm_child_uncertainty_allowed_task_cleanup")
        cases+=1

        encoded=json.dumps(RUN_PROGRESS,sort_keys=True,separators=(",",":"))
        need("# file:" not in encoded and "/dev/kvm" not in encoded and
             "user:" not in encoded and fixture_uid not in encoded and
             foreign_uid not in encoded and "--no-mask" not in encoded,
             "offline_kvm_private_detail_leaked")
        cases+=1
        return cases
    finally:
        globals()["run"]=saved_run
        globals()["kvm_device_identity"]=saved_identity
        globals()["kvm_device_access_ready"]=saved_access
        os.getuid=saved_getuid
        RUN_PROGRESS.clear(); RUN_PROGRESS.update(saved_progress)

def parse_tablet_profile_listing(raw):
    need(type(raw) is bytes and 0<len(raw)<=1024*1024,"tablet_profile_listing_invalid")
    try: text=raw.decode("utf-8","strict")
    except UnicodeError: raise Refuse("tablet_profile_listing_invalid") from None
    blocks=re.split(r"(?m)^-{3,}\s*$",text)
    matches=[block for block in blocks if
       re.search(r'(?m)^\s*id:\s*[^\r\n]*"medium_tablet"\s*$',block) and
       re.search(r"(?m)^\s*Name:\s*Medium Tablet\s*$",block) and
       re.search(r"(?m)^\s*OEM\s*:\s*Generic\s*$",block)]
    need(len(matches)==1,"tablet_profile_unavailable")
    return {"profileId":TABLET_DEVICE_ID,"name":TABLET_DEVICE_NAME,
            "oem":TABLET_DEVICE_OEM}
def verify_tablet_profile(manager,root,e,deadline):
    raw=run([str(manager),"list","device"],root,e,
            bounded_time(deadline,15),True,operation="avdmanager_list_devices")
    return parse_tablet_profile_listing(raw)

ADB_DEVICE_LIST_LIMIT=64*1024
ADB_DEVICE_READY_SECONDS=90
ADB_DEVICE_POLL_SECONDS=1
def parse_expected_adb_device_state(raw,serial):
    need(type(raw) is bytes and 0<len(raw)<=ADB_DEVICE_LIST_LIMIT and
         serial=="emulator-5554","adb_device_listing_invalid")
    try: lines=raw.decode("ascii","strict").splitlines()
    except UnicodeError: raise Refuse("adb_device_listing_invalid") from None
    need(lines and lines[0]=="List of devices attached",
         "adb_device_listing_invalid")
    records=[]
    for line in lines[1:]:
        if line=="": continue
        match=re.fullmatch(r"([^\s]+)\s+(device|offline)",line)
        need(match is not None,"adb_device_listing_invalid")
        records.append((match.group(1),match.group(2)))
    need(len(records)<=1 and all(name==serial for name,_state in records),
         "adb_device_listing_invalid")
    return "absent" if not records else records[0][1]

def wait_for_owned_emulator_device(proc,adb,serial,root,e,deadline):
    need(callable(getattr(proc,"poll",None)) and isinstance(adb,Path) and
         isinstance(root,Path) and type(e) is dict and serial=="emulator-5554" and
         type(deadline) in (int,float) and math.isfinite(deadline),
         "emulator_readiness_context_invalid")
    started=time.monotonic()
    need(deadline>started,"job_budget")
    ready_deadline=min(deadline,started+ADB_DEVICE_READY_SECONDS)
    while True:
        exit_code=proc.poll()
        if exit_code is not None:
            raise emulator_process_refusal(exit_code)
        remaining=ready_deadline-time.monotonic()
        if remaining<=0:
            raise child_timeout_refusal("adb_wait_for_device")
        raw=run([str(adb),"devices"],root,e,min(5,remaining),True,
                operation="adb_devices")
        device_state=parse_expected_adb_device_state(raw,serial)
        exit_code=proc.poll()
        if exit_code is not None:
            raise emulator_process_refusal(exit_code)
        if device_state=="device": return
        remaining=ready_deadline-time.monotonic()
        if remaining<=0:
            raise child_timeout_refusal("adb_wait_for_device")
        time.sleep(min(ADB_DEVICE_POLL_SECONDS,remaining))

def parse_tablet_display(size_raw,density_raw,font_scale_raw):
    try:
        size_text=size_raw.decode("ascii","strict").strip()
        density_text=density_raw.decode("ascii","strict").strip()
        font_text=font_scale_raw.decode("ascii","strict").strip()
    except (AttributeError,UnicodeError):
        raise Refuse("tablet_display_invalid") from None
    size=re.fullmatch(r"Physical size: ([1-9][0-9]{2,4})x([1-9][0-9]{2,4})",size_text)
    density=re.fullmatch(r"Physical density: ([1-9][0-9]{2,3})",density_text)
    try: scale=float(font_text)
    except ValueError: raise Refuse("tablet_display_invalid") from None
    need(size is not None and density is not None and math.isfinite(scale) and
         math.isclose(scale,1.3,rel_tol=0,abs_tol=0.001),"tablet_display_invalid")
    return {"physicalWidth":int(size.group(1)),"physicalHeight":int(size.group(2)),
            "densityDpi":int(density.group(1)),"fontScale":scale}
def read_tablet_display(adb,serial,root,e,deadline):
    size=run([str(adb),"-s",serial,"shell","wm","size"],root,e,
             bounded_time(deadline,10),True,operation="adb_read_display_size")
    density=run([str(adb),"-s",serial,"shell","wm","density"],root,e,
                bounded_time(deadline,10),True,operation="adb_read_display_density")
    scale=run([str(adb),"-s",serial,"shell","settings","get","system","font_scale"],
              root,e,bounded_time(deadline,10),True,operation="adb_read_font_scale")
    return parse_tablet_display(size,density,scale)

def parse_tablet_rotation_policy(ignore_raw,fixed_raw):
    need(type(ignore_raw) is bytes and type(fixed_raw) is bytes and
         0<len(ignore_raw)<=256 and 0<len(fixed_raw)<=256,
         "tablet_rotation_policy_invalid")
    try:
        ignore_text=ignore_raw.decode("ascii","strict").strip()
        fixed_text=fixed_raw.decode("ascii","strict").strip()
    except UnicodeError: raise Refuse("tablet_rotation_policy_invalid") from None
    match=re.fullmatch(r"ignoreOrientationRequest (true|false) for displayId=0",ignore_text)
    need(match is not None and fixed_text in
         ("default","enabled","disabled","enabled_if_no_auto_rotation"),
         "tablet_rotation_policy_invalid")
    return {"displayId":0,"ignoreOrientationRequests":match.group(1)=="true",
            "fixedToUserRotation":fixed_text}

def configure_tablet_rotation(adb,serial,root,e,deadline):
    # A disposable, already-verified emulator only; never a physical device.
    need(serial=="emulator-5554","tablet_rotation_device_invalid")
    def read_policy():
        ignore=run([str(adb),"-s",serial,"shell","wm","get-ignore-orientation-request"],
                   root,e,bounded_time(deadline,10),True,
                   operation="adb_read_ignore_orientation")
        fixed=run([str(adb),"-s",serial,"shell","wm","fixed-to-user-rotation"],
                  root,e,bounded_time(deadline,10),True,
                  operation="adb_read_fixed_rotation")
        return parse_tablet_rotation_policy(ignore,fixed)
    before=read_policy()
    RUN_PROGRESS["tabletRotationPolicy"]={"before":before,"after":None}
    # Ignore app orientation requests so the two verified user rotations control
    # the disposable display; the test still measures both real view geometries.
    run([str(adb),"-s",serial,"shell","wm","set-ignore-orientation-request","true"],
        root,e,bounded_time(deadline,10),operation="adb_allow_orientation_requests")
    run([str(adb),"-s",serial,"shell","wm","fixed-to-user-rotation","disabled"],
        root,e,bounded_time(deadline,10),operation="adb_unfix_user_rotation")
    after=read_policy()
    RUN_PROGRESS["tabletRotationPolicy"]["after"]=after
    need(after["ignoreOrientationRequests"] is True and
         after["fixedToUserRotation"]=="disabled","tablet_rotation_policy_not_rotatable")
    return {"before":before,"after":after}

def parse_shop_package_pid(raw):
    need(type(raw) is bytes and len(raw)<=128,"restart_pid_output_invalid")
    try: value=raw.decode("ascii","strict").strip()
    except UnicodeError: raise Refuse("restart_pid_output_invalid") from None
    if not value: return None
    need(re.fullmatch(r"[1-9][0-9]{0,9}",value) is not None,
         "restart_pid_output_invalid")
    return int(value)

def parse_shop_package_path(raw):
    need(type(raw) is bytes and 1<=len(raw)<=4096,
         "restart_package_path_invalid")
    try: value=raw.decode("ascii","strict").strip()
    except UnicodeError: raise Refuse("restart_package_path_invalid") from None
    need(re.fullmatch(r"package:/data/app/[A-Za-z0-9._=+~/-]+/base\.apk",value)
         is not None,"restart_package_path_invalid")
    return value

def parse_shop_apk_size(raw):
    need(type(raw) is bytes and 1<=len(raw)<=32,
         "installed_apk_size_invalid")
    try: value=raw.decode("ascii","strict").strip()
    except UnicodeError: raise Refuse("installed_apk_size_invalid") from None
    need(re.fullmatch(r"[1-9][0-9]{0,11}",value) is not None,
         "installed_apk_size_invalid")
    return int(value)

def apk_file_identity(path):
    need(isinstance(path,Path) and path.is_absolute() and path.is_file() and
         not path.is_symlink(),"apk_file_invalid")
    info=os.stat(path,follow_symlinks=False)
    need(stat.S_ISREG(info.st_mode) and 1<=info.st_size<=512*1024*1024,
         "apk_file_invalid")
    return {"bytes":info.st_size,"sha256":file_sha(path)}

def verify_installed_shop_apk(adb,serial,root,e,deadline,task,local_apk,
                              package_path,locale):
    need(serial=="emulator-5554" and isinstance(task,Path) and
         task.is_absolute() and task.is_dir() and not task.is_symlink() and
         locale in ("en","my"),"installed_apk_context_invalid")
    local=apk_file_identity(local_apk)
    device_path=package_path.removeprefix("package:")
    observed_size=parse_shop_apk_size(run(
        [str(adb),"-s",serial,"shell","stat","-c","%s",device_path],
        root,e,bounded_time(deadline,10),True,
        operation="adb_installed_apk_size"))
    need(observed_size==local["bytes"],"installed_apk_size_mismatch")
    pulled=task/("installed-"+locale+"-base.apk")
    need(not pulled.exists() and not pulled.is_symlink(),
         "installed_apk_pull_target_exists")
    run([str(adb),"-s",serial,"pull",device_path,str(pulled)],
        root,e,bounded_time(deadline,30),operation="adb_pull_installed_apk")
    observed=apk_file_identity(pulled)
    need(observed==local,"installed_apk_identity_mismatch")
    return {"installedApkBytes":local["bytes"],
            "installedApkSha256":local["sha256"]}

def parse_shop_launcher_component(raw):
    need(type(raw) is bytes and 1<=len(raw)<=1024,
         "restart_launcher_component_invalid")
    try: value=raw.decode("ascii","strict").strip()
    except UnicodeError:
        raise Refuse("restart_launcher_component_invalid") from None
    need(value==SHOP_QA_COMPONENT,"restart_launcher_component_invalid")
    return value

def parse_restart_completion(raw,locale,checkpoint_sha256):
    need(type(raw) is bytes and len(raw)<=RESTART_LOGCAT_LIMIT and
         locale in ("en","my") and type(checkpoint_sha256) is str and
         re.fullmatch(r"[0-9a-f]{64}",checkpoint_sha256) is not None,
         "restart_completion_input_invalid")
    found=[]
    for line in raw.splitlines():
        if line.startswith(RESTART_MARKER_PREFIX):
            found.append(line[len(RESTART_MARKER_PREFIX):])
    if not found: return None
    need(len(found)==1,"restart_completion_ambiguous")
    try:
        value=json.loads(found[0].decode("utf-8","strict"),
                         object_pairs_hook=_unique_json_pairs)
    except Refuse: raise
    except Exception: raise Refuse("restart_completion_invalid") from None
    need(type(value) is dict and set(value)==RESTART_MARKER_KEYS and
         value.get("schema")==RESTART_MARKER_SCHEMA and
         value.get("locale")==locale and
         value.get("checkpointSha256")==checkpoint_sha256 and
         value.get("processChanged") is True and
         value.get("saleCount")==1 and type(value.get("saleCount")) is int and
         value.get("receiptCount")==1 and type(value.get("receiptCount")) is int and
         value.get("stockMovementCount")==2 and
         type(value.get("stockMovementCount")) is int and
         value.get("outboxCount")==2 and type(value.get("outboxCount")) is int and
         value.get("stockAfter")==2 and type(value.get("stockAfter")) is int and
         value.get("savedReceiptUiBoundToPersistedSale") is True,
         "restart_completion_invalid")
    return {key:value[key] for key in sorted(RESTART_MARKER_KEYS)}

def restart_stage_diagnostic(raw,previous=None):
    need(type(raw) is bytes and len(raw)<=RESTART_LOGCAT_LIMIT,
         "restart_stage_input_invalid")
    allowed={stage.encode("ascii"):stage for stage in RESTART_STAGES}
    observed=set()
    unexpected=False
    for line in raw.splitlines():
        if not line.startswith(RESTART_STAGE_PREFIX): continue
        stage=allowed.get(line[len(RESTART_STAGE_PREFIX):])
        if stage is None: unexpected=True
        else: observed.add(stage)
    completion_count=sum(
        line.startswith(RESTART_MARKER_PREFIX)
        for line in raw.splitlines())
    if previous is not None:
        need(type(previous) is dict and set(previous)=={
            "observedStages","lastStage","unexpectedStageMarker",
            "completionMarkerCount","logcatBytes",
        } and type(previous["observedStages"]) is list and
             all(stage in RESTART_STAGES for stage in previous["observedStages"]) and
             len(set(previous["observedStages"]))==len(previous["observedStages"]) and
             type(previous["unexpectedStageMarker"]) is bool and
             type(previous["completionMarkerCount"]) is int and
             0<=previous["completionMarkerCount"]<=256 and
             type(previous["logcatBytes"]) is int and
             0<=previous["logcatBytes"]<=RESTART_LOGCAT_LIMIT,
             "restart_stage_previous_invalid")
        observed.update(previous["observedStages"])
        unexpected=unexpected or previous["unexpectedStageMarker"]
        completion_count=max(completion_count,previous["completionMarkerCount"])
    stages=[stage for stage in RESTART_STAGES if stage in observed]
    return {"observedStages":stages,
            "lastStage":stages[-1] if stages else "none",
            "unexpectedStageMarker":unexpected,
            "completionMarkerCount":completion_count,
            "logcatBytes":len(raw)}

def parse_restart_vm_service(raw):
    need(type(raw) is bytes and len(raw)<=RESTART_LOGCAT_LIMIT,
         "restart_vm_service_input_invalid")
    found=[]
    for line in raw.splitlines():
        if not line.startswith(b"The Dart VM service is listening on "):
            continue
        match=RESTART_VM_SERVICE_LINE.fullmatch(line)
        need(match is not None,"restart_vm_service_invalid")
        port=int(match.group(1))
        need(port<=65535,"restart_vm_service_invalid")
        found.append((port,match.group(2).decode("ascii")))
    need(len(found)<=1,"restart_vm_service_ambiguous")
    return found[0] if found else None

def parse_restart_forward_port(raw):
    need(type(raw) is bytes and re.fullmatch(rb"[1-9][0-9]{0,4}\r?\n?",raw)
         is not None,"restart_forward_port_invalid")
    port=int(raw.strip())
    need(port<=65535,"restart_forward_port_invalid")
    return port

def finalize_restart_report(phase_one_report,restart_completion):
    need(type(phase_one_report) is dict and set(phase_one_report)==REPORT_KEYS and
         phase_one_report.get("osProcessRestartProven") is False and
         type(restart_completion) is dict and
         set(restart_completion)==RESTART_MARKER_KEYS and
         restart_completion.get("checkpointSha256")==
             phase_one_report.get("restartCheckpointSha256"),
         "restart_report_binding_invalid")
    return {**phase_one_report,"osProcessRestartProven":True}

def read_shop_package_pid(adb,serial,root,e,deadline):
    raw=run([str(adb),"-s",serial,"shell","pidof",SHOP_QA_PACKAGE],
            root,e,bounded_time(deadline,10),True,accepted=(0,1))
    return parse_shop_package_pid(raw)

def wait_for_shop_package_pid(adb,serial,root,e,deadline,*,absent,old_pid=None):
    need(type(absent) is bool and (old_pid is None or
         (type(old_pid) is int and old_pid>0)),"restart_pid_wait_invalid")
    wait_deadline=min(deadline,time.monotonic()+30)
    while time.monotonic()<wait_deadline:
        observed=read_shop_package_pid(adb,serial,root,e,wait_deadline)
        if absent:
            if observed is None: return None
        elif observed is not None:
            need(old_pid is not None and observed!=old_pid,
                 "restart_process_not_distinct")
            return observed
        time.sleep(0.25)
    raise Refuse("restart_process_absence_timeout" if absent else
                 "restart_process_start_timeout")

def verify_shop_os_process_restart(adb,serial,root,e,deadline,locale,
                                   phase_one_report,emulator_process,driver,
                                   task,local_apk):
    need(serial=="emulator-5554" and locale in ("en","my") and
         emulator_process is not None and emulator_process.poll() is None and
         isinstance(driver,Path) and
         driver.name=="first_sale_persistence_test.dart" and
         driver.parent.name=="driver-"+locale,
         "restart_context_invalid")
    checkpoint_sha=phase_one_report.get("restartCheckpointSha256")
    need(type(checkpoint_sha) is str and
         re.fullmatch(r"[0-9a-f]{64}",checkpoint_sha) is not None and
         phase_one_report.get("osProcessRestartProven") is False,
         "restart_report_binding_invalid")
    RUN_PROGRESS.pop("restartStageDiagnostic",None)
    old_pid=read_shop_package_pid(adb,serial,root,e,deadline)
    need(old_pid is not None,"restart_old_process_missing")
    package_path=parse_shop_package_path(run(
        [str(adb),"-s",serial,"shell","pm","path",SHOP_QA_PACKAGE],
        root,e,bounded_time(deadline,10),True))
    installed_apk=verify_installed_shop_apk(
        adb,serial,root,e,deadline,task,local_apk,package_path,locale)
    parse_shop_launcher_component(run(
        [str(adb),"-s",serial,"shell","cmd","package","resolve-activity",
         "--components","-a","android.intent.action.MAIN","-c",
         "android.intent.category.LAUNCHER",SHOP_QA_PACKAGE],
        root,e,bounded_time(deadline,10),True))
    run([str(adb),"-s",serial,"shell","am","force-stop",SHOP_QA_PACKAGE],
        root,e,bounded_time(deadline,10))
    wait_for_shop_package_pid(adb,serial,root,e,deadline,absent=True)
    run([str(adb),"-s",serial,"logcat","-c"],root,e,
        bounded_time(deadline,10))
    run([str(adb),"-s",serial,"shell","am","start","-W","-a",
         "android.intent.action.MAIN","-c","android.intent.category.LAUNCHER",
         "-n",SHOP_QA_COMPONENT],root,e,bounded_time(deadline,20),True)
    new_pid=wait_for_shop_package_pid(
        adb,serial,root,e,deadline,absent=False,old_pid=old_pid)
    # The first flutter drive has ended. A second normal drive would reinstall
    # the APK and invalidate this persistence check. Discover the new process's
    # authenticated VM service, then attach a host driver without starting or
    # installing the target again.
    discovery_deadline=min(deadline,time.monotonic()+30)
    vm_service=None
    while time.monotonic()<discovery_deadline:
        need(emulator_process.poll() is None,"restart_emulator_exited")
        need(read_shop_package_pid(adb,serial,root,e,discovery_deadline)==new_pid,
             "restart_process_changed_during_verification")
        raw=run([str(adb),"-s",serial,"logcat","-d","--pid="+str(new_pid),
                 "-v","raw","-t","256","flutter:I","*:S"],
                root,e,bounded_time(discovery_deadline,10),True)
        RUN_PROGRESS["restartStageDiagnostic"]=restart_stage_diagnostic(
            raw,RUN_PROGRESS.get("restartStageDiagnostic"))
        vm_service=parse_restart_vm_service(raw) or vm_service
        if (vm_service is not None and "target_main_entered" in
                RUN_PROGRESS["restartStageDiagnostic"]["observedStages"]):
            break
        time.sleep(0.5)
    need(vm_service is not None,"restart_vm_service_not_observed")
    need("target_main_entered" in
         RUN_PROGRESS["restartStageDiagnostic"]["observedStages"],
         "restart_test_target_not_entered")
    device_port,auth_path=vm_service
    host_port=None
    try:
        try:
            host_port=parse_restart_forward_port(run(
                [str(adb),"-s",serial,"forward","tcp:0",
                 "tcp:"+str(device_port)],root,e,bounded_time(deadline,10),True))
        except BaseException:
            # An unparseable successful adb response could leave an unknown
            # forward. The private ADB server is torn down by run_locale.
            record_cleanup_failure("vm_service_forward_remove")
            raise
        forward_line=(serial+" tcp:"+str(host_port)+" tcp:"+
                      str(device_port)).encode("ascii")
        forward_list=run([str(adb),"-s",serial,"forward","--list"],
                         root,e,bounded_time(deadline,10),True)
        need(forward_list.splitlines().count(forward_line)==1,
             "restart_forward_identity_invalid")
        host_uri=("http://127.0.0.1:"+str(host_port)+"/"+auth_path+"/")
        # The VM auth path is transient and stays out of RUN_PROGRESS, child
        # diagnostics, and returned evidence. Flutter's pinned use-existing-app
        # path starts only the host driver; it never calls Android installApp.
        try:
            driver_output=run(["flutter","drive","--no-pub",
              "--keep-app-running",flutter_driver_package_argument(root),
              "--device-id="+serial,"--driver="+str(driver),
              "--target="+str(TEST.relative_to(APP)),"--flavor=qa",
              "--use-existing-app="+host_uri],
              root/APP,e,bounded_time(
                  deadline,FLUTTER_DRIVE_POST_MARKER_REPORT_SECONDS),
              capture=True,operation="flutter_drive")
        except BaseException:
            try:
                if read_shop_package_pid(adb,serial,root,e,deadline)==new_pid:
                    raw=run([str(adb),"-s",serial,"logcat","-d",
                             "--pid="+str(new_pid),"-v","raw","-t","256",
                             "flutter:I","*:S"],
                            root,e,bounded_time(deadline,10),True)
                    RUN_PROGRESS["restartStageDiagnostic"]=restart_stage_diagnostic(
                        raw,RUN_PROGRESS.get("restartStageDiagnostic"))
            except BaseException: pass
            raise
        need(b"All tests passed." in driver_output,
             "restart_driver_result_missing")
        completion_deadline=min(deadline,time.monotonic()+10)
        completion=None
        while time.monotonic()<completion_deadline:
            need(emulator_process.poll() is None,"restart_emulator_exited")
            need(read_shop_package_pid(adb,serial,root,e,completion_deadline)==new_pid,
                 "restart_process_changed_during_verification")
            raw=run([str(adb),"-s",serial,"logcat","-d",
                     "--pid="+str(new_pid),"-v","raw","-t","256",
                     "flutter:I","*:S"],
                    root,e,bounded_time(completion_deadline,10),True)
            RUN_PROGRESS["restartStageDiagnostic"]=restart_stage_diagnostic(
                raw,RUN_PROGRESS.get("restartStageDiagnostic"))
            completion=parse_restart_completion(raw,locale,checkpoint_sha)
            if completion is not None: break
            time.sleep(0.5)
        need(completion is not None,"restart_completion_timeout")
    finally:
        if host_port is not None:
            try:
                run([str(adb),"-s",serial,"forward","--remove",
                     "tcp:"+str(host_port)],root,e,bounded_time(deadline,10))
                remaining=run([str(adb),"-s",serial,"forward","--list"],
                              root,e,bounded_time(deadline,10),True)
                owned_forward=(serial+" tcp:"+str(host_port)+" ").encode("ascii")
                need(not any(line.startswith(owned_forward)
                             for line in remaining.splitlines()),
                     "restart_forward_retained")
            except BaseException as error:
                record_cleanup_failure("vm_service_forward_remove")
                if is_runner_cancellation(error): raise
    need(read_shop_package_pid(adb,serial,root,e,deadline)==new_pid,
         "restart_process_changed_during_verification")
    after_path=parse_shop_package_path(run(
        [str(adb),"-s",serial,"shell","pm","path",SHOP_QA_PACKAGE],
        root,e,bounded_time(deadline,10),True))
    need(after_path==package_path,"restart_package_path_changed")
    run([str(adb),"-s",serial,"shell","am","force-stop",SHOP_QA_PACKAGE],
        root,e,bounded_time(deadline,10))
    wait_for_shop_package_pid(adb,serial,root,e,deadline,absent=True)
    return {
      "report":finalize_restart_report(phase_one_report,completion),
      "evidence":{
        "schema":"supermega.shop.first-sale-runner-restart-evidence.v1",
        "oldProcessObserved":True,"forceStopAbsenceProven":True,
        "newProcessDistinct":True,"sameInstalledPackagePath":True,
        "markerFromNewProcess":True,"finalProcessAbsenceProven":True,
        "checkpointSha256":checkpoint_sha,
        **installed_apk,
        "completion":completion,
      },
    }

def run_restart_contract_tests(valid_phase_one_report):
    cases=0
    valid_digest="a"*64
    valid_restart_driver_report={
      "scenario":"first_sale_restart_verification","locale":"en",
      "restartCheckpointSha256":valid_digest,
      "restartAssertionsCompleted":True,"osProcessRestartProven":False,
      "merchantAcceptance":"NOT_RUN","promotionEligible":False,
    }
    def restart_driver_report_valid(value):
        return (
          type(value) is dict and set(value)==RESTART_DRIVER_REPORT_KEYS and
          value.get("scenario")=="first_sale_restart_verification" and
          value.get("locale") in ("en","my") and
          type(value.get("restartCheckpointSha256")) is str and
          re.fullmatch(r"[0-9a-f]{64}",
                       value["restartCheckpointSha256"]) is not None and
          value.get("restartAssertionsCompleted") is True and
          value.get("osProcessRestartProven") is False and
          value.get("merchantAcceptance")=="NOT_RUN" and
          value.get("promotionEligible") is False)
    need(restart_driver_report_valid(valid_restart_driver_report) and
         all(not restart_driver_report_valid(value) for value in (
           None,
           {**valid_restart_driver_report,"restartAssertionsCompleted":False},
           {**valid_restart_driver_report,"osProcessRestartProven":True},
           {**valid_restart_driver_report,"restartCheckpointSha256":"x"*64},
           {**valid_restart_driver_report,"private":"PRIVATE"},
         )),
         "offline_restart_driver_report_values_invalid")
    cases+=1
    stage_bytes=(RESTART_STAGE_PREFIX+b"test_entry\n"+
                 RESTART_STAGE_PREFIX+b"checkpoint_found\n"+
                 RESTART_STAGE_PREFIX+b"complete\n"+
                 RESTART_STAGE_PREFIX+b"private-secret\n"+
                 b"private-secret "+RESTART_STAGE_PREFIX+b"sell_tapped\n")
    stage_result=restart_stage_diagnostic(stage_bytes)
    need(stage_result=={
        "observedStages":["test_entry","checkpoint_found","complete"],
        "lastStage":"complete","unexpectedStageMarker":True,
        "completionMarkerCount":0,"logcatBytes":len(stage_bytes),
    } and "private-secret" not in json.dumps(stage_result) and
         restart_stage_diagnostic(b"")["lastStage"]=="none",
         "offline_restart_stage_diagnostic_invalid")
    cases+=1
    first_poll=restart_stage_diagnostic(
        RESTART_STAGE_PREFIX+b"test_entry\n"+
        RESTART_STAGE_PREFIX+b"private-secret\n"+
        RESTART_MARKER_PREFIX+b"incomplete\n")
    second_poll=restart_stage_diagnostic(
        RESTART_STAGE_PREFIX+b"checkpoint_found\n",first_poll)
    need(second_poll["observedStages"]==["test_entry","checkpoint_found"]
         and second_poll["lastStage"]=="checkpoint_found"
         and second_poll["unexpectedStageMarker"] is True
         and second_poll["completionMarkerCount"]==1
         and second_poll["logcatBytes"]==len(
             RESTART_STAGE_PREFIX+b"checkpoint_found\n")
         and "private-secret" not in json.dumps(second_poll),
         "offline_restart_stage_two_poll_invalid")
    cases+=1
    completion={
      "schema":RESTART_MARKER_SCHEMA,"locale":"en",
      "checkpointSha256":valid_digest,"processChanged":True,
      "saleCount":1,"receiptCount":1,"stockMovementCount":2,
      "outboxCount":2,"stockAfter":2,
      "savedReceiptUiBoundToPersistedSale":True,
    }
    marker=RESTART_MARKER_PREFIX+json.dumps(
        completion,separators=(",",":")).encode("ascii")
    need(parse_shop_package_pid(b"1234\n")==1234 and
         parse_shop_package_pid(b"\n") is None,"offline_restart_pid_positive")
    cases+=1
    for raw in (b"0",b"-1",b"1 2",b"1\n2",b"pid",b"9"*11,
                b"\xff",b"x"*129):
        try: parse_shop_package_pid(raw)
        except Refuse as error:
            need(str(error)=="restart_pid_output_invalid",
                 "offline_restart_pid_wrong_reason")
        else: raise Refuse("offline_restart_pid_expected_refusal")
        cases+=1
    valid_path=b"package:/data/app/~~abc_123/dev.supermega.supermega_shop.qa-xyz==/base.apk\n"
    need(parse_shop_package_path(valid_path)==valid_path.decode().strip(),
         "offline_restart_package_path_positive")
    cases+=1
    for raw in (b"",b"package:/private/base.apk",b"package:/data/app/x/other.apk",
                valid_path+b"package:/data/app/x/base.apk\n",b"\xff"):
        try: parse_shop_package_path(raw)
        except Refuse as error:
            need(str(error)=="restart_package_path_invalid",
                 "offline_restart_package_path_wrong_reason")
        else: raise Refuse("offline_restart_package_path_expected_refusal")
        cases+=1
    need(parse_shop_apk_size(b"123456\n")==123456,
         "offline_installed_apk_size_positive")
    cases+=1
    for raw in (b"",b"0",b"-1",b"1 2",b"1\n2",b"x",b"9"*13,b"\xff"):
        try: parse_shop_apk_size(raw)
        except Refuse as error:
            need(str(error)=="installed_apk_size_invalid",
                 "offline_installed_apk_size_wrong_reason")
        else: raise Refuse("offline_installed_apk_size_expected_refusal")
        cases+=1
    need(parse_shop_launcher_component((SHOP_QA_COMPONENT+"\n").encode())==
         SHOP_QA_COMPONENT,"offline_restart_component_positive")
    cases+=1
    brief_output=(
      b"priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 "
      b"isDefault=true\n"+(SHOP_QA_COMPONENT+"\n").encode()
    )
    wrong_activity=(SHOP_QA_PACKAGE+
                    "/dev.supermega.supermega_shop.OtherActivity").encode()
    for raw in (b"",b"other/package.Activity",wrong_activity,
                (SHOP_QA_COMPONENT+"\nextra").encode(),brief_output,b"\xff"):
        try: parse_shop_launcher_component(raw)
        except Refuse as error:
            need(str(error)=="restart_launcher_component_invalid",
                 "offline_restart_component_wrong_reason")
        else: raise Refuse("offline_restart_component_expected_refusal")
        cases+=1
    parsed=parse_restart_completion(marker,"en",valid_digest)
    need(parsed is not None and parsed["checkpointSha256"]==valid_digest and
         parse_restart_completion(b"ordinary-log", "en",valid_digest) is None,
         "offline_restart_completion_positive")
    cases+=1
    invalid_markers=(
      (marker+b"\n"+marker,"restart_completion_ambiguous"),
      (RESTART_MARKER_PREFIX+b"{invalid}","restart_completion_invalid"),
      (RESTART_MARKER_PREFIX+b'{"schema":"x","schema":"y"}',
       "report_json_duplicate_key"),
      (RESTART_MARKER_PREFIX+json.dumps({**completion,"locale":"my"}).encode(),
       "restart_completion_invalid"),
      (RESTART_MARKER_PREFIX+json.dumps({**completion,"checkpointSha256":"b"*64}).encode(),
       "restart_completion_invalid"),
      (RESTART_MARKER_PREFIX+json.dumps({**completion,"saleCount":True}).encode(),
       "restart_completion_invalid"),
      (RESTART_MARKER_PREFIX+json.dumps(
          {**completion,"stockMovementCount":1}).encode(),
       "restart_completion_invalid"),
      (RESTART_MARKER_PREFIX+json.dumps(
          {**completion,"outboxCount":1}).encode(),
       "restart_completion_invalid"),
      (RESTART_MARKER_PREFIX+json.dumps({**completion,"private":"PRIVATE"}).encode(),
       "restart_completion_invalid"),
    )
    for raw,reason in invalid_markers:
        try: parse_restart_completion(raw,"en",valid_digest)
        except Refuse as error:
            need(str(error)==reason and "PRIVATE" not in str(error),
                 "offline_restart_completion_wrong_reason")
        else: raise Refuse("offline_restart_completion_expected_refusal")
        cases+=1
    for raw,locale,digest in (("text","en",valid_digest),(marker,"mm",valid_digest),
                              (marker,"en","invalid"),(b"x"*(RESTART_LOGCAT_LIMIT+1),
                               "en",valid_digest)):
        try: parse_restart_completion(raw,locale,digest)
        except Refuse as error:
            need(str(error)=="restart_completion_input_invalid",
                 "offline_restart_completion_input_wrong_reason")
        else: raise Refuse("offline_restart_completion_input_expected_refusal")
        cases+=1
    vm_line=(b"The Dart VM service is listening on "
             b"http://127.0.0.1:47823/FAKE_VM_TOKEN==/\n")
    need(parse_restart_vm_service(vm_line)==(47823,"FAKE_VM_TOKEN==") and
         parse_restart_vm_service(b"ordinary Flutter log\n") is None and
         parse_restart_forward_port(b"40221\n")==40221,
         "offline_restart_vm_service_positive")
    cases+=1
    for bad,reason in (
      (vm_line+vm_line,"restart_vm_service_ambiguous"),
      (b"The Dart VM service is listening on "
       b"http://192.168.1.4:47823/FAKE_VM_TOKEN==/\n",
       "restart_vm_service_invalid"),
      (b"The Dart VM service is listening on "
       b"http://127.0.0.1:65536/FAKE_VM_TOKEN==/\n",
       "restart_vm_service_invalid"),
      (b"The Dart VM service is listening on "
       b"http://127.0.0.1:47823/no/\n",
       "restart_vm_service_invalid"),
      (b"x"*(RESTART_LOGCAT_LIMIT+1),
       "restart_vm_service_input_invalid")):
        try: parse_restart_vm_service(bad)
        except Refuse as error:
            need(str(error)==reason and "FAKE_VM_TOKEN" not in str(error),
                 "offline_restart_vm_service_wrong_reason")
        else: raise Refuse("offline_restart_vm_service_expected_refusal")
        cases+=1
    for bad in (b"0\n",b"65536\n",b"40221\n40222\n",b"private",b"\xff"):
        try: parse_restart_forward_port(bad)
        except Refuse as error:
            need(str(error)=="restart_forward_port_invalid",
                 "offline_restart_forward_port_wrong_reason")
        else: raise Refuse("offline_restart_forward_port_expected_refusal")
        cases+=1
    phase_one={**valid_phase_one_report,"locale":"en",
               "restartCheckpointSha256":valid_digest,
               "osProcessRestartProven":False}
    finalized=finalize_restart_report(phase_one,parsed)
    need(finalized["osProcessRestartProven"] is True and
         finalized["restartCheckpointSha256"]==valid_digest and
         phase_one["osProcessRestartProven"] is False,
         "offline_restart_report_positive")
    cases+=1
    for bad_report,bad_completion in (
      ({**phase_one,"osProcessRestartProven":True},parsed),
      ({**phase_one,"private":"PRIVATE"},parsed),
      (phase_one,{**parsed,"checkpointSha256":"b"*64}),
    ):
        try: finalize_restart_report(bad_report,bad_completion)
        except Refuse as error:
            need(str(error)=="restart_report_binding_invalid" and
                 "PRIVATE" not in str(error),"offline_restart_report_wrong_reason")
        else: raise Refuse("offline_restart_report_expected_refusal")
        cases+=1

    saved_run=globals()["run"]
    fixture_temp=tempfile.TemporaryDirectory(prefix="shop-restart-apk-fixture-")
    fixture_root=Path(fixture_temp.name)
    fixture_apk=fixture_root/"expected.apk"
    fixture_apk.write_bytes(b"exact-private-qa-apk-fixture")
    fixture_apk_identity=apk_file_identity(fixture_apk)
    calls=[]; pid_values=[b"401\n",b"",b"902\n",b"902\n",b"902\n",
                         b"902\n",b""]
    forward_active=False; logcat_reads=0; driver_output_ok=True
    apk_mode="exact"
    forward_line=b"emulator-5554 tcp:40221 tcp:47823"
    class Emulator:
        def poll(self): return None
    def fake_run(argv,_cwd,_env,_timeout=60,capture=False,input_data=None,
                 accepted=(0,),capture_pair=False,operation=None,
                 tablet_rotation=None,flutter_drive_deadline_cap=None):
        nonlocal forward_active,logcat_reads
        calls.append(tuple(argv))
        if "pidof" in argv: return pid_values.pop(0)
        if argv[-3:]==["pm","path",SHOP_QA_PACKAGE]: return valid_path
        if "stat" in argv and "%s" in argv:
            size=fixture_apk_identity["bytes"]+(1 if apk_mode=="size" else 0)
            return (str(size)+"\n").encode("ascii")
        if "pull" in argv:
            data=fixture_apk.read_bytes()
            Path(argv[-1]).write_bytes(
                (b"x"*len(data)) if apk_mode=="digest" else data)
            return b"1 file pulled\n"
        if "resolve-activity" in argv: return (SHOP_QA_COMPONENT+"\n").encode()
        if "forward" in argv:
            if "tcp:0" in argv:
                forward_active=True
                return b"40221\n"
            if "--remove" in argv:
                forward_active=False
                return b""
            if "--list" in argv:
                return forward_line+b"\n" if forward_active else b""
        if argv[:2]==["flutter","drive"]:
            return b"All tests passed.\n" if driver_output_ok else b""
        if "logcat" in argv and "-d" in argv:
            logcat_reads+=1
            stage=(RESTART_STAGE_PREFIX+b"target_main_entered\n"+
                   RESTART_STAGE_PREFIX+b"test_entry\n")
            return vm_line+stage+(marker if logcat_reads>1 else b"")
        return b""
    try:
        globals()["run"]=fake_run
        result=verify_shop_os_process_restart(
            fixture_root/"adb","emulator-5554",fixture_root,{},
            time.monotonic()+30,"en",phase_one,Emulator(),
            fixture_root/"driver-en/first_sale_persistence_test.dart",
            fixture_root,fixture_apk)
        need(not pid_values and result["report"]["osProcessRestartProven"] is True and
             result["evidence"]["finalProcessAbsenceProven"] is True and
             result["evidence"]["installedApkBytes"]==
                 fixture_apk_identity["bytes"] and
             result["evidence"]["installedApkSha256"]==
                 fixture_apk_identity["sha256"] and
             forward_active is False and
             sum(1 for call in calls if "force-stop" in call)==2 and
             sum(1 for call in calls if "am" in call and "start" in call)==1 and
             sum(1 for call in calls if "--pid=902" in call)==2 and
             sum(1 for call in calls if "forward" in call and
                 "--remove" in call)==1 and
             sum(1 for call in calls if "flutter" in call and
                 "drive" in call and
                 any(part.startswith("--use-existing-app=http://127.0.0.1:40221/")
                     for part in call))==1 and
             all("--pid=401" not in call for call in calls) and
             all(token not in call for call in calls
                 for token in ("install","uninstall","clear","pm clear")) and
             "FAKE_VM_TOKEN" not in json.dumps(result) and
             "FAKE_VM_TOKEN" not in json.dumps(RUN_PROGRESS),
             "offline_restart_lifecycle_positive")
        resolve_calls=[call for call in calls if "resolve-activity" in call]
        need(len(resolve_calls)==1 and "--components" in resolve_calls[0] and
             "--brief" not in resolve_calls[0],
             "offline_restart_component_query_invalid")
        log_clear=next(i for i,call in enumerate(calls)
                       if "logcat" in call and "-c" in call)
        launcher=next(i for i,call in enumerate(calls)
                      if "am" in call and "start" in call)
        need(log_clear<launcher,"offline_restart_log_order_invalid")
        (fixture_root/"installed-en-base.apk").unlink()
        apk_mode="size"
        try:
            verify_installed_shop_apk(
                fixture_root/"adb","emulator-5554",fixture_root,{},
                time.monotonic()+30,fixture_root,fixture_apk,
                valid_path.decode().strip(),"en")
        except Refuse as error:
            need(str(error)=="installed_apk_size_mismatch",
                 "offline_installed_apk_size_mismatch_wrong_reason")
        else: raise Refuse("offline_installed_apk_size_mismatch_expected_refusal")
        cases+=1
        apk_mode="digest"
        try:
            verify_installed_shop_apk(
                fixture_root/"adb","emulator-5554",fixture_root,{},
                time.monotonic()+30,fixture_root,fixture_apk,
                valid_path.decode().strip(),"en")
        except Refuse as error:
            need(str(error)=="installed_apk_identity_mismatch",
                 "offline_installed_apk_digest_mismatch_wrong_reason")
        else: raise Refuse("offline_installed_apk_digest_mismatch_expected_refusal")
        cases+=1
        (fixture_root/"installed-en-base.apk").unlink()
        apk_mode="exact"
        calls.clear()
        pid_values[:]=[b"401\n",b"",b"902\n",b"902\n"]
        logcat_reads=0
        driver_output_ok=False
        try:
            verify_shop_os_process_restart(
                fixture_root/"adb","emulator-5554",fixture_root,{},
                time.monotonic()+30,"en",phase_one,Emulator(),
                fixture_root/"driver-en/first_sale_persistence_test.dart",
                fixture_root,fixture_apk)
        except Refuse as error:
            need(str(error)=="restart_driver_result_missing" and
                 forward_active is False and
                 sum(1 for call in calls if "forward" in call and
                     "--remove" in call)==1 and
                 sum(1 for call in calls if "force-stop" in call)==1 and
                 not any(token in call for call in calls
                         for token in ("install","uninstall","clear")),
                 "offline_restart_driver_fail_closed_invalid")
        else: raise Refuse("offline_restart_driver_fail_closed_expected_refusal")
        cases+=1
    finally:
        globals()["run"]=saved_run
        fixture_temp.cleanup()
    cases+=1

    summary_results=[]
    for summary_locale in ACCEPTANCE_LOCALE_ORDER:
        summary_report={**result["report"],"locale":summary_locale}
        summary_completion={
          **result["evidence"]["completion"],"locale":summary_locale}
        summary_evidence={
          **result["evidence"],"completion":summary_completion}
        summary_results.append({
          "locale":summary_locale,"result":"passed",
          "reportData":summary_report,
          "osProcessRestartEvidence":summary_evidence,
        })
    need(acceptance_restart_summary_valid(
           ACCEPTANCE_LOCALE_ORDER,summary_results,True) and
         not acceptance_restart_summary_valid(
           ACCEPTANCE_LOCALE_ORDER,summary_results,False) and
         not acceptance_restart_summary_valid(
           DIAGNOSTIC_LOCALE_ORDER,summary_results,True) and
         not acceptance_restart_summary_valid(
           ACCEPTANCE_LOCALE_ORDER,
           [summary_results[0],{
             **summary_results[1],"osProcessRestartEvidence":{
               **summary_results[1]["osProcessRestartEvidence"],
               "markerFromNewProcess":False,
             }}],True),
         "offline_restart_summary_invalid")
    cases+=1
    success_record=output_record(
        "instrumented_test_passed",osProcessRestartProven=True)
    need(success_record["osProcessRestartProven"] is True and
         output_record("preflight_passed")["osProcessRestartProven"] is False and
         output_record("blocked_or_failed")["osProcessRestartProven"] is False and
         diagnostic_record(
           "diagnostic_completed",osProcessRestartProven=True
         )["osProcessRestartProven"] is False,
         "offline_restart_output_summary_invalid")
    cases+=1

    source=Path(__file__).read_text("utf-8")
    locale_source=source[source.rindex("def run_locale("):
                         source.rindex("def capture_tracked_identity(")]
    need(locale_source.count('["flutter","drive"')==1 and
         '"--keep-app-running"' in locale_source and
         '"--use-application-binary="+str(local_apk)' in locale_source and
         locale_source.count('build_shop_qa_apk(')==1 and
         locale_source.count("verify_shop_os_process_restart(")==1 and
         all(token not in locale_source for token in
             ('"pm","clear"','"uninstall"','adb install')),
         "offline_restart_single_install_source_contract_invalid")
    cases+=1
    saved_run=globals()["run"]
    build_calls=[]
    with tempfile.TemporaryDirectory(prefix="shop-apk-build-fixture-") as raw:
        fixture=Path(raw); build_root=fixture/"root"; build_task=fixture/"task"
        (build_root/APP).mkdir(parents=True); build_task.mkdir()
        expected_bytes=b"synthetic-built-qa-apk"
        def fake_build_run(argv,_cwd,_env,_timeout=60,capture=False,
                           input_data=None,accepted=(0,),capture_pair=False,
                           operation=None,tablet_rotation=None,
                           flutter_drive_deadline_cap=None):
            build_calls.append((tuple(argv),Path(_cwd),operation))
            output=(build_root/APP/
                    "build/app/outputs/flutter-apk/app-qa-debug.apk")
            output.parent.mkdir(parents=True,exist_ok=True)
            output.write_bytes(expected_bytes)
            return b""
        try:
            globals()["run"]=fake_build_run
            built=build_shop_qa_apk(
                build_root,build_task,{},time.monotonic()+30,"my")
        finally:
            globals()["run"]=saved_run
        need(built==build_task/"shop-my-qa-debug.apk" and
             built.read_bytes()==expected_bytes and len(build_calls)==1 and
             build_calls[0][0][:4]==("flutter","build","apk","--debug") and
             "--no-pub" in build_calls[0][0] and
             "--target="+str(TEST.relative_to(APP)) in build_calls[0][0] and
             "--dart-define=SHOP_FIRST_SALE_LOCALE=my" in build_calls[0][0] and
             build_calls[0][1]==build_root/APP and
             build_calls[0][2]=="flutter_build_qa_apk",
             "offline_apk_build_contract_invalid")
    need(FLUTTER_BUILD_QA_APK_SECONDS==360 and
         "bounded_time(deadline,FLUTTER_BUILD_QA_APK_SECONDS)" in
             Path(__file__).read_text("utf-8"),
         "offline_apk_build_timeout_contract_invalid")
    cases+=1
    saved_sleep=time.sleep
    def build_refusal(raw):
        return child_failed_refusal(
            "flutter_build_qa_apk",1,stdout=b"",stderr=raw)
    throttle_raw=(
        b"Received status code 429 from server: Too Many Requests. "
        b"Gradle task assembleQaDebug failed")
    generic_raw=b"Gradle task assembleQaDebug failed"
    for mode,expected_calls,expected_sleeps,expected_success in (
        ("retry_success",2,[FLUTTER_BUILD_RATE_LIMIT_BACKOFF_SECONDS],True),
        ("retry_once",2,[FLUTTER_BUILD_RATE_LIMIT_BACKOFF_SECONDS],False),
        ("ordinary_failure",1,[],False),
    ):
        with tempfile.TemporaryDirectory(prefix="shop-apk-retry-fixture-") as raw:
            fixture=Path(raw); retry_root=fixture/"root"; retry_task=fixture/"task"
            (retry_root/APP).mkdir(parents=True); retry_task.mkdir()
            retry_calls=[]; retry_sleeps=[]
            def retry_run(argv,_cwd,_env,_timeout=60,capture=False,
                          input_data=None,accepted=(0,),capture_pair=False,
                          operation=None,tablet_rotation=None,
                          flutter_drive_deadline_cap=None):
                retry_calls.append((tuple(argv),operation))
                if mode=="ordinary_failure": raise build_refusal(generic_raw)
                if len(retry_calls)==1 or mode=="retry_once":
                    raise build_refusal(throttle_raw)
                output=(retry_root/APP/
                        "build/app/outputs/flutter-apk/app-qa-debug.apk")
                output.parent.mkdir(parents=True,exist_ok=True)
                output.write_bytes(b"retried-qa-apk")
                return b""
            try:
                globals()["run"]=retry_run
                time.sleep=lambda seconds: retry_sleeps.append(seconds)
                if expected_success:
                    retried=build_shop_qa_apk(
                        retry_root,retry_task,{},time.monotonic()+120,"en")
                    need(retried.read_bytes()==b"retried-qa-apk",
                         "offline_apk_build_retry_output_invalid")
                else:
                    try:
                        build_shop_qa_apk(
                            retry_root,retry_task,{},time.monotonic()+120,"en")
                    except Refuse as error:
                        need(str(error)=="child_failed",
                             "offline_apk_build_retry_failure_changed")
                    else: raise Refuse("offline_apk_build_retry_expected_refusal")
            finally:
                globals()["run"]=saved_run
                time.sleep=saved_sleep
            need(len(retry_calls)==expected_calls and
                 retry_sleeps==expected_sleeps and
                 all(operation=="flutter_build_qa_apk"
                     for _argv,operation in retry_calls),
                 "offline_apk_build_retry_policy_invalid")
        cases+=1
    dart_source=Path(TEST).read_text("utf-8")
    restart_branch=dart_source[
        dart_source.index("if (restartCheckpoint != null) {"):
        dart_source.index(
          "expect(\n        await ShopDatabase.privateDatabaseFile",
          dart_source.index("if (restartCheckpoint != null) {"))
    ]
    def restart_source_contract_valid(source):
        return all(token in source for token in (
          "await _runRestartVerification(tester, scope, restartCheckpoint);",
          "binding.reportData = <String, dynamic>{",
          "'scenario': _restartDriverReportScenario",
          "'restartCheckpointSha256': restartCheckpoint.sha256",
          "'restartAssertionsCompleted': true",
          "'osProcessRestartProven': false",
        ))
    need(restart_source_contract_valid(restart_branch) and
         not restart_source_contract_valid(
           restart_branch.replace(
             "binding.reportData = <String, dynamic>{",
             "binding.missingReportData = <String, dynamic>{",1)) and
         "const restartReportKeys = <String>{" in DRIVER_SOURCE and
         "data['scenario'] == 'first_sale_restart_verification'" in
           DRIVER_SOURCE and
         "data['restartAssertionsCompleted'] != true" in DRIVER_SOURCE and
         "data['osProcessRestartProven'] != false" in DRIVER_SOURCE,
         "offline_restart_driver_report_source_contract_invalid")
    cases+=1
    need("await _runRestartVerification(tester, scope, restartCheckpoint);" in
         dart_source and "final restartCheckpointSha256 = await _writeRestartCheckpoint(" in
         dart_source and "'osProcessRestartProven': false" in dart_source and
         "'$_restartCompletionPrefix" in dart_source and
         all("${_restartStagePrefix}"+stage in dart_source
             for stage in RESTART_STAGES),
         "offline_restart_dart_source_contract_invalid")
    cases+=1
    restart_ui=dart_source[
        dart_source.index("await shop.main();"):
        dart_source.index("final retainedSale =",dart_source.index("await shop.main();"))
    ]
    need("final workspaceSales = find.bySemanticsIdentifier('shop.open-recent-sales');" in
         restart_ui and "if (workspaceSales.evaluate().length == 1)" in restart_ui and
         "await tapOnce(workspaceSales);" in restart_ui and
         "else if (more.evaluate().length == 1)" in restart_ui and
         "await tapOnce(wideSales);" in restart_ui,
         "offline_restart_sales_entry_source_contract_invalid")
    cases+=1
    return cases

def begin_locale_progress(locale):
    need(locale in ("en","my"),"locale_invalid")
    RUN_PROGRESS["currentLocale"]=locale
    RUN_PROGRESS.pop("tabletDisplay",None)
    RUN_PROGRESS.pop("tabletRotationPolicy",None)
    RUN_PROGRESS.pop("tabletUserRotation",None)
    RUN_PROGRESS.pop("flutterDriveDeadlinePhase",None)
    RUN_PROGRESS.pop("restartStageDiagnostic",None)
    set_phase("avd_prepare")

def build_shop_qa_apk(root,task,e,deadline,locale):
    need(locale in ("en","my") and isinstance(root,Path) and
         isinstance(task,Path) and task.is_absolute() and task.is_dir() and
         not task.is_symlink(),"apk_build_context_invalid")
    output=root/APP/"build/app/outputs/flutter-apk/app-qa-debug.apk"
    if output.exists() or output.is_symlink():
        need(output.is_file() and not output.is_symlink(),
             "apk_build_output_invalid")
        output.unlink()
    command=["flutter","build","apk","--debug","--no-pub","--flavor=qa",
             "--target="+str(TEST.relative_to(APP)),
             "--dart-define=SHOP_RUNTIME_PROFILE=synthetic_qa_v1",
             "--dart-define=SHOP_QA_PROFILE_ID=synthetic-qa-v1",
             "--dart-define=SHOP_AVD_PROFILE_ID="+TABLET_DEVICE_ID,
             "--dart-define=SHOP_FIRST_SALE_LOCALE="+locale]
    for attempt in range(2):
        try:
            run(command,root/APP,e,
                bounded_time(deadline,FLUTTER_BUILD_QA_APK_SECONDS),
                operation="flutter_build_qa_apk")
            break
        except Refuse as error:
            if (attempt!=0 or not flutter_build_repository_throttled(error) or
                output.exists() or output.is_symlink() or
                deadline-time.monotonic()<=FLUTTER_BUILD_RATE_LIMIT_BACKOFF_SECONDS):
                raise
            time.sleep(FLUTTER_BUILD_RATE_LIMIT_BACKOFF_SECONDS)
    built=apk_file_identity(output)
    admitted=task/("shop-"+locale+"-qa-debug.apk")
    need(not admitted.exists() and not admitted.is_symlink(),
         "apk_build_target_exists")
    with open(output,"rb") as source, open(admitted,"xb") as target:
        shutil.copyfileobj(source,target,1024*1024)
        target.flush(); os.fsync(target.fileno())
    os.chmod(admitted,0o600)
    need(apk_file_identity(admitted)==built,"apk_build_copy_mismatch")
    return admitted

def run_locale(root,task,sdk,emulator,adb,locale,deadline,locale_order,kvm):
    emulator_fixed_port_observation_sequence(locale_order)
    need(locale in locale_order,"locale_order_invalid")
    begin_locale_progress(locale)
    name="shopqa"+uuid.uuid4().hex[:12]
    avd=task/"avds"/locale
    need(not avd.exists() and not avd.is_symlink(),"avd_target_exists")
    port=adb_server_port(os.environ.get("QA_RUN_ID"),locale)
    e=child_env(task,port,locale)
    with socket.socket() as sock: sock.bind(("127.0.0.1",port))
    avd.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
    manager=Path(sdk)/"cmdline-tools/latest/bin/avdmanager"
    tablet_profile=verify_tablet_profile(manager,root,e,deadline)
    run([str(manager),"--verbose","create","avd","-n",name,"-k",IMAGE,"-p",str(avd),
         "-d",TABLET_DEVICE_ID],
        root,e,min(60,max(1,deadline-time.monotonic())),input_data=b"no\n",
        operation="avd_create")
    need(avd.is_dir() and not avd.is_symlink() and
         (avd/"config.ini").is_file() and not (avd/"config.ini").is_symlink(),
         "avd_creation_invalid")
    driver_dir=task/("driver-"+locale)
    driver_dir.mkdir(mode=0o700)
    driver=driver_dir/"first_sale_persistence_test.dart"
    need(not driver.exists() and not driver.is_symlink(),"driver_path_conflict")
    driver.write_text(DRIVER_SOURCE,encoding="utf-8")
    os.chmod(driver,0o600)
    local_apk=build_shop_qa_apk(root,task,e,deadline,locale)
    proc=None; stderr_collector=None; adb_started=False; start=time.monotonic()
    flutter_invoked=False; flutter_phase_observed=False
    try:
        RUN_PROGRESS["cleanupProven"]=False
        adb_started=True
        run([str(adb),"start-server"],root,e,bounded_time(deadline,15),
            operation="adb_start_server")
        check_emulator_fixed_ports(locale,"before_launch",locale_order)
        set_phase("acceleration_check")
        kvm.ensure_granted(locale)
        check_locale_acceleration_admission(
            emulator,root,e,deadline,locale,locale_order)
        kvm.observe_phase(locale,"before_launch")
        set_phase("avd_prepare")
        proc=subprocess.Popen([str(emulator),"-avd",name,"-port","5554","-wipe-data",
          "-no-snapshot","-no-window","-no-audio","-no-boot-anim",
          *EMULATOR_GPU_ARGS,"-accel","on"],
          cwd=str(task),env=e,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,
          stderr=subprocess.STDOUT,start_new_session=True,close_fds=True,bufsize=0)
        try:
            stderr_collector=EmulatorStderrCollector(proc.stdout)
            need(stderr_collector.start(),"emulator_stderr_capture_unproven")
        except BaseException as error:
            record_cleanup_failure("emulator_stderr_collector_stop")
            if is_runner_cancellation(error): raise
            raise Refuse("emulator_stderr_capture_unproven") from None
        serial="emulator-5554"
        wait_for_owned_emulator_device(proc,adb,serial,root,e,deadline)
        boot=min(deadline,time.monotonic()+150)
        while time.monotonic()<boot:
            exit_code=proc.poll()
            if exit_code is not None: raise emulator_process_refusal(exit_code)
            if run([str(adb),"-s",serial,"shell","getprop","sys.boot_completed"],
                   root,e,bounded_time(deadline,10),True,
                   operation="adb_boot_probe").decode("ascii","replace").strip()=="1": break
            time.sleep(2)
        else: raise Refuse("emulator_boot_timeout")
        lines=run([str(adb),"devices"],root,e,bounded_time(deadline,10),True,
                  operation="adb_devices").decode("ascii","replace").splitlines()[1:]
        need([line.split() for line in lines if line.strip()]==[[serial,"device"]],
             "adb_device_set")
        run([str(adb),"-s",serial,"shell","settings","put","system","font_scale","1.3"],
            root,e,bounded_time(deadline,10),operation="adb_set_font_scale")
        tablet_display=read_tablet_display(adb,serial,root,e,deadline)
        RUN_PROGRESS["tabletDisplay"]=dict(tablet_display)
        tablet_rotation_policy=configure_tablet_rotation(adb,serial,root,e,deadline)
        need(shutil.disk_usage(os.environ["RUNNER_TEMP"]).free>=4*1024**3,
             "capacity_before_test")
        kvm.observe_phase(locale,"after_boot_device_admission")
        set_phase("test_running")
        RUN_PROGRESS["attemptedLocales"].append(locale)
        tablet_rotation=TabletRotationController(adb,serial,root,e,tablet_display)
        flutter_invoked=True
        stdout_bytes,stderr_bytes=run(["flutter","drive","--no-pub",
          "--keep-app-running",
          flutter_driver_package_argument(root),
          "--device-id="+serial,"--driver="+str(driver),
          "--target="+str(TEST.relative_to(APP)),"--flavor=qa",
          "--use-application-binary="+str(local_apk),
          "--dart-define=SHOP_RUNTIME_PROFILE=synthetic_qa_v1",
          "--dart-define=SHOP_QA_PROFILE_ID=synthetic-qa-v1",
          "--dart-define=SHOP_AVD_PROFILE_ID="+TABLET_DEVICE_ID,
          "--dart-define=SHOP_FIRST_SALE_LOCALE="+locale],
          root/APP,e,min(6*60,max(1,deadline-time.monotonic())),
          capture=True,capture_pair=True,operation="flutter_drive",tablet_rotation=tablet_rotation,
          flutter_drive_deadline_cap=deadline)
        cash_path_observation=require_cash_path_observation(
            stdout_bytes,stderr_bytes)
        phase_one_report=parse_report(stdout_bytes,stderr_bytes,locale)
        restart=verify_shop_os_process_restart(
            adb,serial,root,e,deadline,locale,phase_one_report,proc,driver,
            task,local_apk)
        report=restart["report"]
        kvm.observe_phase(locale,"after_flutter")
        flutter_phase_observed=True
        record_completed_locale_evidence(
            locale,locale_order,cash_path_observation,report)
        need(shutil.disk_usage(os.environ["RUNNER_TEMP"]).free>=2*1024**3,
             "capacity_after_test")
        return {"locale":locale,"result":"passed",
                "elapsedMs":int((time.monotonic()-start)*1000),
                "tabletEnvironment":{"avdProfile":tablet_profile,
                                     "hostDisplay":tablet_display,
                                     "rotationPolicy":tablet_rotation_policy},
                "cashPathObservation":cash_path_observation,
                "osProcessRestartEvidence":restart["evidence"],
                "reportData":report}
    finally:
        original_error=sys.exc_info()[1]
        primary_error=original_error
        enriched_error=None
        cleanup_ok=True
        if flutter_invoked and not flutter_phase_observed:
            flutter_phase_observed=True
            try: kvm.observe_phase(locale,"after_flutter")
            except BaseException as observation_error:
                if primary_error is None:
                    primary_error=observation_error
                    enriched_error=observation_error
        try: kvm.observe_phase(locale,"before_owned_teardown")
        except BaseException as observation_error:
            if primary_error is None:
                primary_error=observation_error
                enriched_error=observation_error
        if proc is not None:
            prior_error=primary_error
            emulator_cleanup_ok,primary_error=finalize_owned_emulator(
                proc,stderr_collector,primary_error)
            cleanup_ok=cleanup_ok and emulator_cleanup_ok
            if primary_error is not prior_error: enriched_error=primary_error
        if adb_started:
            try: run([str(adb),"kill-server"],root,e,10)
            except BaseException:
                record_cleanup_failure("adb_server_stop")
                cleanup_ok=False
            if not adb_server_port_closed(port):
                cleanup_ok=False
        if proc is not None:
            try:
                if not wait_for_emulator_fixed_ports_release(locale,locale_order):
                    cleanup_ok=False
            except BaseException as cleanup_error:
                primary_error=record_cleanup_exception(
                    primary_error,cleanup_error,"emulator_fixed_port_check")
                cleanup_ok=False
        try: kvm.observe_phase(locale,"after_owned_teardown")
        except BaseException as observation_error:
            if primary_error is None:
                primary_error=observation_error
                enriched_error=observation_error
        if original_error is None:
            try: validate_kvm_acl_phase_observations(locale,True)
            except BaseException as observation_error:
                if primary_error is None:
                    primary_error=observation_error
                    enriched_error=observation_error
        if RUN_PROGRESS.get("ownedChildCleanupUncertain") is True:
            cleanup_ok=False
        if RUN_PROGRESS.get("cleanupFailureStages"):
            cleanup_ok=False
        if not cleanup_ok:
            RUN_PROGRESS["cleanupProven"]=False
            raise cleanup_failure_refusal(primary_error) from None
        if not mark_cleanup_proven():
            raise cleanup_failure_refusal(primary_error) from None
        if enriched_error is not None:
            raise enriched_error from None

def bounded_time(deadline,limit):
    remaining=deadline-time.monotonic()
    need(remaining>0,"job_budget")
    return min(float(limit),remaining)

def capture_tracked_identity(root,identity):
    relative=identity.relative_to(root).as_posix()
    need(identity.is_file() and not identity.is_symlink()
         and git(root,"ls-files",relative)==relative,"identity_path_conflict")
    before=os.stat(identity,follow_symlinks=False)
    need(stat.S_ISREG(before.st_mode) and before.st_size<=1048576,
         "identity_preimage_invalid")
    data=identity.read_bytes()
    committed=run(["git","show","HEAD:"+relative],root,os.environ,10,True)
    need(data==committed and len(data)==before.st_size,"identity_preimage_not_committed")
    return {"bytes":data,"sha256":hashlib.sha256(data).hexdigest(),
            "identity":(before.st_dev,before.st_ino)}

def restore_tracked_identity(identity,preimage,generated_identity,generated_digest):
    need(identity.is_file() and not identity.is_symlink(),"generated_identity_cleanup_invalid")
    with identity.open("r+b") as stream:
        current=os.fstat(stream.fileno())
        expected=generated_identity if generated_identity is not None else preimage["identity"]
        need(stat.S_ISREG(current.st_mode) and (current.st_dev,current.st_ino)==expected
             and current.st_size<=1048576,"generated_identity_cleanup_invalid")
        observed=stream.read(1048577)
        expected_digest=generated_digest if generated_digest is not None else preimage["sha256"]
        need(hashlib.sha256(observed).hexdigest()==expected_digest,
             "generated_identity_changed_before_cleanup")
        stream.seek(0); stream.write(preimage["bytes"]); stream.truncate()
        stream.flush(); os.fsync(stream.fileno())
    need(identity.read_bytes()==preimage["bytes"],"identity_restore_mismatch")

def owned_task_directory_cleanup_allowed():
    return RUN_PROGRESS.get("ownedChildCleanupUncertain") is not True

def execute(root,head,lock,locale_order=ACCEPTANCE_LOCALE_ORDER):
    need(not SOURCE_WIDGET_ONLY,"instrumented_trial_not_admitted_source_widget_profile")
    locale_order=tuple(locale_order)
    need(locale_order in (ACCEPTANCE_LOCALE_ORDER,DIAGNOSTIC_LOCALE_ORDER),
         "locale_order_invalid")
    global RUN_PROGRESS
    RUN_PROGRESS={"currentLocale":None,"phase":"not_started","attemptedLocales":[],"completedLocales":[],"completedLocaleEvidence":[],"cleanupProven":True,"cleanupFailureStages":[]}
    set_phase("host_preflight")
    temp=Path(os.environ.get("RUNNER_TEMP",""))
    sdk=os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME")
    need(os.environ.get("RUNNER_OS")=="Linux" and os.environ.get("RUNNER_ARCH")=="X64"
         and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted"
         and platform.system()=="Linux" and platform.machine().lower() in ("x86_64","amd64"),
         "host_context_invalid")
    need(temp.is_absolute() and temp.is_dir() and not temp.is_symlink()
         and sdk and Path(sdk).is_dir() and not Path(sdk).is_symlink(),
         "runner_paths_invalid")
    temp_info=os.stat(temp,follow_symlinks=False)
    need(stat.S_ISDIR(temp_info.st_mode),"runner_paths_invalid")
    task_parent_identity=(temp_info.st_dev,temp_info.st_ino)
    set_phase("capacity_preflight")
    free=shutil.disk_usage(temp).free; sdkfree=shutil.disk_usage(sdk).free
    need(free>=16*1024**3 and sdkfree>=16*1024**3,"capacity_insufficient")
    need(temp.stat().st_dev==Path(sdk).stat().st_dev,"sdk_device_mismatch")
    task=None; task_identity=None; task_handle=None; task_parent_handle=None
    deadline=time.monotonic()+18*60; results=[]; acl=None; clean=True; result=None
    identity=root/APP/"lib/shop_build_identity.g.dart"
    identity_preimage=None; identity_identity=None; identity_digest=None
    try:
        set_phase("task_create")
        task_parent_handle=os.open(
            temp,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC)
        task_parent_handle_info=os.fstat(task_parent_handle)
        need(stat.S_ISDIR(task_parent_handle_info.st_mode) and
             (task_parent_handle_info.st_dev,task_parent_handle_info.st_ino)==
                 task_parent_identity and task_parent_handle_info.st_nlink>0,
             "task_parent_identity_invalid")
        task=Path(tempfile.mkdtemp(prefix="shop-first-sale-",dir=temp)); os.chmod(task,0o700)
        task_info=os.stat(task,follow_symlinks=False)
        need(stat.S_ISDIR(task_info.st_mode) and task_info.st_dev==temp_info.st_dev,
             "task_identity_invalid")
        task_identity=(task_info.st_dev,task_info.st_ino)
        task_handle=os.open(
            task.name,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW|os.O_CLOEXEC,
            dir_fd=task_parent_handle)
        task_handle_info=os.fstat(task_handle)
        need(stat.S_ISDIR(task_handle_info.st_mode) and
             (task_handle_info.st_dev,task_handle_info.st_ino)==task_identity,
             "task_identity_invalid")
        set_phase("task_environment")
        e=child_env(task,adb_server_port(os.environ.get("QA_RUN_ID"),"setup"))
        set_phase("flutter_version")
        fv=json.loads(run(["flutter","--version","--machine"],root,e,
                          bounded_time(deadline,15),True))
        need(fv.get("frameworkVersion")=="3.47.8","flutter_version")
        set_phase("dependency_resolution")
        before=file_sha(root/LOCK)
        run(["flutter","pub","get","--enforce-lockfile"],root/APP,e,
            bounded_time(deadline,180))
        deps=json.loads(run(["flutter","pub","deps","--json"],root/APP,e,
                            bounded_time(deadline,30),True))
        sdkdep=[p for p in deps.get("packages",[]) if p.get("name")=="integration_test"]
        need(len(sdkdep)==1 and sdkdep[0].get("source")=="sdk","integration_test_sdk")
        need(file_sha(root/LOCK)==before==lock,"lock_changed")
        set_phase("source_widget_preflight")
        run(["dart","format","--output=none","--set-exit-if-changed",
             str(TEST.relative_to(APP)),str(WIDGET_TEST.relative_to(APP)),
             str(CART_HEIGHT_TEST.relative_to(APP)),
             str(SHOP_TODAY.relative_to(APP))],
            root/APP,e,bounded_time(deadline,30),operation="dart_format_check")
        run(["flutter","test","--no-pub","test/widget_shell_test.dart",
             "--plain-name",
             "task rail keeps every destination reachable at the cash-dialog height",
             "--reporter","expanded","--timeout","60s"],
            root/APP,e,bounded_time(deadline,90),
            operation="flutter_task_rail_preflight")
        run(["flutter","test","--no-pub","test/cart_panel_constrained_height_test.dart",
             "--reporter","expanded","--timeout","60s"],
            root/APP,e,bounded_time(deadline,150),operation="flutter_cart_height_preflight")
        run(["flutter","test","--no-pub","test/widget_checkout_test.dart",
             "--plain-name","tablet first sale survives portrait to landscape in EN and MY",
             "--reporter","expanded","--timeout","60s"],
            root/APP,e,bounded_time(deadline,90),operation="flutter_widget_preflight")
        forbidden=("SUPABASE_URL","SUPABASE_PUBLISHABLE_KEY","SHOP_API_BASE_URL",
          "SHOP_CONNECTED_ORDERS_ENABLED","ORG_GRADLE_PROJECT_SHOP_ANDROID_KEYSTORE_PATH",
          "ORG_GRADLE_PROJECT_SHOP_ANDROID_KEY_ALIAS","ORG_GRADLE_PROJECT_SHOP_ANDROID_STORE_PASSWORD",
          "ORG_GRADLE_PROJECT_SHOP_ANDROID_KEY_PASSWORD")
        need(not any(os.environ.get(k) for k in forbidden),"external_capability_env_present")
        set_phase("identity_prepare")
        identity_preimage=capture_tracked_identity(root,identity)
        set_phase("identity_generate")
        run(["node",str(BUILD_IDENTITY_GENERATOR),"--platform","android",
             "--profile","synthetic_qa_v1"],root,e,bounded_time(deadline,30))
        need(identity.is_file() and not identity.is_symlink(),"qa_identity_missing")
        st=os.stat(identity,follow_symlinks=False)
        identity_identity=(st.st_dev,st.st_ino)
        identity_digest=file_sha(identity)
        set_phase("android_toolchain_validation")
        sdkroot=Path(sdk); adb=sdkroot/"platform-tools/adb"
        manager=sdkroot/"cmdline-tools/latest/bin/sdkmanager"
        avdm=sdkroot/"cmdline-tools/latest/bin/avdmanager"
        for path in (adb,manager,avdm,sdkroot/"platforms/android-35/source.properties",
                     sdkroot/"build-tools/36.0.0/source.properties"):
            need(path.exists() and not path.is_symlink(),"android_tool_missing")
        sdkmanager_version=run([str(manager),"--version"],root,e,
                               bounded_time(deadline,15),True).decode("ascii","replace").strip()
        need(sdkmanager_version and len(sdkmanager_version)<=80,
             "android_sdkmanager_version_invalid")
        set_phase("libpulse_query")
        raw_query=run(["dpkg-query","-W",PULSE_QUERY_FORMAT,"libpulse0:amd64"],
                      root,e,bounded_time(deadline,10),True,accepted=(0,1))
        state=libpulse_query_state(raw_query)
        if state!="installed_exact":
            need(state=="absent","libpulse_state_invalid")
            set_phase("libpulse_install")
            run(["sudo","-n","apt-get","update"],root,e,bounded_time(deadline,180))
            run(["sudo","-n","apt-get","install","-y","--no-install-recommends",
                 "--no-upgrade","--no-remove","libpulse0:amd64="+PULSE],
                root,e,bounded_time(deadline,180))
            verified=run(["dpkg-query","-W",PULSE_QUERY_FORMAT,"libpulse0:amd64"],root,e,
                         bounded_time(deadline,10),True)
            need(libpulse_query_state(verified)=="installed_exact",
                 "libpulse_postinstall_invalid")
        set_phase("emulator_install")
        emu=install_emulator(root,sdk,task,e,deadline)
        set_phase("image_manifest")
        official=verify_official_image_manifest(deadline)
        image=sdkroot/"system-images/android-35/default/x86_64"
        license_file=sdkroot/"licenses/android-sdk-license"
        set_phase("image_license")
        need(license_file.is_file() and not license_file.is_symlink(),
             "android_license_not_preaccepted")
        if image.exists() or image.is_symlink():
            need(image.is_dir() and not image.is_symlink() and
                 (image/"package.xml").is_file(),
                 "android_image_partial_or_conflicting")
        else:
            set_phase("image_install")
            run([str(manager),"--sdk_root="+str(sdk),"--channel=0","--install",IMAGE],
                root,e,bounded_time(deadline,300))
        set_phase("image_validation")
        installed=verify_installed_image(image,deadline)
        set_phase("post_sdk_capacity")
        need(shutil.disk_usage(temp).free>=8*1024**3,"capacity_after_sdk_setup")
        set_phase("kvm_admission")
        acl=ScopedKvm(root,task,e); acl.open()
        set_phase("acceleration_check")
        run([str(emu),"-accel-check"],root,e,bounded_time(deadline,15))
        for locale in locale_order:
            need(time.monotonic()<deadline,"job_budget")
            need(shutil.disk_usage(temp).free>=4*1024**3,"capacity_before_avd")
            results.append(run_locale(
                root,task,sdk,emu,adb,locale,deadline,locale_order,acl))
            acl.checkpoint(locale)
        need(file_sha(root/LOCK)==lock,"lock_changed")
        result={**source_identity_facts(root,head),"testSha256":TEST_SHA,"pubspecSha256":PUB_SHA,
          "lockSha256":lock,"flutterVersion":"3.47.8","dartVersion":fv.get("dartSdkVersion"),
          "sdkmanagerVersion":sdkmanager_version,"emulatorVersion":EMU_VERSION,
          "emulatorSha256":EMU_SHA,"emulatorRegisteredSdkPackage":True,
          "emulatorVendorFilesVerified":398,"systemImagePackage":IMAGE,
          "systemImageRevision":"2.0.0","systemImageManifestSha256":official["manifestSha256"],
          "systemImageArchiveSha256StaticPin":official["archiveSha256StaticPin"],
          "systemImageArchiveBytesStaticPin":official["archiveBytes"],
          "systemImageExpandedBytesStaticPin":IMAGE_EXPANDED_BYTES,
          "systemImageVerifiedVendorFiles":installed["verifiedVendorFiles"],
          "systemImageSha256":installed["systemImageSha256"],
          "generatedIdentitySha256":identity_digest,
          "widgetTestSha256":WIDGET_TEST_SHA,
          "enrollmentStoreTestSha256":ENROLLMENT_STORE_TEST_SHA,
          "mainSha256":MAIN_SHA,
          "printerServicesSha256":PRINTER_SERVICES_SHA,
          "recentSalesSha256":RECENT_SALES_SHA,
          "shopDatabaseSha256":SHOP_DATABASE_SHA,
          "workflowSha256":WORKFLOW_SHA,
          "nativeWorkflowSha256":NATIVE_WORKFLOW_SHA,
          "buildIdentityGeneratorSha256":BUILD_IDENTITY_GENERATOR_SHA,
          "sourceWidgetPreflightPassed":True,
          "runnerImageOS":os.environ.get("ImageOS","unknown"),
          "runnerImageVersion":os.environ.get("ImageVersion","unknown"),
          "freeBytesBefore":free,"sdkFreeBytesBefore":sdkfree,"kvmAccessVerified":True,
          "accelerationCheckPassed":True,"locales":results,"runProgress":dict(RUN_PROGRESS),
          "instrumentedTestOnly":True,"localeOrder":list(locale_order),
          "diagnosticOnly":locale_order==DIAGNOSTIC_LOCALE_ORDER}
    finally:
        primary_error=sys.exc_info()[1]
        try:
            if acl is not None: acl.close()
        except BaseException as cleanup_error:
            primary_error=record_cleanup_exception(
                primary_error,cleanup_error,"kvm_acl_close")
            clean=False
        uncertain_child=RUN_PROGRESS.get("ownedChildCleanupUncertain") is True
        if uncertain_child: clean=False
        if identity_preimage is not None and not uncertain_child:
            try:
                restore_tracked_identity(identity,identity_preimage,identity_identity,identity_digest)
            except BaseException as cleanup_error:
                primary_error=record_cleanup_exception(
                    primary_error,cleanup_error,"build_identity_restore")
                clean=False
        if task is not None:
            if owned_task_directory_cleanup_allowed():
                try:
                    cleanup_deadline=min(
                        deadline,time.monotonic()+TASK_DIRECTORY_CLEANUP_SECONDS)
                    RUN_PROGRESS["taskDirectoryCleanup"]=remove_owned_task_directory(
                        task,temp,task_handle,task_parent_handle,task_identity,
                        task_parent_identity,cleanup_deadline)
                except BaseException as cleanup_error:
                    primary_error=record_cleanup_exception(
                        primary_error,cleanup_error,"task_directory_retained")
                    residual=task_directory_owned_state(
                        task,temp,task_handle,task_identity,task_parent_identity)
                    RUN_PROGRESS["taskDirectoryCleanup"]=task_directory_retention_evidence(
                        residual,cleanup_error)
                    clean=False
            else:
                residual=task_directory_owned_state(
                    task,temp,task_handle,task_identity,task_parent_identity)
                RUN_PROGRESS["taskDirectoryCleanup"]=task_directory_retention_evidence(
                    residual,Refuse("task_directory_cleanup_prior_failure"))
                record_cleanup_failure("task_directory_retained")
                clean=False
        if task_handle is not None:
            try:
                os.close(task_handle)
                task_handle=None
            except BaseException as cleanup_error:
                primary_error=record_cleanup_exception(
                    primary_error,cleanup_error,"task_directory_handle_close")
                clean=False
        if task_parent_handle is not None:
            try:
                os.close(task_parent_handle)
                task_parent_handle=None
            except BaseException as cleanup_error:
                primary_error=record_cleanup_exception(
                    primary_error,cleanup_error,"task_parent_handle_close")
                clean=False
        if clean:
            try: need(git(root,"status","--porcelain","--untracked-files=all")=="",
                      "checkout_cleanup_unproven")
            except BaseException as cleanup_error:
                primary_error=record_cleanup_exception(
                    primary_error,cleanup_error,"checkout_clean_check")
                clean=False
        if not clean:
            if not RUN_PROGRESS.get("cleanupFailureStages"):
                record_cleanup_failure("unknown_cleanup")
            RUN_PROGRESS["cleanupProven"]=False
            raise cleanup_failure_refusal(primary_error) from None
        if not mark_cleanup_proven():
            raise cleanup_failure_refusal(primary_error) from None
    result["runProgress"]=dict(RUN_PROGRESS)
    result["cleanupProven"]=RUN_PROGRESS["cleanupProven"]
    result["testExecutionState"]="completed"
    result["osProcessRestartProven"]=acceptance_restart_summary_valid(
        locale_order,results,RUN_PROGRESS["cleanupProven"])
    if locale_order==ACCEPTANCE_LOCALE_ORDER:
        need(result["osProcessRestartProven"],"restart_summary_invalid")
    return result
def install_cancel_handlers():
    def cancel(signum,_frame):
        global CANCEL_PENDING
        if not CANCEL_PENDING:
            CANCEL_PENDING=True
            raise Refuse("runner_cancelled")
    signal.signal(signal.SIGTERM,cancel)
    signal.signal(signal.SIGINT,cancel)

def main():
    install_cancel_handlers()
    parser=argparse.ArgumentParser()
    group=parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--self-test",action="store_true")
    group.add_argument("--preflight-only",action="store_true")
    group.add_argument("--run",action="store_true")
    group.add_argument("--diagnose-locale-order",action="store_true")
    args=parser.parse_args()
    diagnostic=args.diagnose_locale_order
    if args.self_test:
        try: run_self_tests(); return 0
        except Exception:
            print(json.dumps({"schema":"supermega.first_sale_runner_offline.v1",
                              "status":"failed"},sort_keys=True,separators=(",",":")))
            return 3
    facts={}
    try:
        root=Path(__file__).resolve().parents[1]
        head=check_context(root); lock=check_source(root)
        if diagnostic:
            validate_diagnostic_event_binding(
                os.environ.get("QA_DIAGNOSTIC_BEFORE_SHA"),
                os.environ.get("QA_DIAGNOSTIC_AFTER_SHA"),head)
        facts={**source_identity_facts(root,head),
               "testSha256":TEST_SHA,"widgetTestSha256":WIDGET_TEST_SHA,
               "enrollmentStoreTestSha256":ENROLLMENT_STORE_TEST_SHA,
               "cartHeightTestSha256":CART_HEIGHT_TEST_SHA,
               "shopTodaySha256":SHOP_TODAY_SHA,
               "mainSha256":MAIN_SHA,
               "printerServicesSha256":PRINTER_SERVICES_SHA,
               "recentSalesSha256":RECENT_SALES_SHA,
               "shopDatabaseSha256":SHOP_DATABASE_SHA,
               "currentStatusSha256":CURRENT_STATUS_SHA,
               "workflowSha256":WORKFLOW_SHA,
               "nativeWorkflowSha256":NATIVE_WORKFLOW_SHA,
               "buildIdentityGeneratorSha256":BUILD_IDENTITY_GENERATOR_SHA,
               "pubspecSha256":PUB_SHA,"lockSha256":lock,
               "systemImagePackage":IMAGE,
               "systemImageManifestSha256":IMAGE_MANIFEST_SHA256,
               "systemImageArchiveSha256StaticPin":IMAGE_ARCHIVE_SHA256}
        if SOURCE_WIDGET_ONLY:
            facts["executionProfile"]="source_widget_only_v1"
        if args.preflight_only:
            output("preflight_passed",**facts)
        elif diagnostic:
            diagnostic_output("diagnostic_completed",
                **execute(root,head,lock,DIAGNOSTIC_LOCALE_ORDER))
        else:
            output("instrumented_test_passed",
                   **execute(root,head,lock,ACCEPTANCE_LOCALE_ORDER))
        return 0
    except Refuse as error:
        progress=dict(RUN_PROGRESS)
        facts["cleanupProven"]=progress.get("cleanupProven",False)
        if error.cleanup_failure_stages:
            progress["cleanupFailureStages"]=list(error.cleanup_failure_stages)
        if error.primary_failure is not None:
            facts["primaryFailure"]=error.primary_failure
        if error.child_failure is not None:
            facts["childFailure"]=error.child_failure
        if error.child_diagnostics is not None:
            facts["childDiagnostics"]=error.child_diagnostics
        locale_order=(DIAGNOSTIC_LOCALE_ORDER if diagnostic
                      else ACCEPTANCE_LOCALE_ORDER)
        progress["executionState"]=progress_execution_state(progress,locale_order)
        if diagnostic:
            diagnostic_output("diagnostic_blocked_or_failed",reason=str(error),
                              runProgress=progress,**facts)
        else:
            output("blocked_or_failed",reason=str(error),
                   runProgress=progress,**facts)
        return 3
    except Exception as error:
        progress=dict(RUN_PROGRESS)
        facts["cleanupProven"]=progress.get("cleanupProven",False)
        facts["internalFailure"]=internal_failure_evidence(error)
        locale_order=(DIAGNOSTIC_LOCALE_ORDER if diagnostic
                      else ACCEPTANCE_LOCALE_ORDER)
        progress["executionState"]=progress_execution_state(progress,locale_order)
        if diagnostic:
            diagnostic_output("diagnostic_blocked_or_failed",
                              reason="internal_failure",runProgress=progress,**facts)
        else:
            output("blocked_or_failed",reason="internal_failure",
                   runProgress=progress,**facts)
        return 3
if __name__=="__main__": sys.exit(main())
