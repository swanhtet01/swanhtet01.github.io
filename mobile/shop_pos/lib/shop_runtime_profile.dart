import 'shop_build_identity.g.dart';

enum ShopRuntimeProfile {
  production,
  localPilot,
  syntheticQa;

  static ShopRuntimeProfile resolve() =>
      ShopRuntimeConfiguration.fromEnvironment().profile;
}

class ShopRuntimeCapabilities {
  const ShopRuntimeCapabilities({
    required this.managedAuth,
    required this.correctionAuthorization,
    required this.cashMovementAuthorization,
    required this.connectedOrders,
    required this.connectedSite,
    required this.networkPrinter,
    required this.androidBluetoothPrinter,
    required this.camera,
    required this.gallery,
    required this.remoteImport,
    required this.externalFileSaving,
    required this.syntheticEvidence,
    required this.loopbackPrinter,
  });

  final bool managedAuth;
  final bool correctionAuthorization;
  final bool cashMovementAuthorization;
  final bool connectedOrders;

  /// Multi-device site coordination remains unavailable until the signed
  /// lease issuer, LAN coordinator, reconciliation service, and release gates
  /// are independently verified for one exact candidate.
  final bool connectedSite;
  final bool networkPrinter;
  final bool androidBluetoothPrinter;
  bool get receiptPrinter => networkPrinter || androidBluetoothPrinter;
  final bool camera;
  final bool gallery;
  final bool remoteImport;
  final bool externalFileSaving;
  final bool syntheticEvidence;
  final bool loopbackPrinter;

  static const production = ShopRuntimeCapabilities(
    managedAuth: true,
    correctionAuthorization: true,
    cashMovementAuthorization: false,
    connectedOrders: true,
    connectedSite: false,
    networkPrinter: true,
    androidBluetoothPrinter: true,
    camera: true,
    gallery: true,
    remoteImport: true,
    externalFileSaving: true,
    syntheticEvidence: false,
    loopbackPrinter: false,
  );

  static const localPilot = ShopRuntimeCapabilities(
    managedAuth: false,
    correctionAuthorization: false,
    cashMovementAuthorization: false,
    connectedOrders: false,
    connectedSite: false,
    networkPrinter: false,
    androidBluetoothPrinter: false,
    camera: false,
    gallery: false,
    remoteImport: false,
    externalFileSaving: false,
    syntheticEvidence: false,
    loopbackPrinter: false,
  );

  static const syntheticQa = ShopRuntimeCapabilities(
    managedAuth: false,
    correctionAuthorization: false,
    cashMovementAuthorization: false,
    connectedOrders: false,
    connectedSite: false,
    networkPrinter: false,
    androidBluetoothPrinter: false,
    camera: false,
    gallery: false,
    remoteImport: false,
    externalFileSaving: false,
    syntheticEvidence: true,
    loopbackPrinter: true,
  );

  /// Safe default for fixture-only widget construction. Real application
  /// routes receive capabilities from an already validated runtime scope.
  static const failClosed = ShopRuntimeCapabilities(
    managedAuth: false,
    correctionAuthorization: false,
    cashMovementAuthorization: false,
    connectedOrders: false,
    connectedSite: false,
    networkPrinter: false,
    androidBluetoothPrinter: false,
    camera: false,
    gallery: false,
    remoteImport: false,
    externalFileSaving: false,
    syntheticEvidence: false,
    loopbackPrinter: false,
  );
}

class ShopRuntimeConfiguration {
  const ShopRuntimeConfiguration._({
    required this.profile,
    required this.profileId,
    required this.platformIdentity,
    required this.capabilities,
  });

  static const localPilotRuntimeToken = 'local_pilot_v1';
  static const localPilotProfileId = 'local-pilot-v1';
  static const qaRuntimeToken = 'synthetic_qa_v1';
  static const qaProfileId = 'synthetic-qa-v1';
  static const localPilotPlatformIdentities = <String>{
    'dev.supermega.supermega_shop.localpilot',
  };
  static const qaPlatformIdentities = <String>{
    'dev.supermega.supermega_shop.qa',
    'dev.supermega.supermegaShop.qa',
    'dev.supermega.supermega_shop.qa.windows',
  };
  static const productionPlatformIdentities = <String>{
    'production-current',
    'dev.supermega.supermega_shop',
    'dev.supermega.supermegaShop',
    'dev.supermega.supermega_shop.windows',
  };

