import 'dart:convert';

import 'package:drift/drift.dart';

import 'shop_cafe_order_contract.dart';
import 'shop_cafe_local_preparation_schema.dart';
import 'shop_cafe_kitchen_entitlement.dart';
import 'shop_connected_site_contracts.dart';
import 'shop_connected_stock_reservation.dart';
import 'shop_database.dart';
import 'shop_staff_authorization.dart';

class StoredCafeOrder {
  const StoredCafeOrder({
    required this.ticket,
    required this.state,
    required this.stateRevision,
    required this.totalMmk,
    required this.completedSaleId,
    required this.createdAtMillis,
    required this.updatedAtMillis,
    required this.kitchenDispatchLines,
    required this.kitchenStatusByLine,
    required this.localPreparationStatusByLine,
  });

  final CafeOrderTicket ticket;
  final String state;
  final int stateRevision;
  final int totalMmk;
  final String? completedSaleId;
  final int createdAtMillis;
  final int updatedAtMillis;
  final List<CafeKitchenDispatchLine> kitchenDispatchLines;
  final Map<String, String> kitchenStatusByLine;
  final Map<String, String> localPreparationStatusByLine;
}

/// A saved sale line prepared for display without changing its immutable
/// accounting or printer representation.
class CafeSavedReceiptLinePresentation {
  const CafeSavedReceiptLinePresentation({
    required this.receiptLine,
    required this.productName,
  });

  final ShopSaleReceiptLine receiptLine;
  final String productName;
}

/// A read-only Café receipt projection.
///
/// [verifiedCafeBinding] is true only when every persisted sale line matches
/// the immutable completed Café ticket. Otherwise the persisted receipt names
/// remain readable unchanged.
class CafeSavedReceiptPresentation {
  const CafeSavedReceiptPresentation({
    required this.receipt,
    required this.lines,
    required this.verifiedCafeBinding,
  });

  factory CafeSavedReceiptPresentation.persisted(ShopSaleReceipt receipt) =>
      CafeSavedReceiptPresentation(
        receipt: receipt,
        lines: [
          for (final line in receipt.lines)
            CafeSavedReceiptLinePresentation(
              receiptLine: line,
              productName: line.productName,
            ),
        ],
        verifiedCafeBinding: false,
      );

  final ShopSaleReceipt receipt;
  final List<CafeSavedReceiptLinePresentation> lines;
  final bool verifiedCafeBinding;
}

class CafeOrderSplitReversalCandidate {
  const CafeOrderSplitReversalCandidate({
    required this.splitEvent,
    required this.source,
    required this.destination,
  });

  final CafeOrderSplitEvent splitEvent;
  final StoredCafeOrder source;
  final StoredCafeOrder destination;
}

/// A cashier-recoverable stock conflict found while completing a cafe order.
///
/// The order remains open and the surrounding transaction records no sale,
/// stock movement, payment, or outbox effect.
class ShopCafeInsufficientStockException extends ShopStockUnavailableException {
  const ShopCafeInsufficientStockException({
    required super.productName,
    required super.available,
    required super.requiredQuantity,
  });
}

/// A routed kitchen/bar line cannot change after preparation has started.
///
/// Cancelling the unpaid order remains available and preserves its dispatch
/// history, but the started line itself must stay immutable so its preparation
/// status cannot be mistaken for a changed quantity or recipe.
class ShopCafeStartedKitchenLineException implements Exception {
  const ShopCafeStartedKitchenLineException();
}

class ShopCafeConnectedConflictException implements Exception {
  const ShopCafeConnectedConflictException(this.code);

  final String code;
}

class ShopConnectedCafeProjectionContext {
  const ShopConnectedCafeProjectionContext({
    required this.commandId,
    required this.tenantId,
    required this.siteId,
    required this.actorId,
    required this.deviceId,
    required this.aggregateId,
    required this.capability,
    required this.commandType,
    required this.eventType,
    required this.auditAction,
    required this.commandDigest,
  });

  final String commandId;
  final String tenantId;
  final String siteId;
  final String actorId;
  final String deviceId;
  final String aggregateId;
  final ShopStaffCapability capability;
  final String commandType;
  final String eventType;
  final String auditAction;
  final String commandDigest;
}

/// Device-local café persistence and cash completion.
///
/// This is not a split-tender, printer, or cross-device contract.
/// Basic local orders and table labels remain available without kitchen
/// routing. Routed kitchen/bar snapshots require the injected entitlement at
/// the transactional store boundary. Whole unrouted line instances can be
/// separated into two local bills that are completed as distinct sales. An
/// injected, already-authenticated connected stock reservation can be adopted
/// atomically by cash completion while connected mode remains default-off.
class ShopCafeOrderStore {
  ShopCafeOrderStore(
    this.database, {
    DateTime Function()? clock,
    this.kitchenEntitlement = const ShopCafeKitchenEntitlementUnavailable(),
    this.staffAuthorizer = const ShopStaffCommandAuthorizationUnavailable(),
    this.staffActorId,
  }) : _clock = clock ?? DateTime.now;

  final ShopDatabase database;
  final DateTime Function() _clock;
  final ShopCafeKitchenEntitlement kitchenEntitlement;
  final ShopStaffCommandAuthorizer staffAuthorizer;
  final String? staffActorId;