  final ShopRuntimeProfile profile;
  final String profileId;
  final String platformIdentity;
  final ShopRuntimeCapabilities capabilities;

  bool get isLocalPilot => profile == ShopRuntimeProfile.localPilot;
  bool get isSyntheticQa => profile == ShopRuntimeProfile.syntheticQa;

  factory ShopRuntimeConfiguration.fromEnvironment() =>
      ShopRuntimeConfiguration.resolve(
        runtimeProfile: const String.fromEnvironment(
          'SHOP_RUNTIME_PROFILE',
          defaultValue: shopBuildIdentityProfile,
        ),
        qaProfile: const String.fromEnvironment(
          'SHOP_QA_PROFILE_ID',
          defaultValue: shopBuildIdentityQaProfileId,
        ),
        buildIdentityProfile: shopBuildIdentityProfile,
        buildIdentityQaProfile: shopBuildIdentityQaProfileId,
        platformIdentity: shopBuildIdentityPlatformIdentity,
        supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
        supabaseKey: const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
        apiBaseUrl: const String.fromEnvironment('SHOP_API_BASE_URL'),
        connectedOrders: const bool.fromEnvironment(
          'SHOP_CONNECTED_ORDERS_ENABLED',
        ),
      );

  factory ShopRuntimeConfiguration.resolve({
    required String runtimeProfile,
    required String qaProfile,
    required String buildIdentityProfile,
    required String buildIdentityQaProfile,
    required String platformIdentity,
    String supabaseUrl = '',
    String supabaseKey = '',
    String apiBaseUrl = '',
    bool connectedOrders = false,
  }) {
    final runtime = runtimeProfile.trim();
    final profileId = qaProfile.trim();
    final buildProfile = buildIdentityProfile.trim();
    final buildQaProfile = buildIdentityQaProfile.trim();
    final identity = platformIdentity.trim();
    final exactProductionTuple =
        runtime == 'production' &&
        profileId.isEmpty &&
        buildProfile == 'production' &&
        buildQaProfile.isEmpty;

    if (exactProductionTuple) {
      if (!productionPlatformIdentities.contains(identity)) {
        throw StateError('shop_build_identity_unknown');
      }
      return ShopRuntimeConfiguration._(
        profile: ShopRuntimeProfile.production,
        profileId: '',
        platformIdentity: identity,
        capabilities: ShopRuntimeCapabilities.production,
      );
    }

    final exactLocalPilotTuple =
        runtime == localPilotRuntimeToken &&
        profileId == localPilotProfileId &&
        buildProfile == localPilotRuntimeToken &&
        buildQaProfile == localPilotProfileId &&
        localPilotPlatformIdentities.contains(identity);
    if (exactLocalPilotTuple) {
      if (supabaseUrl.trim().isNotEmpty ||
          supabaseKey.trim().isNotEmpty ||
          apiBaseUrl.trim().isNotEmpty ||
          connectedOrders) {
        throw StateError('shop_local_pilot_external_io_forbidden');
      }
      return ShopRuntimeConfiguration._(
        profile: ShopRuntimeProfile.localPilot,
        profileId: localPilotProfileId,
        platformIdentity: identity,
        capabilities: ShopRuntimeCapabilities.localPilot,
      );
    }

    final exactQaTuple =
        runtime == qaRuntimeToken &&
        profileId == qaProfileId &&
        buildProfile == qaRuntimeToken &&
        buildQaProfile == qaProfileId &&
        qaPlatformIdentities.contains(identity);
    if (!exactQaTuple) {
      throw StateError('shop_runtime_profile_unknown_or_partial');
    }

    if (supabaseUrl.trim().isNotEmpty ||
        supabaseKey.trim().isNotEmpty ||
        apiBaseUrl.trim().isNotEmpty ||
        connectedOrders) {
      throw StateError('shop_qa_external_io_forbidden');
    }
    return ShopRuntimeConfiguration._(
      profile: ShopRuntimeProfile.syntheticQa,
      profileId: qaProfileId,
      platformIdentity: identity,
      capabilities: ShopRuntimeCapabilities.syntheticQa,
    );
  }
}