  Future<StoredCafeOrder?> read(String orderId) async {
    final clean = _operationId(orderId, 'order');
    final row = await database
        .customSelect(
          'SELECT * FROM shop_cafe_orders WHERE id = ?',
          variables: [Variable<String>(clean)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    final order = await _projectCancellation(_fromRow(row));
    return _attachKitchenDispatch(order);
  }

  /// Re-reads an exact saved receipt and applies locale only at the view edge.
  ///
  /// This never parses or rewrites the persisted bilingual receipt name. A
  /// missing, legacy, or mismatched Café ticket falls back to that immutable
  /// name instead of asserting a localized binding that was not proven.
  Future<CafeSavedReceiptPresentation?> readSavedReceiptPresentation(
    String saleId, {
    required bool myanmar,
  }) async {
    final receipt = await database.readSavedSaleReceipt(saleId);
    if (receipt == null) return null;
    final completedRows = await database
        .customSelect(
          "SELECT ticket_json, completed_sale_id FROM shop_cafe_orders "
          "WHERE state = 'completed' AND completed_sale_id = ? LIMIT 2",
          variables: [Variable<String>(receipt.id)],
        )
        .get();
    if (completedRows.length != 1) {
      return CafeSavedReceiptPresentation.persisted(receipt);
    }
    try {
      final row = completedRows.single;
      return _presentCafeSavedReceipt(
        receipt: receipt,
        ticket: CafeOrderTicket.fromJson(
          jsonDecode(row.read<String>('ticket_json')),
        ),
        completedSaleId: row.readNullable<String>('completed_sale_id'),
        myanmar: myanmar,
      );
    } on Object {
      return CafeSavedReceiptPresentation.persisted(receipt);
    }
  }

  Future<List<StoredCafeOrder>> readActive() async {
    final rows = await database
        .customSelect(
          "SELECT * FROM shop_cafe_orders WHERE state IN ('open', 'held') "
          'AND NOT EXISTS (SELECT 1 FROM shop_cafe_order_cancellations '
          'WHERE order_id = shop_cafe_orders.id) '
          'ORDER BY updated_at_millis DESC, id',
        )
        .get();
    final statusEvents = await _readKitchenStatusEvents();
    final statusEventsByOrder = <String, List<CafeKitchenStatusEvent>>{};
    for (final event in statusEvents) {
      statusEventsByOrder.putIfAbsent(event.orderId, () => []).add(event);
    }
    final localEvents = await _readLocalPreparationEvents();
    final localEventsByOrder = <String, List<CafeLocalPreparationEvent>>{};
    for (final event in localEvents) {
      localEventsByOrder.putIfAbsent(event.orderId, () => []).add(event);
    }
    final orders = [for (final row in rows) _fromRow(row)];
    return Future.wait([
      for (final order in orders)
        _attachKitchenDispatch(
          order,
          statusEvents: statusEventsByOrder[order.ticket.id] ?? const [],
          localPreparationEvents:
              localEventsByOrder[order.ticket.id] ?? const [],
        ),
    ]);
  }

  Future<List<StoredCafeOrder>> readPreparationQueue() async {
    final rows = await database
        .customSelect(
          "SELECT * FROM shop_cafe_orders WHERE state IN ('open', 'held', 'completed') "
          'AND NOT EXISTS (SELECT 1 FROM shop_cafe_order_cancellations '
          'WHERE order_id = shop_cafe_orders.id) '
          'ORDER BY updated_at_millis DESC, id',
        )
        .get();
    final statusEvents = await _readKitchenStatusEvents();
    final statusEventsByOrder = <String, List<CafeKitchenStatusEvent>>{};
    for (final event in statusEvents) {
      statusEventsByOrder.putIfAbsent(event.orderId, () => []).add(event);
    }
    final localEvents = await _readLocalPreparationEvents();
    final localEventsByOrder = <String, List<CafeLocalPreparationEvent>>{};
    for (final event in localEvents) {
      localEventsByOrder.putIfAbsent(event.orderId, () => []).add(event);
    }
    final historicalCompletedRows = await database
        .customSelect(
          'SELECT order_id FROM '
          '$shopCafeLocalPreparationBaselineTableV45',
        )
        .get();
    final historicalCompletedOrderIds = {
      for (final row in historicalCompletedRows) row.read<String>('order_id'),
    };
    final orders = [for (final row in rows) _fromRow(row)];
    final queue = <StoredCafeOrder>[];
    for (final order in orders) {
      final attached = await _attachKitchenDispatch(
        order,
        statusEvents: statusEventsByOrder[order.ticket.id] ?? const [],
        localPreparationEvents: localEventsByOrder[order.ticket.id] ?? const [],
      );
      if (attached.state != 'completed') {
        queue.add(attached);
        continue;
      }
      if (historicalCompletedOrderIds.contains(attached.ticket.id)) {
        continue;
      }
      final preparationComplete = attached.ticket.lines.every(
        (line) =>
            (line.hasPreparationRoute
                ? attached.kitchenStatusByLine[line.id]
                : attached.localPreparationStatusByLine[line.id]) ==
            'served_local',
      );
      if (preparationComplete) continue;
      if (await _hasVerifiedPaidReceipt(attached)) {
        queue.add(attached);
      }
    }
    return List.unmodifiable(queue);
  }

  Future<bool> _hasVerifiedPaidReceipt(StoredCafeOrder order) async {
    final saleId = order.completedSaleId;
    if (order.state != 'completed' || saleId == null) return false;
    final presentation = await readSavedReceiptPresentation(
      saleId,
      myanmar: false,
    );
    final receipt = presentation?.receipt;
    return presentation != null &&
        presentation.verifiedCafeBinding &&
        receipt!.id == saleId &&
        receipt.operationId == saleId &&
        receipt.paymentMethod == 'cash' &&
        receipt.reversal == null;
  }

  Future<StoredCafeOrder> applyCommand(
    CafeOrderCommand command,
    Map<String, CafeModifierSnapshot> modifierCatalog,
  ) => _applyCommand(command, modifierCatalog, authorizeLocal: true);

  Future<StoredCafeOrder> applyConnectedCommandProjection(
    CafeOrderCommand command,
    Map<String, CafeModifierSnapshot> modifierCatalog,
    ShopConnectedCafeProjectionContext context,
  ) async {
    await _requireConnectedProjection(context);
    if (context.capability != ShopStaffCapability.cafeOrderWrite ||
        context.commandType != 'cafe.order.put.v1' ||
        context.eventType != 'shop.cafe_order.put.v1' ||
        context.auditAction != 'shop.cafe_order.put' ||
        command.id != context.commandId ||
        command.ticketId != context.aggregateId) {
      throw StateError('Connected café order projection is not authorized.');
    }
    return _applyCommand(command, modifierCatalog, authorizeLocal: false);
  }

  Future<StoredCafeOrder> _applyCommand(
    CafeOrderCommand command,
    Map<String, CafeModifierSnapshot> modifierCatalog, {
    required bool authorizeLocal,
  }) => database.transaction(() async {
    if (authorizeLocal) {
      await database.authorizeManagedStaffCommand(
        authorizer: staffAuthorizer,
        capability: ShopStaffCapability.cafeOrderWrite,
        commandId: command.id,
        expectedVersion: command.expectedVersion,
        claimedActorId: staffActorId,
      );
    }
    if (command.lines.any((line) => line.hasPreparationRoute)) {
      kitchenEntitlement.requireKitchenDispatch(
        orderId: command.ticketId,
        commandId: command.id,
      );
    }
    final priorRow = await database
        .customSelect(
          'SELECT * FROM shop_cafe_orders WHERE id = ?',
          variables: [Variable<String>(command.ticketId)],
        )
        .getSingleOrNull();
    final prior = priorRow == null ? null : _fromRow(priorRow);
    if (prior != null) {
      final cancellation = await database
          .customSelect(
            'SELECT 1 FROM shop_cafe_order_cancellations WHERE order_id = ?',
            variables: [Variable<String>(prior.ticket.id)],
          )
          .getSingleOrNull();
      if (cancellation != null) {
        if (!authorizeLocal) {
          throw const ShopCafeConnectedConflictException(
            'cafe_order_cancelled',
          );
        }
        throw StateError('A cancelled café order is immutable.');
      }
      if (prior.state == 'completed') {
        if (!authorizeLocal) {
          throw const ShopCafeConnectedConflictException(
            'cafe_order_completed',
          );
        }
        throw StateError('A completed café order is immutable.');
      }
    }
    late final CafeOrderTicket ticket;
    try {
      ticket = applyCafeOrderCommand(prior?.ticket, command, modifierCatalog);
    } on FormatException {
      if (!authorizeLocal) {
        throw const ShopCafeConnectedConflictException(
          'cafe_order_version_or_payload_conflict',
        );
      }
      rethrow;
    }
    if (identical(ticket, prior?.ticket)) return _attachKitchenDispatch(prior!);
    if (prior != null) {
      try {
        await _requireStartedKitchenLinesUnchanged(prior, ticket);
      } on ShopCafeStartedKitchenLineException {
        if (!authorizeLocal) {
          throw const ShopCafeConnectedConflictException(
            'cafe_started_line_immutable',
          );
        }
        rethrow;
      }
    }
    await _requireCurrentProducts(ticket, connectedProjection: !authorizeLocal);
    final now = _now();
    final json = jsonEncode(ticket.toJson());
    final total = _ticketTotal(ticket);
    if (prior != null) {
      await _ensureLegacyDispatchBoundary(
        prior.ticket,
        now,
        connectedProjection: !authorizeLocal,
      );
    }
    final dispatch = await _nextKitchenDispatchLines(
      ticket,
      connectedProjection: !authorizeLocal,
    );
    if (prior == null) {
      await database.customInsert(
        'INSERT INTO shop_cafe_orders '
        '(id, state, state_revision, ticket_version, ticket_json, total_mmk, '
        'last_command_id, last_command_fingerprint, created_at_millis, '
        'updated_at_millis) VALUES (?, ?, 0, ?, ?, ?, ?, ?, ?, ?)',
        variables: [
          Variable<String>(ticket.id),
          const Variable<String>('open'),
          Variable<int>(ticket.version),
          Variable<String>(json),
          Variable<int>(total),
          Variable<String>(ticket.lastCommandId),
          Variable<String>(ticket.lastCommandFingerprint),
          Variable<int>(now),
          Variable<int>(now),
        ],
      );
    } else {
      await database.customUpdate(
        'UPDATE shop_cafe_orders SET ticket_version = ?, ticket_json = ?, '
        'total_mmk = ?, last_command_id = ?, last_command_fingerprint = ?, '
        'updated_at_millis = ? WHERE id = ?',
        variables: [
          Variable<int>(ticket.version),
          Variable<String>(json),
          Variable<int>(total),
          Variable<String>(ticket.lastCommandId),
          Variable<String>(ticket.lastCommandFingerprint),
          Variable<int>(now),
          Variable<String>(ticket.id),
        ],
      );
    }
    await database.customInsert(
      'INSERT INTO shop_sync_outbox '
      '(operation_id, event_type, payload_json, state, created_at_millis) '
      "VALUES (?, 'shop.cafe_kitchen_dispatch.recorded.v1', ?, 'pending', ?)",
      variables: [
        Variable<String>(cafeKitchenDispatchOperationId(ticket)),
        Variable<String>(
          jsonEncode(
            cafeKitchenDispatchPayload(
              ticket,
              dispatch.lines,
              dispatch.historyStartVersion,
            ),
          ),
        ),
        Variable<int>(now),
      ],
    );
    return (await read(ticket.id))!;
  });

  Future<StoredCafeOrder> hold({
    required String orderId,
    required String operationId,
    required int expectedStateRevision,
  }) => _transition(
    orderId: orderId,
    operationId: operationId,
    expectedStateRevision: expectedStateRevision,
    fromState: 'open',
    toState: 'held',
  );

  Future<StoredCafeOrder> resume({
    required String orderId,
    required String operationId,
    required int expectedStateRevision,
  }) => _transition(
    orderId: orderId,
    operationId: operationId,
    expectedStateRevision: expectedStateRevision,
    fromState: 'held',
    toState: 'open',
  );

  Future<StoredCafeOrder> _transition({
    required String orderId,
    required String operationId,
    required int expectedStateRevision,
    required String fromState,
    required String toState,
    ShopConnectedCafeProjectionContext? connectedContext,
  }) => database.transaction(() async {
    final cleanOrderId = _operationId(orderId, 'order');
    final cleanOperationId = _operationId(operationId, 'operation');
    if (expectedStateRevision < 0) {
      throw ArgumentError('Café order revision is invalid.');
    }
    if (connectedContext == null) {
      await database.authorizeManagedStaffCommand(
        authorizer: staffAuthorizer,
        capability: ShopStaffCapability.cafeOrderWrite,
        commandId: cleanOperationId,
        expectedVersion: expectedStateRevision,
        claimedActorId: staffActorId,
      );
    } else {
      await _requireConnectedProjection(connectedContext);
      if (connectedContext.capability != ShopStaffCapability.cafeOrderWrite ||
          connectedContext.commandType != 'cafe.order.state.v1' ||
          connectedContext.eventType != 'shop.cafe_order.state.v1' ||
          connectedContext.auditAction != 'shop.cafe_order.state' ||
          connectedContext.commandId != cleanOperationId ||
          connectedContext.aggregateId != cleanOrderId) {
        throw StateError('Connected café state projection is not authorized.');
      }
    }
    final fingerprint = cafeOrderStateFingerprint(
      operationId: cleanOperationId,
      orderId: cleanOrderId,
      expectedStateRevision: expectedStateRevision,
      fromState: fromState,
      toState: toState,
    );
    final replay = await database
        .customSelect(
          'SELECT request_fingerprint FROM shop_cafe_order_state_events '
          'WHERE operation_id = ?',
          variables: [Variable<String>(cleanOperationId)],
        )
        .getSingleOrNull();
    if (replay != null) {
      if (replay.read<String>('request_fingerprint') != fingerprint) {
        throw StateError('A café operation ID was reused differently.');
      }
      return (await read(cleanOrderId))!;
    }
    final order = await read(cleanOrderId);
    if (order == null ||
        order.state != fromState ||
        order.stateRevision != expectedStateRevision) {
      if (connectedContext != null) {
        throw const ShopCafeConnectedConflictException(
          'cafe_order_state_version_conflict',
        );
      }
      throw StateError('The café order changed. Refresh and try again.');
    }
    final now = _now();
    await _ensureLegacyDispatchBoundary(
      order.ticket,
      now,
      allowUntrackedLegacyCompletion: true,
      connectedProjection: connectedContext != null,
    );
    await _insertStateEvent(
      operationId: cleanOperationId,
      orderId: cleanOrderId,
      fingerprint: fingerprint,
      fromState: fromState,
      toState: toState,
      expectedRevision: expectedStateRevision,
      saleId: null,
      now: now,
    );
    await database.customUpdate(
      'UPDATE shop_cafe_orders SET state = ?, state_revision = ?, '
      'last_state_operation_id = ?, last_state_fingerprint = ?, '
      'updated_at_millis = ? WHERE id = ?',
      variables: [
        Variable<String>(toState),
        Variable<int>(expectedStateRevision + 1),
        Variable<String>(cleanOperationId),
        Variable<String>(fingerprint),
        Variable<int>(now),
        Variable<String>(cleanOrderId),
      ],
    );
    return (await read(cleanOrderId))!;
  });

  Future<StoredCafeOrder> transitionConnected({
    required String orderId,
    required String operationId,
    required int expectedStateRevision,
    required String fromState,
    required String toState,
    required ShopConnectedCafeProjectionContext context,
  }) => _transition(
    orderId: orderId,
    operationId: operationId,
    expectedStateRevision: expectedStateRevision,
    fromState: fromState,
    toState: toState,
    connectedContext: context,
  );

  /// Cancels an unpaid device-local order while preserving its ticket and
  /// kitchen dispatch history as immutable audit evidence.
  ///
  /// This does not claim that a separate kitchen device or printer stopped.
  Future<StoredCafeOrder> cancel({
    required String orderId,
    required String operationId,
    required int expectedStateRevision,
  }) => _cancel(
    orderId: orderId,
    operationId: operationId,
    expectedStateRevision: expectedStateRevision,
  );

  Future<StoredCafeOrder> cancelConnected({
    required String orderId,
    required String operationId,
    required int expectedStateRevision,
    required ShopConnectedCafeProjectionContext context,
  }) => _cancel(
    orderId: orderId,
    operationId: operationId,
    expectedStateRevision: expectedStateRevision,
    connectedContext: context,
  );

  Future<StoredCafeOrder> _cancel({
    required String orderId,
    required String operationId,
    required int expectedStateRevision,
    ShopConnectedCafeProjectionContext? connectedContext,
  }) => database.transaction(() async {
    final cleanOrderId = _operationId(orderId, 'order');
    final cleanOperationId = _operationId(operationId, 'operation');
    if (expectedStateRevision < 0) {
      throw ArgumentError('Café order revision is invalid.');
    }
    if (connectedContext == null) {
      await database.authorizeManagedStaffCommand(
        authorizer: staffAuthorizer,
        capability: ShopStaffCapability.cafeOrderWrite,
        commandId: cleanOperationId,
        expectedVersion: expectedStateRevision,
        claimedActorId: staffActorId,
      );
    } else {
      await _requireConnectedProjection(connectedContext);
      if (connectedContext.capability != ShopStaffCapability.cafeOrderWrite ||
          connectedContext.commandType != 'cafe.order.cancel.v1' ||
          connectedContext.eventType != 'shop.cafe_order.cancel.v1' ||
          connectedContext.auditAction != 'shop.cafe_order.cancel' ||
          connectedContext.commandId != cleanOperationId ||
          connectedContext.aggregateId != cleanOrderId) {
        throw StateError(
          'Connected café cancellation projection is not authorized.',
        );
      }
    }
    final orderRow = await database
        .customSelect(
          'SELECT * FROM shop_cafe_orders WHERE id = ?',
          variables: [Variable<String>(cleanOrderId)],
        )
        .getSingleOrNull();
    if (orderRow == null) {
      if (connectedContext != null) {
        throw const ShopCafeConnectedConflictException('cafe_order_missing');
      }
      throw StateError('The café order changed. Refresh and try again.');
    }
    final order = _fromRow(orderRow);
    final fingerprint = cafeOrderCancellationFingerprint(
      operationId: cleanOperationId,
      orderId: cleanOrderId,
      ticketVersion: order.ticket.version,
      ticketFingerprint: order.ticket.lastCommandFingerprint,
      stateRevision: expectedStateRevision,
      fromState: order.state,
    );
    final replay = await database
        .customSelect(
          'SELECT order_id, request_fingerprint '
          'FROM shop_cafe_order_cancellations WHERE operation_id = ?',
          variables: [Variable<String>(cleanOperationId)],
        )
        .getSingleOrNull();
    if (replay != null) {
      if (replay.read<String>('order_id') != cleanOrderId ||
          replay.read<String>('request_fingerprint') != fingerprint) {
        throw StateError('A café cancellation ID was reused differently.');
      }
      return (await read(cleanOrderId))!;
    }
    final priorCancellation = await database
        .customSelect(
          'SELECT operation_id FROM shop_cafe_order_cancellations '
          'WHERE order_id = ?',
          variables: [Variable<String>(cleanOrderId)],
        )
        .getSingleOrNull();
    if (priorCancellation != null) {
      if (connectedContext != null) {
        throw const ShopCafeConnectedConflictException('cafe_order_cancelled');
      }
      throw StateError('This café order was already cancelled.');
    }
    if ((order.state != 'open' && order.state != 'held') ||
        order.stateRevision != expectedStateRevision) {
      if (connectedContext != null) {
        throw const ShopCafeConnectedConflictException(
          'cafe_order_state_version_conflict',
        );
      }
      throw StateError('The café order changed. Refresh and try again.');
    }
    final now = _now();
    await _ensureLegacyDispatchBoundary(
      order.ticket,
      now,
      allowUntrackedLegacyCompletion: true,
      connectedProjection: connectedContext != null,
    );
    await database.customInsert(
      'INSERT INTO shop_cafe_order_cancellations '
      '(operation_id, order_id, request_fingerprint, from_state, '
      'expected_state_revision, ticket_version, ticket_fingerprint, '
      'created_at_millis) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      variables: [
        Variable<String>(cleanOperationId),
        Variable<String>(cleanOrderId),
        Variable<String>(fingerprint),
        Variable<String>(order.state),
        Variable<int>(expectedStateRevision),
        Variable<int>(order.ticket.version),
        Variable<String>(order.ticket.lastCommandFingerprint),
        Variable<int>(now),
      ],
    );
    await database.customInsert(
      'INSERT INTO shop_sync_outbox '
      '(operation_id, event_type, payload_json, state, created_at_millis) '
      "VALUES (?, 'shop.cafe_order.cancelled.v1', ?, 'pending', ?)",
      variables: [
        Variable<String>(cleanOperationId),
        Variable<String>(
          jsonEncode(
            cafeOrderCancellationPayload(
              operationId: cleanOperationId,
              ticket: order.ticket,
              fromState: order.state,
              stateRevision: expectedStateRevision,
              createdAtMillis: now,
            ),
          ),
        ),
        Variable<int>(now),
      ],
    );
    return (await read(cleanOrderId))!;
  });

  /// Advances one device-local kitchen/bar ticket through its preparation
  /// states. The append-only outbox record is audit/sync intent only; it does
  /// not claim that another device, kitchen display, or printer received it.
  Future<StoredCafeOrder> advanceKitchenStatus({
    required String orderId,
    required String lineId,
    required String operationId,
    required int expectedTicketVersion,
    required String expectedStatus,
  }) => _advanceKitchenStatus(
    orderId: orderId,
    lineId: lineId,
    operationId: operationId,
    expectedTicketVersion: expectedTicketVersion,
    expectedStatus: expectedStatus,
  );

  Future<bool> localPreparationAllowed() async =>
      await database
          .customSelect(
            'SELECT 1 FROM shop_connected_scope_binding '
            'WHERE singleton = 1',
          )
          .getSingleOrNull() ==
      null;

  Future<void> _requireLocalPreparationAllowed() async {
    if (!await localPreparationAllowed()) {
      throw StateError(
        'Local café preparation is unavailable in a connected scope.',
      );
    }
  }

  /// Advances one ordinary single-counter Café line without creating a
  /// connected command, kitchen dispatch, or sync-outbox record.
  Future<StoredCafeOrder> advanceLocalPreparationStatus({
    required String orderId,
    required String lineId,
    required String operationId,
    required int expectedTicketVersion,
    required String expectedStatus,
  }) => database.transaction(() async {
    final cleanOrderId = _operationId(orderId, 'order');
    final cleanLineId = _operationId(lineId, 'line');
    final cleanOperationId = _operationId(operationId, 'operation');
    final targetStatus = cafeLocalPreparationNextState(expectedStatus);
    if (targetStatus == null) {
      throw StateError('This counter item is already served.');
    }

    // Connected scope has no authority for this device-local append-only
    // workflow. Reject before staff authorization, replay, or mutation.
    await _requireLocalPreparationAllowed();
    final historicalBaseline = await database
        .customSelect(
          'SELECT 1 FROM $shopCafeLocalPreparationBaselineTableV45 '
          'WHERE order_id = ?',
          variables: [Variable<String>(cleanOrderId)],
        )
        .getSingleOrNull();
    if (historicalBaseline != null) {
      throw StateError('Historical paid café preparation is already closed.');
    }
    await database.authorizeManagedStaffCommand(
      authorizer: staffAuthorizer,
      capability: ShopStaffCapability.cafeKitchenStatus,
      commandId: cleanOperationId,
      expectedVersion: expectedTicketVersion,
      claimedActorId: staffActorId,
    );

    final replayRow = await database
        .customSelect(
          'SELECT * FROM $shopCafeLocalPreparationTableV45 '
          'WHERE operation_id = ?',
          variables: [Variable<String>(cleanOperationId)],
        )
        .getSingleOrNull();
    if (replayRow != null) {
      final replay = CafeLocalPreparationEvent.fromStorageRow(replayRow.data);
      if (!replay.matches(
        expectedOperationId: cleanOperationId,
        expectedOrderId: cleanOrderId,
        expectedLineId: cleanLineId,
        expectedTicketVersion: expectedTicketVersion,
        expectedFromState: expectedStatus,
      )) {
        throw StateError(
          'A local preparation operation ID was reused differently.',
        );
      }
      return (await read(cleanOrderId))!;
    }

    final order = await read(cleanOrderId);
    if (order == null || order.ticket.version != expectedTicketVersion) {
      throw StateError('The café order changed. Refresh and try again.');
    }
    if (order.state == 'completed') {
      if (!await _hasVerifiedPaidReceipt(order)) {
        throw StateError(
          'The paid café receipt could not be verified. Refresh and review it.',
        );
      }
    } else if (order.state != 'open' && order.state != 'held') {
      throw StateError('The café order changed. Refresh and try again.');
    }
    final line = order.ticket.lines
        .where((item) => item.id == cleanLineId && !item.hasPreparationRoute)
        .singleOrNull;
    if (line == null ||
        order.localPreparationStatusByLine[cleanLineId] != expectedStatus) {
      throw StateError(
        'The local preparation status changed. Refresh and try again.',
      );
    }

    final event = CafeLocalPreparationEvent(
      operationId: cleanOperationId,
      orderId: cleanOrderId,
      lineId: cleanLineId,
      ticket: order.ticket,
      sequence: cafeLocalPreparationNextSequence(expectedStatus),
      fromState: expectedStatus,
      toState: targetStatus,
      createdAtMillis: _now(),
    );
    await database.customInsert(
      'INSERT INTO $shopCafeLocalPreparationTableV45 '
      '(operation_id, order_id, line_id, ticket_version, '
      'ticket_fingerprint, ticket_json, sequence, from_state, to_state, '
      'created_at_millis) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      variables: [
        Variable<String>(event.operationId),
        Variable<String>(event.orderId),
        Variable<String>(event.lineId),
        Variable<int>(event.ticketVersion),
        Variable<String>(event.ticketFingerprint),
        Variable<String>(event.ticketJson),
        Variable<int>(event.sequence),
        Variable<String>(event.fromState),
        Variable<String>(event.toState),
        Variable<int>(event.createdAtMillis),
      ],
    );
    return (await read(cleanOrderId))!;
  });

  Future<StoredCafeOrder> advanceKitchenStatusConnected({
    required String orderId,
    required String lineId,
    required String operationId,
    required int expectedTicketVersion,
    required String expectedStatus,
    required ShopConnectedCafeProjectionContext context,
  }) => _advanceKitchenStatus(
    orderId: orderId,
    lineId: lineId,
    operationId: operationId,
    expectedTicketVersion: expectedTicketVersion,
    expectedStatus: expectedStatus,
    connectedContext: context,
  );

  Future<StoredCafeOrder> _advanceKitchenStatus({
    required String orderId,
    required String lineId,
    required String operationId,
    required int expectedTicketVersion,
    required String expectedStatus,
    ShopConnectedCafeProjectionContext? connectedContext,
  }) => database.transaction(() async {
    final cleanOrderId = _operationId(orderId, 'order');
    final cleanLineId = _operationId(lineId, 'line');
    final cleanOperationId = _operationId(operationId, 'operation');
    final targetStatus = cafeKitchenNextState(expectedStatus);
    if (targetStatus == null) {
      throw StateError('This kitchen ticket is already served.');
    }
    if (connectedContext == null) {
      await database.authorizeManagedStaffCommand(
        authorizer: staffAuthorizer,
        capability: ShopStaffCapability.cafeKitchenStatus,
        commandId: cleanOperationId,
        expectedVersion: expectedTicketVersion,
        claimedActorId: staffActorId,
      );
    } else {
      await _requireConnectedProjection(connectedContext);
      if (connectedContext.capability !=
              ShopStaffCapability.cafeKitchenStatus ||
          connectedContext.commandType != 'cafe.kitchen.status.v1' ||
          connectedContext.eventType != 'shop.cafe_kitchen.status.v1' ||
          connectedContext.auditAction != 'shop.cafe_kitchen.status' ||
          connectedContext.commandId != cleanOperationId ||
          connectedContext.aggregateId != cleanOrderId) {
        throw StateError(
          'Connected café kitchen projection is not authorized.',
        );
      }
    }
    final replayRow = await database
        .customSelect(
          'SELECT event_type, payload_json FROM shop_sync_outbox '
          'WHERE operation_id = ?',
          variables: [Variable<String>(cleanOperationId)],
        )
        .getSingleOrNull();
    if (replayRow != null) {
      if (replayRow.read<String>('event_type') != cafeKitchenStatusEventType) {
        throw StateError('This kitchen status ID is already in use.');
      }
      final replay = CafeKitchenStatusEvent.fromJson(
        jsonDecode(replayRow.read<String>('payload_json')),
      );
      if (replay.orderId != cleanOrderId ||
          replay.lineId != cleanLineId ||
          replay.ticketVersion != expectedTicketVersion ||
          replay.fromState != expectedStatus ||
          replay.toState != targetStatus) {
        throw StateError('A kitchen status ID was reused differently.');
      }
      return (await read(cleanOrderId))!;
    }
    final order = await read(cleanOrderId);
    if (order == null || order.ticket.version != expectedTicketVersion) {
      if (connectedContext != null) {
        throw const ShopCafeConnectedConflictException(
          'cafe_kitchen_order_version_conflict',
        );
      }
      throw StateError('The café order changed. Refresh and try again.');
    }
    if (order.state == 'completed') {
      if (!await _hasVerifiedPaidReceipt(order)) {
        if (connectedContext != null) {
          throw const ShopCafeConnectedConflictException(
            'cafe_kitchen_order_version_conflict',
          );
        }
        throw StateError(
          'The paid café receipt could not be verified. Refresh and review it.',
        );
      }
    } else if (order.state != 'open' && order.state != 'held') {
      if (connectedContext != null) {
        throw const ShopCafeConnectedConflictException(
          'cafe_kitchen_order_version_conflict',
        );
      }
      throw StateError('The café order changed. Refresh and try again.');
    }
    final line = order.ticket.lines
        .where((item) => item.id == cleanLineId && item.hasPreparationRoute)
        .singleOrNull;
    if (line == null) {
      if (connectedContext != null) {
        throw const ShopCafeConnectedConflictException(
          'cafe_kitchen_line_unavailable',
        );
      }
      throw StateError('This kitchen ticket is no longer available.');
    }
    final dispatch = order.kitchenDispatchLines
        .where((item) => item.lineId == cleanLineId)
        .singleOrNull;
    if (dispatch == null ||
        order.kitchenStatusByLine[cleanLineId] != expectedStatus) {
      if (connectedContext != null) {
        throw const ShopCafeConnectedConflictException(
          'cafe_kitchen_status_conflict',
        );
      }
      throw StateError('The kitchen status changed. Refresh and try again.');
    }
    final sequence = cafeKitchenNextSequence(expectedStatus);
    final now = _now();
    final event = CafeKitchenStatusEvent(
      operationId: cleanOperationId,
      orderId: cleanOrderId,
      ticketVersion: order.ticket.version,
      ticketFingerprint: order.ticket.lastCommandFingerprint,
      lineId: cleanLineId,
      kitchenTicketId: dispatch.ticketId,
      preparationStation: dispatch.preparationStation,
      sequence: sequence,
      fromState: expectedStatus,
      toState: targetStatus,
      createdAtMillis: now,
    );
    await database.customInsert(
      'INSERT INTO shop_sync_outbox '
      '(operation_id, event_type, payload_json, state, created_at_millis) '
      'VALUES (?, ?, ?, ?, ?)',
      variables: [
        Variable<String>(cleanOperationId),
        const Variable<String>(cafeKitchenStatusEventType),
        Variable<String>(jsonEncode(event.toJson())),
        const Variable<String>('pending'),
        Variable<int>(now),
      ],
    );
    return (await read(cleanOrderId))!;
  });

  /// Splits whole line instances from one unrouted device-local order into a
  /// second order so each can be completed as a separate cash sale.
  ///
  /// Routed kitchen/bar tickets are deliberately rejected because their
  /// immutable identity is bound to the original order. This is not partial
  /// quantity, split tender, mixed payment, or cross-device bill splitting.
  Future<({StoredCafeOrder source, StoredCafeOrder destination})>
  splitLocalBill({
    required String sourceOrderId,
    required String destinationOrderId,
    required String operationId,
    required int expectedTicketVersion,
    required int expectedStateRevision,
    required List<String> movedLineIds,
  }) => _splitLocalBill(
    sourceOrderId: sourceOrderId,
    destinationOrderId: destinationOrderId,
    operationId: operationId,
    expectedTicketVersion: expectedTicketVersion,
    expectedStateRevision: expectedStateRevision,
    movedLineIds: movedLineIds,
  );

  /// Splits explicit whole-unit quantities from unrouted device-local lines.
  ///
  /// The same immutable line snapshot is retained on both bills when only part
  /// of its integer quantity moves. It does not allocate tax, split a tender,
  /// move routed kitchen/bar tickets, or coordinate another device.
  Future<({StoredCafeOrder source, StoredCafeOrder destination})>
  splitLocalBillQuantities({
    required String sourceOrderId,
    required String destinationOrderId,
    required String operationId,
    required int expectedTicketVersion,
    required int expectedStateRevision,
    required Map<String, int> movedLineQuantities,
  }) => _splitLocalBill(
    sourceOrderId: sourceOrderId,
    destinationOrderId: destinationOrderId,
    operationId: operationId,
    expectedTicketVersion: expectedTicketVersion,
    expectedStateRevision: expectedStateRevision,
    movedLineQuantities: movedLineQuantities,
  );

  Future<({StoredCafeOrder source, StoredCafeOrder destination})>
  _splitLocalBill({
    required String sourceOrderId,
    required String destinationOrderId,
    required String operationId,
    required int expectedTicketVersion,
    required int expectedStateRevision,
    List<String>? movedLineIds,
    Map<String, int>? movedLineQuantities,
  }) => database.transaction(() async {
    final quantitySplit = movedLineQuantities != null;
    final cleanSourceId = _operationId(sourceOrderId, 'source order');
    final cleanDestinationId = _operationId(
      destinationOrderId,
      'destination order',
    );
    final cleanOperationId = _operationId(operationId, 'split operation');
    final cleanMovedLineIds = <String>[
      for (final lineId in movedLineIds ?? const <String>[])
        _operationId(lineId, 'line'),
    ];
    final cleanMovedLineQuantities = <String, int>{
      for (final entry
          in (movedLineQuantities ?? const <String, int>{}).entries)
        _operationId(entry.key, 'line'): entry.value,
    };
    if ((movedLineIds?.length ?? 0) != cleanMovedLineIds.length ||
        (movedLineQuantities?.length ?? 0) != cleanMovedLineQuantities.length ||
        (quantitySplit
            ? cleanMovedLineIds.isNotEmpty || cleanMovedLineQuantities.isEmpty
            : cleanMovedLineQuantities.isNotEmpty ||
                  cleanMovedLineIds.isEmpty ||
                  cleanMovedLineIds.toSet().length !=
                      cleanMovedLineIds.length)) {
      throw ArgumentError('Choose whole units for a new café bill.');
    }
    await database.authorizeManagedStaffCommand(
      authorizer: staffAuthorizer,
      capability: ShopStaffCapability.cafeOrderWrite,
      commandId: cleanOperationId,
      expectedVersion: expectedTicketVersion,
      claimedActorId: staffActorId,
    );
    final replayRow = await database
        .customSelect(
          'SELECT event_type, payload_json FROM shop_sync_outbox '
          'WHERE operation_id = ?',
          variables: [Variable<String>(cleanOperationId)],
        )
        .getSingleOrNull();
    if (replayRow != null) {
      if (!{
        cafeOrderSplitEventType,
        cafeOrderQuantitySplitEventType,
      }.contains(replayRow.read<String>('event_type'))) {
        throw StateError('This café split ID is already in use.');
      }
      final replay = CafeOrderSplitEvent.fromJson(
        jsonDecode(replayRow.read<String>('payload_json')),
      );
      if (replayRow.read<String>('event_type') != replay.eventType ||
          replay.movesQuantities != quantitySplit ||
          replay.sourceOrderId != cleanSourceId ||
          replay.destinationOrderId != cleanDestinationId ||
          replay.expectedTicketVersion != expectedTicketVersion ||
          replay.expectedStateRevision != expectedStateRevision ||
          (quantitySplit
              ? !_sameQuantities(
                  replay.movedLineQuantities,
                  cleanMovedLineQuantities,
                )
              : !_sameStrings(replay.movedLineIds, cleanMovedLineIds))) {
        throw StateError('A café split ID was reused differently.');
      }
      final source = await read(cleanSourceId);
      final destination = await read(cleanDestinationId);
      if (source == null || destination == null) {
        throw StateError('The split café orders are missing.');
      }
      return (source: source, destination: destination);
    }
    if (cleanSourceId == cleanDestinationId) {
      throw ArgumentError('Choose distinct café items and a new bill.');
    }
    final source = await read(cleanSourceId);
    if (source == null ||
        source.state != 'open' ||
        source.ticket.version != expectedTicketVersion ||
        source.stateRevision != expectedStateRevision) {
      throw StateError('The café order changed. Refresh and review it.');
    }
    if (source.ticket.lines.any((line) => line.hasPreparationRoute)) {
      throw StateError(
        'Routed kitchen tickets cannot move to a different local bill.',
      );
    }
    final sourceStateRows = await database
        .customSelect(
          'SELECT request_fingerprint, resulting_state_revision '
          'FROM shop_cafe_order_state_events WHERE order_id = ? '
          'ORDER BY resulting_state_revision',
          variables: [Variable<String>(cleanSourceId)],
        )
        .get();
    if (sourceStateRows.length != expectedStateRevision ||
        sourceStateRows.indexed.any(
          (entry) =>
              entry.$2.read<int>('resulting_state_revision') != entry.$1 + 1,
        )) {
      throw StateError('The café order state history is incomplete.');
    }
    final sourceStateEventFingerprints = [
      for (final row in sourceStateRows)
        row.read<String>('request_fingerprint'),
    ];
    if (await read(cleanDestinationId) != null) {
      throw StateError('The destination café bill already exists.');
    }
    final sourceIds = source.ticket.lines.map((line) => line.id).toSet();
    late final List<CafeOrderLine> remainingLines;
    late final List<CafeOrderLine> destinationLines;
    late final Map<String, int> orderedMovedLineQuantities;
    if (quantitySplit) {
      if (!sourceIds.containsAll(cleanMovedLineQuantities.keys)) {
        throw ArgumentError('Choose quantities from this café bill.');
      }
      orderedMovedLineQuantities = {
        for (final line in source.ticket.lines)
          if (cleanMovedLineQuantities.containsKey(line.id))
            line.id: cleanMovedLineQuantities[line.id]!,
      };
      var movedUnits = 0;
      var sourceUnits = 0;
      for (final line in source.ticket.lines) {
        sourceUnits += line.quantity;
        final moved = orderedMovedLineQuantities[line.id] ?? 0;
        if (orderedMovedLineQuantities.containsKey(line.id) &&
            (moved < 1 || moved > line.quantity)) {
          throw ArgumentError('Choose available whole units only.');
        }
        movedUnits += moved;
      }
      if (movedUnits < 1 || movedUnits >= sourceUnits) {
        throw ArgumentError('Keep at least one whole unit on each café bill.');
      }
      remainingLines = [
        for (final line in source.ticket.lines)
          if ((orderedMovedLineQuantities[line.id] ?? 0) < line.quantity)
            line.copyWithQuantity(
              line.quantity - (orderedMovedLineQuantities[line.id] ?? 0),
            ),
      ];
      destinationLines = [
        for (final line in source.ticket.lines)
          if ((orderedMovedLineQuantities[line.id] ?? 0) > 0)
            line.copyWithQuantity(orderedMovedLineQuantities[line.id]!),
      ];
    } else {
      orderedMovedLineQuantities = const {};
      final movedIds = cleanMovedLineIds.toSet();
      if (!sourceIds.containsAll(movedIds) ||
          movedIds.length >= source.ticket.lines.length) {
        throw ArgumentError('Keep at least one item on each café bill.');
      }
      remainingLines = [
        for (final line in source.ticket.lines)
          if (!movedIds.contains(line.id)) line,
      ];
      destinationLines = [
        for (final line in source.ticket.lines)
          if (movedIds.contains(line.id)) line,
      ];
    }
    final modifierCatalog = <String, CafeModifierSnapshot>{};
    for (final line in source.ticket.lines) {
      for (final modifier in line.modifiers) {
        final prior = modifierCatalog[modifier.key];
        if (prior != null &&
            jsonEncode(prior.toJson()) != jsonEncode(modifier.toJson())) {
          throw StateError('The saved café modifier catalog is inconsistent.');
        }
        modifierCatalog[modifier.key] = modifier;
      }
    }
    final sourceResult = await applyCommand(
      CafeOrderCommand(
        id: cafeOrderSplitCommandId(
          cleanOperationId,
          'source',
          expectedStateRevision: expectedStateRevision,
        ),
        ticketId: cleanSourceId,
        expectedVersion: expectedTicketVersion,
        lines: remainingLines,
        serviceContext: source.ticket.serviceContext,
      ),
      modifierCatalog,
    );
    final destinationResult = await applyCommand(
      CafeOrderCommand(
        id: cafeOrderSplitCommandId(
          cleanOperationId,
          'destination',
          expectedStateRevision: expectedStateRevision,
        ),
        ticketId: cleanDestinationId,
        expectedVersion: 0,
        lines: destinationLines,
        serviceContext: source.ticket.serviceContext,
      ),
      modifierCatalog,
    );
    final now = _now();
    final event = CafeOrderSplitEvent(
      operationId: cleanOperationId,
      sourceOrderId: cleanSourceId,
      destinationOrderId: cleanDestinationId,
      expectedTicketVersion: expectedTicketVersion,
      expectedStateRevision: expectedStateRevision,
      sourceBeforeTicket: source.ticket,
      sourceResultTicket: sourceResult.ticket,
      destinationResultTicket: destinationResult.ticket,
      movedLineIds: quantitySplit ? const [] : cleanMovedLineIds,
      movedLineQuantities: orderedMovedLineQuantities,
      sourceStateEventFingerprints: sourceStateEventFingerprints,
      createdAtMillis: now,
    );
    await database.customInsert(
      'INSERT INTO shop_sync_outbox '
      '(operation_id, event_type, payload_json, state, created_at_millis) '
      'VALUES (?, ?, ?, ?, ?)',
      variables: [
        Variable<String>(cleanOperationId),
        Variable<String>(event.eventType),
        Variable<String>(jsonEncode(event.toJson())),
        const Variable<String>('pending'),
        Variable<int>(now),
      ],
    );
    return (source: sourceResult, destination: destinationResult);
  });

  /// Returns exact, unchanged split pairs that can be recombined safely.
  ///
  /// This does not discover arbitrary bills to merge. A pair is eligible only
  /// while both unpaid local results still equal one recorded split event.
  Future<List<CafeOrderSplitReversalCandidate>>
  readSplitReversalCandidates() async {
    final events = await _readSplitEvents();
    final candidates = <CafeOrderSplitReversalCandidate>[];
    for (final event in events.reversed) {
      final source = await read(event.sourceOrderId);
      final destination = await read(event.destinationOrderId);
      if (source != null &&
          destination != null &&
          _splitReversalEligible(event, source, destination)) {
        candidates.add(
          CafeOrderSplitReversalCandidate(
            splitEvent: event,
            source: source,
            destination: destination,
          ),
        );
      }
    }
    return List.unmodifiable(candidates);
  }

  /// Restores the exact original local ticket from one recorded split and
  /// tombstones its unchanged destination as a linked cancellation.
  ///
  /// No sale, payment, stock, shift, receipt, routed kitchen ticket, or remote
  /// device effect is created. Arbitrary bill merging remains unsupported.
  Future<({StoredCafeOrder source, StoredCafeOrder destination})>
  reverseLocalSplit({
    required String splitOperationId,
    required String operationId,
    required int expectedSourceTicketVersion,
    required int expectedSourceStateRevision,
    required int expectedDestinationTicketVersion,
    required int expectedDestinationStateRevision,
  }) => database.transaction(() async {
    final cleanSplitOperationId = _operationId(
      splitOperationId,
      'original split operation',
    );
    final cleanOperationId = _operationId(
      operationId,
      'split reversal operation',
    );
    await database.authorizeManagedStaffCommand(
      authorizer: staffAuthorizer,
      capability: ShopStaffCapability.cafeOrderWrite,
      commandId: cleanOperationId,
      expectedVersion: expectedSourceTicketVersion,
      claimedActorId: staffActorId,
    );
    final replayRow = await database
        .customSelect(
          'SELECT event_type, payload_json FROM shop_sync_outbox '
          'WHERE operation_id = ?',
          variables: [Variable<String>(cleanOperationId)],
        )
        .getSingleOrNull();
    if (replayRow != null) {
      if (replayRow.read<String>('event_type') !=
          cafeOrderSplitReversalEventType) {
        throw StateError('This café undo ID is already in use.');
      }
      final replay = CafeOrderSplitReversalEvent.fromJson(
        jsonDecode(replayRow.read<String>('payload_json')),
      );
      if (replay.splitOperationId != cleanSplitOperationId ||
          replay.expectedSourceTicketVersion != expectedSourceTicketVersion ||
          replay.expectedSourceStateRevision != expectedSourceStateRevision ||
          replay.expectedDestinationTicketVersion !=
              expectedDestinationTicketVersion ||
          replay.expectedDestinationStateRevision !=
              expectedDestinationStateRevision) {
        throw StateError('A café undo ID was reused differently.');
      }
      final source = await read(replay.sourceOrderId);
      final destination = await read(replay.destinationOrderId);
      if (source == null ||
          destination == null ||
          destination.state != 'cancelled') {
        throw StateError('The recombined café bills are incomplete.');
      }
      return (source: source, destination: destination);
    }
    final splitRow = await database
        .customSelect(
          'SELECT event_type, payload_json FROM shop_sync_outbox '
          'WHERE operation_id = ?',
          variables: [Variable<String>(cleanSplitOperationId)],
        )
        .getSingleOrNull();
    if (splitRow == null ||
        !{
          cafeOrderSplitEventType,
          cafeOrderQuantitySplitEventType,
        }.contains(splitRow.read<String>('event_type'))) {
      throw StateError('The original café split evidence is unavailable.');
    }
    final split = CafeOrderSplitEvent.fromJson(
      jsonDecode(splitRow.read<String>('payload_json')),
    );
    if (split.eventType != splitRow.read<String>('event_type') ||
        split.operationId != cleanSplitOperationId) {
      throw StateError('The original café split evidence is invalid.');
    }
    final source = await read(split.sourceOrderId);
    final destination = await read(split.destinationOrderId);
    if (source == null ||
        destination == null ||
        source.ticket.version != expectedSourceTicketVersion ||
        source.stateRevision != expectedSourceStateRevision ||
        destination.ticket.version != expectedDestinationTicketVersion ||
        destination.stateRevision != expectedDestinationStateRevision ||
        !_splitReversalEligible(split, source, destination)) {
      throw StateError(
        'These split bills changed. Keep them separate and review them.',
      );
    }
    final sourceCommandId = cafeOrderSplitReversalCommandId(
      cleanOperationId,
      'source',
      expectedSourceStateRevision: expectedSourceStateRevision,
      expectedDestinationStateRevision: expectedDestinationStateRevision,
    );
    final destinationCancellationId = cafeOrderSplitReversalCommandId(
      cleanOperationId,
      'destination-cancel',
      expectedSourceStateRevision: expectedSourceStateRevision,
      expectedDestinationStateRevision: expectedDestinationStateRevision,
    );
    final modifierCatalog = <String, CafeModifierSnapshot>{};
    for (final line in split.sourceBeforeTicket.lines) {
      for (final modifier in line.modifiers) {
        final prior = modifierCatalog[modifier.key];
        if (prior != null &&
            jsonEncode(prior.toJson()) != jsonEncode(modifier.toJson())) {
          throw StateError('The saved café modifier catalog is inconsistent.');
        }
        modifierCatalog[modifier.key] = modifier;
      }
    }
    final restoredSource = await applyCommand(
      CafeOrderCommand(
        id: sourceCommandId,
        ticketId: split.sourceOrderId,
        expectedVersion: expectedSourceTicketVersion,
        lines: split.sourceBeforeTicket.lines,
        serviceContext: split.sourceBeforeTicket.serviceContext,
      ),
      modifierCatalog,
    );
    final cancelledDestination = await cancel(
      orderId: split.destinationOrderId,
      operationId: destinationCancellationId,
      expectedStateRevision: expectedDestinationStateRevision,
    );
    final now = _now();
    final cancellationFingerprint = cafeOrderCancellationFingerprint(
      operationId: destinationCancellationId,
      orderId: split.destinationOrderId,
      ticketVersion: expectedDestinationTicketVersion,
      ticketFingerprint: split.destinationResultTicket.lastCommandFingerprint,
      stateRevision: expectedDestinationStateRevision,
      fromState: 'open',
    );
    final event = CafeOrderSplitReversalEvent(
      operationId: cleanOperationId,
      splitOperationId: cleanSplitOperationId,
      sourceOrderId: split.sourceOrderId,
      destinationOrderId: split.destinationOrderId,
      expectedSourceTicketVersion: expectedSourceTicketVersion,
      expectedSourceStateRevision: expectedSourceStateRevision,
      expectedDestinationTicketVersion: expectedDestinationTicketVersion,
      expectedDestinationStateRevision: expectedDestinationStateRevision,
      splitEvent: split,
      restoredSourceTicket: restoredSource.ticket,
      destinationCancellationOperationId: destinationCancellationId,
      destinationCancellationFingerprint: cancellationFingerprint,
      createdAtMillis: now,
    );
    await database.customInsert(
      'INSERT INTO shop_sync_outbox '
      '(operation_id, event_type, payload_json, state, created_at_millis) '
      'VALUES (?, ?, ?, ?, ?)',
      variables: [
        Variable<String>(cleanOperationId),
        const Variable<String>(cafeOrderSplitReversalEventType),
        Variable<String>(jsonEncode(event.toJson())),
        const Variable<String>('pending'),
        Variable<int>(now),
      ],
    );
    return (source: restoredSource, destination: cancelledDestination);
  });

  Future<ShopSaleReceipt> completeCash({
    required String orderId,
    required String operationId,
    required int expectedTicketVersion,
    required int expectedStateRevision,
    int? cashTenderedMmk,
    bool requirePendingCashCheckout = false,
    ConnectedStockReservationV1? connectedStockReservation,
    ShopConnectedSiteCoordinatorTimeAuthority connectedTimeAuthority =
        const ShopConnectedSiteTimeUnavailable(),
  }) => database.transaction(() async {
    final cleanOrderId = _operationId(orderId, 'order');
    final cleanOperationId = _operationId(operationId, 'operation');
    await database.authorizeManagedStaffCommand(
      authorizer: staffAuthorizer,
      capability: ShopStaffCapability.cafeCashComplete,
      commandId: cleanOperationId,
      expectedVersion: expectedStateRevision,
      claimedActorId: staffActorId,
    );
    final order = await read(cleanOrderId);
    final fingerprint = cafeOrderCashSaleFingerprint(
      operationId: cleanOperationId,
      orderId: cleanOrderId,
      ticketVersion: expectedTicketVersion,
      stateRevision: expectedStateRevision,
      cashTenderedMmk: cashTenderedMmk,
    );
    final replay = await database
        .customSelect(
          'SELECT request_fingerprint, sale_id FROM shop_cafe_order_state_events '
          'WHERE operation_id = ?',
          variables: [Variable<String>(cleanOperationId)],
        )
        .getSingleOrNull();
    if (replay != null) {
      if (replay.read<String>('request_fingerprint') != fingerprint ||
          replay.readNullable<String>('sale_id') != cleanOperationId) {
        throw StateError('A café sale operation ID was reused differently.');
      }
      await database.requireConnectedStockReservationSaleReplay(
        saleId: cleanOperationId,
        saleCommandId: cleanOperationId,
        saleRequestFingerprint: fingerprint,
        reservation: connectedStockReservation,
      );
      return _receipt(cleanOperationId);
    }
    if (requirePendingCashCheckout) {
      await database.requirePendingCashCheckout(
        operationId: cleanOperationId,
        checkoutKind: 'cafe',
        subjectId: cleanOrderId,
      );
      await database.requireConnectedTenderReservationBindingForSale(
        operationId: cleanOperationId,
        tenderKind: 'cash',
        reservation: connectedStockReservation,
      );
    }
    if (order == null ||
        order.state != 'open' ||
        order.ticket.version != expectedTicketVersion ||
        order.stateRevision != expectedStateRevision) {
      throw StateError('The café order changed. Refresh and review it.');
    }
    if (cashTenderedMmk != null &&
        (cashTenderedMmk < order.totalMmk ||
            cashTenderedMmk > 200000000000000)) {
      throw StateError('Cash received is less than the café total.');
    }
    final pendingWallet = await database
        .customSelect(
          "SELECT 1 FROM shop_wallet_checkout_intents WHERE state = 'pending' LIMIT 1",
        )
        .getSingleOrNull();
    if (pendingWallet != null) {
      throw StateError('Finish or cancel the pending wallet payment first.');
    }
    final priorSale = await database
        .customSelect(
          'SELECT request_fingerprint FROM shop_sales WHERE operation_id = ?',
          variables: [Variable<String>(cleanOperationId)],
        )
        .getSingleOrNull();
    if (priorSale != null) {
      throw StateError('This sale operation ID is already in use.');
    }
    final activeShift = await database.readOpenCashShift();
    if (activeShift != null) {
      final review = await database.readCashShiftReview(activeShift.id);
      final grossBefore =
          activeShift.openingFloatMmk +
          review.cashSalesTotalMmk +
          review.cashInTotalMmk;
      if (order.totalMmk > 200000000000000 - grossBefore) {
        throw StateError('Close this cash shift before another cash sale.');
      }
    }
    final requiredStock = <String, int>{};
    for (final line in order.ticket.lines) {
      requiredStock.update(
        line.productId,
        (quantity) => quantity + line.quantity,
        ifAbsent: () => line.quantity,
      );
    }
    final connectedNow = connectedStockReservation == null
        ? null
        : await database.validateConnectedStockReservationForSale(
            reservation: connectedStockReservation,
            operationId: cleanOperationId,
            workflowType: ConnectedStockWorkflowType.cafeOrder,
            capability: ShopStaffCapability.cafeOrderWrite,
            subjectId: cleanOrderId,
            productQuantities: requiredStock,
            timeAuthority: connectedTimeAuthority,
          );
    final stockByProduct =
        <String, ({String name, int onHand, int reservedByOther})>{};
    for (final requirement in requiredStock.entries) {
      final product = await database
          .customSelect(
            'SELECT name, on_hand FROM shop_products WHERE id = ?',
            variables: [Variable<String>(requirement.key)],
          )
          .getSingleOrNull();
      if (product == null) {
        throw StateError('A café product is no longer available.');
      }
      final reservedByOther = await database.readReservedStockQuantity(
        requirement.key,
        excludingConnectedReservationId:
            connectedStockReservation?.reservationId,
        excludingPendingCashOperationId: requirePendingCashCheckout
            ? cleanOperationId
            : null,
      );
      final onHand = product.read<int>('on_hand');
      final stock = (
        name: product.read<String>('name'),
        onHand: onHand,
        reservedByOther: reservedByOther,
      );
      stockByProduct[requirement.key] = stock;
      final available = onHand - reservedByOther;
      if (available < requirement.value) {
        throw ShopCafeInsufficientStockException(
          productName: stock.name,
          available: available < 0 ? 0 : available,
          requiredQuantity: requirement.value,
        );
      }
    }
    final now = _now();
    await _ensureLegacyDispatchBoundary(
      order.ticket,
      now,
      allowUntrackedLegacyCompletion: true,
    );
    await database.customInsert(
      'INSERT INTO shop_sales '
      '(id, operation_id, request_fingerprint, total_mmk, payment_method, '
      'cash_tendered_mmk, created_at_millis) VALUES (?, ?, ?, ?, ?, ?, ?)',
      variables: [
        Variable<String>(cleanOperationId),
        Variable<String>(cleanOperationId),
        Variable<String>(fingerprint),
        Variable<int>(order.totalMmk),
        const Variable<String>('cash'),
        Variable<int>(cashTenderedMmk),
        Variable<int>(now),
      ],
    );
    if (activeShift != null) {
      await database.customInsert(
        'INSERT INTO shop_cash_shift_sales (sale_id, shift_id) VALUES (?, ?)',
        variables: [
          Variable<String>(cleanOperationId),
          Variable<String>(activeShift.id),
        ],
      );
    }
    final eventLines = <Map<String, Object>>[];
    for (final line in order.ticket.lines) {
      final product = stockByProduct[line.productId]!;
      final requiredOnHand = line.quantity + product.reservedByOther;
      final changed = await database.customUpdate(
        'UPDATE shop_products SET on_hand = on_hand - ?, '
        'updated_at_millis = ? WHERE id = ? AND on_hand >= ?',
        variables: [
          Variable<int>(line.quantity),
          Variable<int>(now),
          Variable<String>(line.productId),
          Variable<int>(requiredOnHand),
        ],
      );
      if (changed != 1) {
        final current = await database
            .customSelect(
              'SELECT on_hand FROM shop_products WHERE id = ?',
              variables: [Variable<String>(line.productId)],
            )
            .getSingleOrNull();
        final currentAvailable = current == null
            ? 0
            : current.read<int>('on_hand') - product.reservedByOther;
        throw ShopCafeInsufficientStockException(
          productName: product.name,
          available: currentAvailable < 0 ? 0 : currentAvailable,
          requiredQuantity: requiredStock[line.productId]!,
        );
      }
      final unit = _lineUnit(line);
      final displayName = _receiptName(line.productName ?? product.name, line);
      final saleLineId = '$cleanOperationId:${line.id}';
      await database.customInsert(
        'INSERT INTO shop_sale_lines '
        '(id, sale_id, product_id, product_name, unit_price_mmk, quantity, '
        'line_total_mmk) VALUES (?, ?, ?, ?, ?, ?, ?)',
        variables: [
          Variable<String>(saleLineId),
          Variable<String>(cleanOperationId),
          Variable<String>(line.productId),
          Variable<String>(displayName),
          Variable<int>(unit),
          Variable<int>(line.quantity),
          Variable<int>(unit * line.quantity),
        ],
      );
      await database.customInsert(
        'INSERT INTO shop_stock_movements '
        '(id, sale_id, product_id, quantity_delta, reason, created_at_millis) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        variables: [
          Variable<String>('$cleanOperationId:${line.id}:cafe-sale'),
          Variable<String>(cleanOperationId),
          Variable<String>(line.productId),
          Variable<int>(-line.quantity),
          const Variable<String>('cafe_cash_sale'),
          Variable<int>(now),
        ],
      );
      final dispatchLine = line.hasPreparationRoute
          ? order.kitchenDispatchLines.singleWhere(
              (item) => item.lineId == line.id,
            )
          : null;
      eventLines.add({
        'lineId': line.id,
        'productId': line.productId,
        'productName': displayName,
        'quantity': line.quantity,
        'unitPriceMmk': unit,
        'lineTotalMmk': unit * line.quantity,
        'remark': line.remark,
        if (dispatchLine != null) ...{
          'preparationStation': dispatchLine.preparationStation,
          'kitchenTicketId': dispatchLine.ticketId,
          'kitchenTicketSequence': dispatchLine.sequence,
        },
        'modifiers': [for (final item in line.modifiers) item.toJson()],
      });
    }
    await database.customInsert(
      'INSERT INTO shop_sync_outbox '
      '(operation_id, event_type, payload_json, state, created_at_millis) '
      "VALUES (?, 'shop.cafe_cash_sale.completed.v1', ?, 'pending', ?)",
      variables: [
        Variable<String>(cleanOperationId),
        Variable<String>(
          jsonEncode({
            'saleId': cleanOperationId,
            'cafeOrderId': cleanOrderId,
            'ticketVersion': order.ticket.version,
            'totalMmk': order.totalMmk,
            'paymentMethod': 'cash',
            if (cashTenderedMmk != null) ...{
              'cashTenderedMmk': cashTenderedMmk,
              'cashChangeMmk': cashTenderedMmk - order.totalMmk,
            },
            'createdAtMillis': now,
            if (activeShift != null) 'shiftId': activeShift.id,
            if (order.ticket.serviceContext != null)
              'serviceContext': order.ticket.serviceContext!.toJson(),
            'lines': eventLines,
          }),
        ),
        Variable<int>(now),
      ],
    );
    await _insertStateEvent(
      operationId: cleanOperationId,
      orderId: cleanOrderId,
      fingerprint: fingerprint,
      fromState: 'open',
      toState: 'completed',
      expectedRevision: expectedStateRevision,
      saleId: cleanOperationId,
      now: now,
    );
    if (connectedStockReservation != null) {
      await database.commitConnectedStockReservationForSale(
        reservation: connectedStockReservation,
        saleId: cleanOperationId,
        saleCommandId: cleanOperationId,
        saleCommandDigest: connectedSiteSha256({
          'operationId': cleanOperationId,
          'requestFingerprint': fingerprint,
        }),
        workflowType: ConnectedStockWorkflowType.cafeOrder,
        capability: ShopStaffCapability.cafeOrderWrite,
        subjectId: cleanOrderId,
        productQuantities: requiredStock,
        validatedNowMillis: connectedNow!,
      );
    }
    if (requirePendingCashCheckout) {
      await database.consumePendingCashCheckout(
        operationId: cleanOperationId,
        checkoutKind: 'cafe',
        subjectId: cleanOrderId,
      );
    }
    await database.customUpdate(
      'UPDATE shop_cafe_orders SET state = ?, state_revision = ?, '
      'last_state_operation_id = ?, last_state_fingerprint = ?, '
      'completed_sale_id = ?, updated_at_millis = ? WHERE id = ?',
      variables: [
        const Variable<String>('completed'),
        Variable<int>(expectedStateRevision + 1),
        Variable<String>(cleanOperationId),
        Variable<String>(fingerprint),
        Variable<String>(cleanOperationId),
        Variable<int>(now),
        Variable<String>(cleanOrderId),
      ],
    );
    return _receipt(cleanOperationId);
  });

  Future<void> _requireCurrentProducts(
    CafeOrderTicket ticket, {
    bool connectedProjection = false,
  }) async {
    for (final line in ticket.lines) {
      final product = await database
          .customSelect(
            'SELECT price_mmk, archived FROM shop_products WHERE id = ?',
            variables: [Variable<String>(line.productId)],
          )
          .getSingleOrNull();
      if (product == null) {
        _throwProjectionConflict(
          connectedProjection: connectedProjection,
          code: 'cafe_product_missing',
          message: 'Review the café product and price again.',
        );
      }
      if (product.read<bool>('archived')) {
        _throwProjectionConflict(
          connectedProjection: connectedProjection,
          code: 'cafe_product_archived',
          message: 'Review the café product and price again.',
        );
      }
      if (product.read<int>('price_mmk') != line.baseUnitPriceMmk) {
        _throwProjectionConflict(
          connectedProjection: connectedProjection,
          code: 'cafe_product_repriced',
          message: 'Review the café product and price again.',
        );
      }
    }
  }

  Future<void> _requireStartedKitchenLinesUnchanged(
    StoredCafeOrder prior,
    CafeOrderTicket next,
  ) async {
    final nextById = {for (final line in next.lines) line.id: line};
    final startedLocalRows = await database
        .customSelect(
          'SELECT DISTINCT line_id FROM '
          '$shopCafeLocalPreparationTableV45 WHERE order_id = ?',
          variables: [Variable<String>(prior.ticket.id)],
        )
        .get();
    final startedLocalLineIds = {
      for (final row in startedLocalRows) row.read<String>('line_id'),
    };
    final changedRoutedLineIds = <String>[];

    for (final line in prior.ticket.lines) {
      final replacement = nextById[line.id];
      final changed =
          replacement == null ||
          jsonEncode(replacement.toJson()) != jsonEncode(line.toJson());
      if (!changed) continue;
      if (!line.hasPreparationRoute && startedLocalLineIds.contains(line.id)) {
        throw const ShopCafeStartedKitchenLineException();
      }
      if (line.hasPreparationRoute) changedRoutedLineIds.add(line.id);
    }

    // The local guard above must run even when no routed line changed.
    if (changedRoutedLineIds.isEmpty) return;
    final projected = await _attachKitchenDispatch(prior);
    for (final lineId in changedRoutedLineIds) {
      if (projected.kitchenStatusByLine[lineId] != 'pending_local') {
        throw const ShopCafeStartedKitchenLineException();
      }
    }
  }

  Future<void> _insertStateEvent({
    required String operationId,
    required String orderId,
    required String fingerprint,
    required String fromState,
    required String toState,
    required int expectedRevision,
    required String? saleId,
    required int now,
  }) => database.customInsert(
    'INSERT INTO shop_cafe_order_state_events '
    '(operation_id, order_id, request_fingerprint, from_state, to_state, '
    'expected_state_revision, resulting_state_revision, sale_id, '
    'created_at_millis) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    variables: [
      Variable<String>(operationId),
      Variable<String>(orderId),
      Variable<String>(fingerprint),
      Variable<String>(fromState),
      Variable<String>(toState),
      Variable<int>(expectedRevision),
      Variable<int>(expectedRevision + 1),
      Variable<String>(saleId),
      Variable<int>(now),
    ],
  );

  Future<ShopSaleReceipt> _receipt(String saleId) async {
    final sale = await database
        .customSelect(
          'SELECT * FROM shop_sales WHERE id = ?',
          variables: [Variable<String>(saleId)],
        )
        .getSingle();
    final lines = await database
        .customSelect(
          'SELECT * FROM shop_sale_lines WHERE sale_id = ? ORDER BY id',
          variables: [Variable<String>(saleId)],
        )
        .get();
    return ShopSaleReceipt(
      id: saleId,
      operationId: sale.read<String>('operation_id'),
      totalMmk: sale.read<int>('total_mmk'),
      createdAtMillis: sale.read<int>('created_at_millis'),
      paymentMethod: sale.read<String>('payment_method'),
      cashTenderedMmk: sale.readNullable<int>('cash_tendered_mmk'),
      lines: [
        for (final line in lines)
          ShopSaleReceiptLine(
            id: line.read<String>('id'),
            productId: line.read<String>('product_id'),
            productName: line.read<String>('product_name'),
            unitPriceMmk: line.read<int>('unit_price_mmk'),
            quantity: line.read<int>('quantity'),
            lineTotalMmk: line.read<int>('line_total_mmk'),
          ),
      ],
    );
  }

  StoredCafeOrder _fromRow(QueryRow row) => StoredCafeOrder(
    ticket: CafeOrderTicket.fromJson(
      jsonDecode(row.read<String>('ticket_json')),
    ),
    state: row.read<String>('state'),
    stateRevision: row.read<int>('state_revision'),
    totalMmk: row.read<int>('total_mmk'),
    completedSaleId: row.readNullable<String>('completed_sale_id'),
    createdAtMillis: row.read<int>('created_at_millis'),
    updatedAtMillis: row.read<int>('updated_at_millis'),
    kitchenDispatchLines: const [],
    kitchenStatusByLine: const {},
    localPreparationStatusByLine: const {},
  );

  Future<StoredCafeOrder> _projectCancellation(StoredCafeOrder order) async {
    final cancellation = await database
        .customSelect(
          'SELECT created_at_millis FROM shop_cafe_order_cancellations '
          'WHERE order_id = ?',
          variables: [Variable<String>(order.ticket.id)],
        )
        .getSingleOrNull();
    if (cancellation == null) return order;
    return StoredCafeOrder(
      ticket: order.ticket,
      state: 'cancelled',
      stateRevision: order.stateRevision,
      totalMmk: order.totalMmk,
      completedSaleId: order.completedSaleId,
      createdAtMillis: order.createdAtMillis,
      updatedAtMillis: cancellation.read<int>('created_at_millis'),
      kitchenDispatchLines: order.kitchenDispatchLines,
      kitchenStatusByLine: order.kitchenStatusByLine,
      localPreparationStatusByLine: order.localPreparationStatusByLine,
    );
  }

  Future<({List<CafeKitchenDispatchLine> lines, int historyStartVersion})>
  _nextKitchenDispatchLines(
    CafeOrderTicket ticket, {
    bool connectedProjection = false,
  }) async {
    final rows = await database
        .customSelect(
          "SELECT payload_json FROM shop_sync_outbox WHERE event_type = "
          "'shop.cafe_kitchen_dispatch.recorded.v1'",
        )
        .get();
    final prior = <String, CafeKitchenDispatchLine>{};
    var maxSequence = 0;
    int? historyStartVersion;
    for (final row in rows) {
      final dispatch = cafeKitchenDispatchFromPayload(
        jsonDecode(row.read<String>('payload_json')),
      );
      if (dispatch.ticket.id != ticket.id) continue;
      historyStartVersion ??= dispatch.historyStartVersion;
      if (historyStartVersion != dispatch.historyStartVersion) {
        _throwProjectionConflict(
          connectedProjection: connectedProjection,
          code: 'cafe_kitchen_dispatch_history_conflict',
          message: 'The café kitchen dispatch history is inconsistent.',
        );
      }
      for (final line in dispatch.lines) {
        final existing = prior[line.lineId];
        if (existing != null &&
            (existing.ticketId != line.ticketId ||
                existing.sequence != line.sequence ||
                existing.preparationStation != line.preparationStation)) {
          _throwProjectionConflict(
            connectedProjection: connectedProjection,
            code: 'cafe_kitchen_route_conflict',
            message: 'A café kitchen route changed after dispatch.',
          );
        }
        prior[line.lineId] = line;
        if (line.sequence > maxSequence) maxSequence = line.sequence;
      }
    }
    final result = <CafeKitchenDispatchLine>[];
    for (final line in ticket.lines) {
      if (!line.hasPreparationRoute) continue;
      final existing = prior[line.id];
      if (existing != null &&
          existing.preparationStation != line.preparationStation) {
        _throwProjectionConflict(
          connectedProjection: connectedProjection,
          code: 'cafe_kitchen_route_conflict',
          message: 'A café kitchen route changed after dispatch.',
        );
      }
      result.add(
        existing ??
            CafeKitchenDispatchLine(
              lineId: line.id,
              ticketId: cafeKitchenTicketId(ticket.id, line.id),
              sequence: ++maxSequence,
              preparationStation: line.preparationStation,
            ),
      );
    }
    return (lines: result, historyStartVersion: historyStartVersion ?? 1);
  }

  Future<void> _ensureLegacyDispatchBoundary(
    CafeOrderTicket prior,
    int now, {
    bool allowUntrackedLegacyCompletion = false,
    bool connectedProjection = false,
  }) async {
    final existing = await database
        .customSelect(
          'SELECT 1 FROM shop_sync_outbox WHERE operation_id = ?',
          variables: [Variable<String>(cafeKitchenDispatchOperationId(prior))],
        )
        .getSingleOrNull();
    if (existing != null) return;
    if (prior.version != 1) {
      if (allowUntrackedLegacyCompletion &&
          !prior.lines.any((line) => line.hasPreparationRoute)) {
        return;
      }
      _throwProjectionConflict(
        connectedProjection: connectedProjection,
        code: 'cafe_legacy_dispatch_conflict',
        message: 'This legacy café order cannot be routed. Complete it locally or start a new order.',
      );
    }
    if (prior.lines.any((line) => line.hasPreparationRoute)) {
      _throwProjectionConflict(
        connectedProjection: connectedProjection,
        code: 'cafe_legacy_dispatch_conflict',
        message: 'This legacy café order cannot be routed. Complete it locally or start a new order.',
      );
    }
    await database.customInsert(
      'INSERT INTO shop_sync_outbox '
      '(operation_id, event_type, payload_json, state, created_at_millis) '
      "VALUES (?, 'shop.cafe_kitchen_dispatch.recorded.v1', ?, 'pending', ?)",
      variables: [
        Variable<String>(cafeKitchenDispatchOperationId(prior)),
        Variable<String>(
          jsonEncode(cafeKitchenDispatchPayload(prior, const [], 1)),
        ),
        Variable<int>(now),
      ],
    );
  }

  Never _throwProjectionConflict({
    required bool connectedProjection,
    required String code,
    required String message,
  }) {
    if (connectedProjection) {
      throw ShopCafeConnectedConflictException(code);
    }
    throw StateError(message);
  }

  Future<StoredCafeOrder> _attachKitchenDispatch(
    StoredCafeOrder order, {
    List<CafeKitchenStatusEvent>? statusEvents,
    List<CafeLocalPreparationEvent>? localPreparationEvents,
  }) async {
    final localStatusByLine = _projectLocalPreparationStatuses(
      order.ticket,
      localPreparationEvents ??
          await _readLocalPreparationEvents(orderId: order.ticket.id),
    );
    if (!order.ticket.lines.any((line) => line.hasPreparationRoute)) {
      return StoredCafeOrder(
        ticket: order.ticket,
        state: order.state,
        stateRevision: order.stateRevision,
        totalMmk: order.totalMmk,
        completedSaleId: order.completedSaleId,
        createdAtMillis: order.createdAtMillis,
        updatedAtMillis: order.updatedAtMillis,
        kitchenDispatchLines: const [],
        kitchenStatusByLine: const {},
        localPreparationStatusByLine: localStatusByLine,
      );
    }
    final row = await database
        .customSelect(
          'SELECT payload_json FROM shop_sync_outbox WHERE operation_id = ?',
          variables: [
            Variable<String>(cafeKitchenDispatchOperationId(order.ticket)),
          ],
        )
        .getSingleOrNull();
    if (row == null) {
      throw StateError('The café kitchen dispatch is missing.');
    }
    final dispatch = cafeKitchenDispatchFromPayload(
      jsonDecode(row.read<String>('payload_json')),
    );
    final statusByLine = _projectKitchenStatuses(
      order.ticket.id,
      dispatch.lines,
      statusEvents ?? await _readKitchenStatusEvents(),
    );
    return StoredCafeOrder(
      ticket: order.ticket,
      state: order.state,
      stateRevision: order.stateRevision,
      totalMmk: order.totalMmk,
      completedSaleId: order.completedSaleId,
      createdAtMillis: order.createdAtMillis,
      updatedAtMillis: order.updatedAtMillis,
      kitchenDispatchLines: dispatch.lines,
      kitchenStatusByLine: statusByLine,
      localPreparationStatusByLine: localStatusByLine,
    );
  }

  Map<String, String> _projectLocalPreparationStatuses(
    CafeOrderTicket ticket,
    List<CafeLocalPreparationEvent> events,
  ) {
    final localLines = {
      for (final line in ticket.lines)
        if (!line.hasPreparationRoute) line.id: line,
    };
    final statuses = {
      for (final lineId in localLines.keys) lineId: 'pending_local',
    };
    final nextSequences = {for (final lineId in localLines.keys) lineId: 1};
    for (final event in events) {
      if (event.orderId != ticket.id) continue;
      final currentLine = localLines[event.lineId];
      if (currentLine == null) {
        throw StateError(
          'The local café preparation event target is unavailable.',
        );
      }
      final currentStatus = statuses[event.lineId]!;
      if (event.ticketVersion > ticket.version ||
          event.sequence != nextSequences[event.lineId] ||
          event.fromState != currentStatus ||
          event.toState != cafeLocalPreparationNextState(currentStatus) ||
          jsonEncode(event.line.toJson()) != jsonEncode(currentLine.toJson())) {
        throw StateError('The local café preparation history is inconsistent.');
      }
      statuses[event.lineId] = event.toState;
      nextSequences[event.lineId] = event.sequence + 1;
    }
    return Map.unmodifiable(statuses);
  }

  Future<List<CafeLocalPreparationEvent>> _readLocalPreparationEvents({
    String? orderId,
  }) async {
    final rows = await database
        .customSelect(
          'SELECT * FROM $shopCafeLocalPreparationTableV45 '
          '${orderId == null ? '' : 'WHERE order_id = ? '}'
          'ORDER BY order_id, line_id, sequence, operation_id',
          variables: orderId == null ? const [] : [Variable<String>(orderId)],
        )
        .get();
    return List.unmodifiable([
      for (final row in rows)
        CafeLocalPreparationEvent.fromStorageRow(row.data),
    ]);
  }

  Map<String, String> _projectKitchenStatuses(
    String orderId,
    List<CafeKitchenDispatchLine> lines,
    List<CafeKitchenStatusEvent> events,
  ) {
    final byTicket = {for (final line in lines) line.ticketId: line};
    final statusByLine = {
      for (final line in lines) line.lineId: 'pending_local',
    };
    final nextSequence = {for (final line in lines) line.ticketId: 1};
    for (final event in events) {
      final dispatch = byTicket[event.kitchenTicketId];
      if (dispatch == null) continue;
      final current = statusByLine[dispatch.lineId]!;
      if (event.orderId != orderId ||
          event.lineId != dispatch.lineId ||
          event.preparationStation != dispatch.preparationStation ||
          event.sequence != nextSequence[event.kitchenTicketId] ||
          event.fromState != current ||
          event.toState != cafeKitchenNextState(current)) {
        throw StateError('The café kitchen status history is inconsistent.');
      }
      statusByLine[dispatch.lineId] = event.toState;
      nextSequence[event.kitchenTicketId] = event.sequence + 1;
    }
    return Map.unmodifiable(statusByLine);
  }

  Future<List<CafeKitchenStatusEvent>> _readKitchenStatusEvents() async {
    final rows = await database
        .customSelect(
          'SELECT payload_json FROM shop_sync_outbox WHERE event_type = ? '
          "ORDER BY json_extract(payload_json, '\$.kitchenTicketId'), "
          "json_extract(payload_json, '\$.sequence'), operation_id",
          variables: const [Variable<String>(cafeKitchenStatusEventType)],
        )
        .get();
    return List.unmodifiable([
      for (final row in rows)
        CafeKitchenStatusEvent.fromJson(
          jsonDecode(row.read<String>('payload_json')),
        ),
    ]);
  }

  int _lineUnit(CafeOrderLine line) =>
      line.baseUnitPriceMmk +
      line.modifiers.fold<int>(0, (sum, item) => sum + item.priceDeltaMmk);

  int _ticketTotal(CafeOrderTicket ticket) => ticket.lines.fold<int>(
    0,
    (sum, line) => sum + _lineUnit(line) * line.quantity,
  );

  String _receiptName(String productName, CafeOrderLine line) {
    final details = <String>[
      for (final item in line.modifiers) '${item.labelEn}/${item.labelMy}',
      if (line.remark.isNotEmpty) line.remark,
    ];
    final name = details.isEmpty
        ? productName
        : '$productName — ${details.join(', ')}';
    if (name.length > 160) {
      throw StateError('Café receipt detail is too long.');
    }
    return name;
  }

  Future<void> _requireConnectedProjection(
    ShopConnectedCafeProjectionContext context,
  ) async {
    final row = await database
        .customSelect(
          'SELECT 1 FROM shop_site_commands command '
          'JOIN shop_site_events event ON event.command_id = command.command_id '
          'JOIN shop_site_audit audit ON audit.command_id = command.command_id '
          'WHERE command.command_id = ? AND command.state = \'accepted\' '
          'AND command.tenant_id = ? AND command.site_id = ? '
          'AND command.actor_id = ? AND command.device_id = ? '
          "AND command.aggregate_type = 'cafeOrder' "
          'AND command.aggregate_id = ? AND command.capability = ? '
          'AND command.command_digest = ? AND event.event_type = ? '
          'AND audit.action = ?',
          variables: [
            Variable<String>(context.commandId),
            Variable<String>(context.tenantId),
            Variable<String>(context.siteId),
            Variable<String>(context.actorId),
            Variable<String>(context.deviceId),
            Variable<String>(context.aggregateId),
            Variable<String>(context.capability.name),
            Variable<String>(context.commandDigest),
            Variable<String>(context.eventType),
            Variable<String>(context.auditAction),
          ],
        )
        .getSingleOrNull();
    if (row == null) {
      throw StateError('Connected café projection authority is absent.');
    }
  }

  String _operationId(String value, String label) {
    final clean = value.trim();
    if (clean.isEmpty || clean.length > 120) {
      throw ArgumentError('Café $label ID is invalid.');
    }
    return clean;
  }

  int _now() {
    final value = _clock().millisecondsSinceEpoch;
    if (value <= 0) throw StateError('Café order clock is invalid.');
    return value;
  }

  bool _sameStrings(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  bool _sameQuantities(Map<String, int> left, Map<String, int> right) {
    if (left.length != right.length) return false;
    for (final entry in left.entries) {
      if (right[entry.key] != entry.value) return false;
    }
    return true;
  }

  Future<List<CafeOrderSplitEvent>> _readSplitEvents() async {
    final rows = await database
        .customSelect(
          'SELECT event_type, payload_json FROM shop_sync_outbox '
          'WHERE event_type IN (?, ?) ORDER BY created_at_millis, operation_id',
          variables: const [
            Variable<String>(cafeOrderSplitEventType),
            Variable<String>(cafeOrderQuantitySplitEventType),
          ],
        )
        .get();
    final events = <CafeOrderSplitEvent>[];
    for (final row in rows) {
      final event = CafeOrderSplitEvent.fromJson(
        jsonDecode(row.read<String>('payload_json')),
      );
      if (row.read<String>('event_type') != event.eventType) {
        throw StateError('The saved café split evidence is invalid.');
      }
      events.add(event);
    }
    return List.unmodifiable(events);
  }

  bool _splitReversalEligible(
    CafeOrderSplitEvent split,
    StoredCafeOrder source,
    StoredCafeOrder destination,
  ) =>
      source.state == 'open' &&
      destination.state == 'open' &&
      source.stateRevision == split.expectedStateRevision &&
      destination.stateRevision == 0 &&
      jsonEncode(source.ticket.toJson()) ==
          jsonEncode(split.sourceResultTicket.toJson()) &&
      jsonEncode(destination.ticket.toJson()) ==
          jsonEncode(split.destinationResultTicket.toJson()) &&
      !source.ticket.lines.any((line) => line.hasPreparationRoute) &&
      !destination.ticket.lines.any((line) => line.hasPreparationRoute);
}

CafeSavedReceiptPresentation _presentCafeSavedReceipt({
  required ShopSaleReceipt receipt,
  required CafeOrderTicket ticket,
  required String? completedSaleId,
  required bool myanmar,
}) {
  final fallback = CafeSavedReceiptPresentation.persisted(receipt);
  if (completedSaleId != receipt.id ||
      receipt.operationId != receipt.id ||
      receipt.paymentMethod != 'cash' ||
      receipt.lines.length != ticket.lines.length) {
    return fallback;
  }
  final receiptById = <String, ShopSaleReceiptLine>{};
  for (final line in receipt.lines) {
    final id = line.id;
    if (id == null || receiptById.containsKey(id)) return fallback;
    receiptById[id] = line;
  }
  var ticketTotal = 0;
  final displayByReceiptLineId = <String, String>{};
  for (final line in ticket.lines) {
    final productName = line.productName;
    final receiptLineId = '${receipt.id}:${line.id}';
    final receiptLine = receiptById[receiptLineId];
    final unitPriceMmk =
        line.baseUnitPriceMmk +
        line.modifiers.fold<int>(
          0,
          (total, modifier) => total + modifier.priceDeltaMmk,
        );
    final lineTotalMmk = unitPriceMmk * line.quantity;
    final persistedDetails = <String>[
      for (final modifier in line.modifiers)
        '${modifier.labelEn}/${modifier.labelMy}',
      if (line.remark.isNotEmpty) line.remark,
    ];
    final persistedProductName = productName == null || persistedDetails.isEmpty
        ? productName
        : '$productName — ${persistedDetails.join(', ')}';
    if (productName == null ||
        receiptLine == null ||
        receiptLine.productId != line.productId ||
        receiptLine.productName != persistedProductName ||
        receiptLine.quantity != line.quantity ||
        receiptLine.unitPriceMmk != unitPriceMmk ||
        receiptLine.lineTotalMmk != lineTotalMmk) {
      return fallback;
    }
    ticketTotal += lineTotalMmk;
    final details = <String>[
      for (final modifier in line.modifiers)
        myanmar ? modifier.labelMy : modifier.labelEn,
      if (line.remark.isNotEmpty) line.remark,
    ];
    displayByReceiptLineId[receiptLineId] = details.isEmpty
        ? productName
        : '$productName — ${details.join(', ')}';
  }
  if (ticketTotal != receipt.totalMmk ||
      displayByReceiptLineId.length != receipt.lines.length) {
    return fallback;
  }
  return CafeSavedReceiptPresentation(
    receipt: receipt,
    lines: List.unmodifiable([
      for (final line in receipt.lines)
        CafeSavedReceiptLinePresentation(
          receiptLine: line,
          productName: displayByReceiptLineId[line.id]!,
        ),
    ]),
    verifiedCafeBinding: true,
  );
}
