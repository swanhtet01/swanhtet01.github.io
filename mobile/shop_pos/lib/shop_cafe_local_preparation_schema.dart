import 'dart:convert';

import 'shop_cafe_order_contract.dart';

const shopCafeLocalPreparationTableV45 =
    'shop_cafe_local_preparation_events_v45';
const shopCafeLocalPreparationBaselineTableV45 =
    'shop_cafe_local_preparation_baselines_v45';

const shopCafeLocalPreparationDefinitionsV45 = <String, String>{
  shopCafeLocalPreparationBaselineTableV45: '''
CREATE TABLE shop_cafe_local_preparation_baselines_v45 (
  order_id TEXT PRIMARY KEY NOT NULL REFERENCES shop_cafe_orders(id),
  ticket_version INTEGER NOT NULL CHECK (ticket_version BETWEEN 1 AND 1000000),
  ticket_fingerprint TEXT NOT NULL CHECK (length(ticket_fingerprint) = 64),
  ticket_json TEXT NOT NULL CHECK (length(ticket_json) BETWEEN 2 AND 262144)
)''',
  'shop_cafe_local_preparation_baselines_v45_insert_guard': '''
CREATE TRIGGER shop_cafe_local_preparation_baselines_v45_insert_guard
BEFORE INSERT ON shop_cafe_local_preparation_baselines_v45
WHEN NOT EXISTS (
  SELECT 1 FROM shop_cafe_orders o
  WHERE o.id = NEW.order_id
    AND o.state = 'completed'
    AND o.completed_sale_id IS NOT NULL
    AND o.ticket_version = NEW.ticket_version
    AND o.last_command_fingerprint = NEW.ticket_fingerprint
    AND o.ticket_json = NEW.ticket_json
    AND NOT EXISTS (
      SELECT 1 FROM shop_cafe_order_cancellations c
      WHERE c.order_id = o.id
    )
)
BEGIN SELECT RAISE(ABORT, 'cafe_local_preparation_baseline_invalid'); END''',
  'shop_cafe_local_preparation_baselines_v45_no_update': '''
CREATE TRIGGER shop_cafe_local_preparation_baselines_v45_no_update
BEFORE UPDATE ON shop_cafe_local_preparation_baselines_v45
BEGIN SELECT RAISE(ABORT, 'cafe_local_preparation_baseline_immutable'); END''',
  'shop_cafe_local_preparation_baselines_v45_no_delete': '''
CREATE TRIGGER shop_cafe_local_preparation_baselines_v45_no_delete
BEFORE DELETE ON shop_cafe_local_preparation_baselines_v45
BEGIN SELECT RAISE(ABORT, 'cafe_local_preparation_baseline_immutable'); END''',
  shopCafeLocalPreparationTableV45: '''
CREATE TABLE shop_cafe_local_preparation_events_v45 (
  operation_id TEXT PRIMARY KEY NOT NULL CHECK (length(operation_id) BETWEEN 1 AND 120),
  order_id TEXT NOT NULL REFERENCES shop_cafe_orders(id),
  line_id TEXT NOT NULL CHECK (length(line_id) BETWEEN 1 AND 120),
  ticket_version INTEGER NOT NULL CHECK (ticket_version BETWEEN 1 AND 1000000),
  ticket_fingerprint TEXT NOT NULL CHECK (length(ticket_fingerprint) = 64),
  ticket_json TEXT NOT NULL CHECK (length(ticket_json) BETWEEN 2 AND 262144),
  sequence INTEGER NOT NULL CHECK (sequence BETWEEN 1 AND 3),
  from_state TEXT NOT NULL CHECK (from_state IN ('pending_local', 'preparing_local', 'ready_local')),
  to_state TEXT NOT NULL CHECK (to_state IN ('preparing_local', 'ready_local', 'served_local')),
  created_at_millis INTEGER NOT NULL CHECK (created_at_millis > 0),
  UNIQUE (order_id, line_id, sequence),
  CHECK (
    (sequence = 1 AND from_state = 'pending_local' AND to_state = 'preparing_local')
    OR (sequence = 2 AND from_state = 'preparing_local' AND to_state = 'ready_local')
    OR (sequence = 3 AND from_state = 'ready_local' AND to_state = 'served_local')
  )
)''',
  'shop_cafe_local_preparation_events_v45_insert_guard': '''
CREATE TRIGGER shop_cafe_local_preparation_events_v45_insert_guard
BEFORE INSERT ON shop_cafe_local_preparation_events_v45
WHEN NOT (
  EXISTS (
    SELECT 1 FROM shop_cafe_orders o
    WHERE o.id = NEW.order_id
      AND o.ticket_version = NEW.ticket_version
      AND o.last_command_fingerprint = NEW.ticket_fingerprint
      AND o.ticket_json = NEW.ticket_json
      AND o.state IN ('open', 'held', 'completed')
      AND NOT EXISTS (
        SELECT 1 FROM shop_cafe_order_cancellations c
        WHERE c.order_id = o.id
      )
  )
  AND (
    (NEW.sequence = 1 AND NOT EXISTS (
      SELECT 1 FROM shop_cafe_local_preparation_events_v45 prior
      WHERE prior.order_id = NEW.order_id AND prior.line_id = NEW.line_id
    ))
    OR
    (NEW.sequence > 1 AND EXISTS (
      SELECT 1 FROM shop_cafe_local_preparation_events_v45 prior
      WHERE prior.order_id = NEW.order_id
        AND prior.line_id = NEW.line_id
        AND prior.sequence = NEW.sequence - 1
        AND prior.to_state = NEW.from_state
    ))
  )
)
BEGIN SELECT RAISE(ABORT, 'cafe_local_preparation_event_invalid'); END''',
  'shop_cafe_local_preparation_events_v45_no_update': '''
CREATE TRIGGER shop_cafe_local_preparation_events_v45_no_update
BEFORE UPDATE ON shop_cafe_local_preparation_events_v45
BEGIN SELECT RAISE(ABORT, 'cafe_local_preparation_event_immutable'); END''',
  'shop_cafe_local_preparation_events_v45_no_delete': '''
CREATE TRIGGER shop_cafe_local_preparation_events_v45_no_delete
BEFORE DELETE ON shop_cafe_local_preparation_events_v45
BEGIN SELECT RAISE(ABORT, 'cafe_local_preparation_event_immutable'); END''',
};

String? cafeLocalPreparationNextState(String state) => switch (state) {
  'pending_local' => 'preparing_local',
  'preparing_local' => 'ready_local',
  'ready_local' => 'served_local',
  'served_local' => null,
  _ => throw FormatException('cafe_local_preparation_state'),
};

int cafeLocalPreparationNextSequence(String state) => switch (state) {
  'pending_local' => 1,
  'preparing_local' => 2,
  'ready_local' => 3,
  _ => throw FormatException('cafe_local_preparation_sequence'),
};

class CafeLocalPreparationEvent {
  CafeLocalPreparationEvent({
    required this.operationId,
    required this.orderId,
    required this.lineId,
    required this.ticket,
    required this.sequence,
    required this.fromState,
    required this.toState,
    required this.createdAtMillis,
  }) {
    final line = ticket.lines
        .where((candidate) => candidate.id == lineId)
        .singleOrNull;
    if (!_validId(operationId) ||
        !_validId(orderId) ||
        !_validId(lineId) ||
        ticket.id != orderId ||
        line == null ||
        line.hasPreparationRoute ||
        sequence != cafeLocalPreparationNextSequence(fromState) ||
        toState != cafeLocalPreparationNextState(fromState) ||
        createdAtMillis <= 0) {
      throw const FormatException('cafe_local_preparation_event');
    }
  }

  final String operationId;
  final String orderId;
  final String lineId;
  final CafeOrderTicket ticket;
  final int sequence;
  final String fromState;
  final String toState;
  final int createdAtMillis;

  int get ticketVersion => ticket.version;
  String get ticketFingerprint => ticket.lastCommandFingerprint;
  String get ticketJson => jsonEncode(ticket.toJson());

  CafeOrderLine get line =>
      ticket.lines.singleWhere((candidate) => candidate.id == lineId);

  factory CafeLocalPreparationEvent.fromStorageRow(Map<String, Object?> row) {
    final ticketJson = row['ticket_json'];
    if (ticketJson is! String) {
      throw const FormatException('cafe_local_preparation_ticket');
    }
    final event = CafeLocalPreparationEvent(
      operationId: row['operation_id'] as String,
      orderId: row['order_id'] as String,
      lineId: row['line_id'] as String,
      ticket: CafeOrderTicket.fromJson(jsonDecode(ticketJson)),
      sequence: row['sequence'] as int,
      fromState: row['from_state'] as String,
      toState: row['to_state'] as String,
      createdAtMillis: row['created_at_millis'] as int,
    );
    if (row['ticket_version'] != event.ticketVersion ||
        row['ticket_fingerprint'] != event.ticketFingerprint ||
        ticketJson != event.ticketJson) {
      throw const FormatException('cafe_local_preparation_binding');
    }
    return event;
  }

  bool matches({
    required String expectedOperationId,
    required String expectedOrderId,
    required String expectedLineId,
    required int expectedTicketVersion,
    required String expectedFromState,
  }) =>
      operationId == expectedOperationId &&
      orderId == expectedOrderId &&
      lineId == expectedLineId &&
      ticketVersion == expectedTicketVersion &&
      fromState == expectedFromState &&
      toState == cafeLocalPreparationNextState(expectedFromState);
}

bool cafeLocalPreparationStorageRowsValid({
  required Iterable<Map<String, Object?>> events,
  required Iterable<Map<String, Object?>> orders,
  Iterable<Map<String, Object?>> baselines = const [],
}) {
  try {
    final currentTickets = <String, CafeOrderTicket>{};
    final currentTicketJson = <String, String>{};
    final currentOrderRows = <String, Map<String, Object?>>{};
    for (final row in orders) {
      final id = row['id'];
      final encoded = row['ticket_json'];
      if (id is! String ||
          encoded is! String ||
          currentTickets.containsKey(id)) {
        return false;
      }
      final ticket = CafeOrderTicket.fromJson(jsonDecode(encoded));
      final canonical = jsonEncode(ticket.toJson());
      if (ticket.id != id || canonical != encoded) {
        return false;
      }
      currentTickets[id] = ticket;
      currentTicketJson[id] = canonical;
      currentOrderRows[id] = row;
    }

    final baselineOrders = <String>{};
    for (final row in baselines) {
      final orderId = row['order_id'];
      final ticketVersion = row['ticket_version'];
      final ticketFingerprint = row['ticket_fingerprint'];
      final ticketJson = row['ticket_json'];
      if (orderId is! String ||
          ticketVersion is! int ||
          ticketFingerprint is! String ||
          ticketJson is! String ||
          !baselineOrders.add(orderId)) {
        return false;
      }
      final current = currentTickets[orderId];
      final currentRow = currentOrderRows[orderId];
      final completedSaleId = currentRow?['completed_sale_id'];
      if (current == null ||
          currentRow?['state'] != 'completed' ||
          completedSaleId is! String ||
          completedSaleId.isEmpty ||
          current.version != ticketVersion ||
          current.lastCommandFingerprint != ticketFingerprint ||
          currentTicketJson[orderId] != ticketJson ||
          current.lines.any((line) => line.hasPreparationRoute)) {
        return false;
      }
    }

    final operations = <String>{};
    final snapshotsByOrderVersion = <String, String>{};
    final grouped = <String, List<CafeLocalPreparationEvent>>{};

    for (final row in events) {
      final event = CafeLocalPreparationEvent.fromStorageRow(row);
      if (!operations.add(event.operationId) ||
          baselineOrders.contains(event.orderId)) {
        return false;
      }

      final current = currentTickets[event.orderId];
      if (current == null || event.ticketVersion > current.version) {
        return false;
      }

      final snapshotKey = '${event.orderId}\n${event.ticketVersion}';
      final priorSnapshot = snapshotsByOrderVersion[snapshotKey];
      if (priorSnapshot != null && priorSnapshot != event.ticketJson) {
        return false;
      }
      snapshotsByOrderVersion[snapshotKey] = event.ticketJson;

      if (event.ticketVersion == current.version &&
          event.ticketJson != currentTicketJson[event.orderId]) {
        return false;
      }

      grouped
          .putIfAbsent('${event.orderId}\n${event.lineId}', () => [])
          .add(event);
    }

    for (final history in grouped.values) {
      history.sort((left, right) => left.sequence.compareTo(right.sequence));
      final first = history.first;
      final current = currentTickets[first.orderId]!;
      final currentLine = current.lines
          .where((line) => line.id == first.lineId && !line.hasPreparationRoute)
          .singleOrNull;
      if (currentLine == null) return false;

      final canonicalCurrentLine = jsonEncode(currentLine.toJson());
      final canonicalHistoricalLine = jsonEncode(first.line.toJson());
      if (canonicalCurrentLine != canonicalHistoricalLine) return false;

      var state = 'pending_local';
      var priorTicketVersion = 0;
      for (var index = 0; index < history.length; index++) {
        final event = history[index];
        if (event.orderId != first.orderId ||
            event.lineId != first.lineId ||
            event.sequence != index + 1 ||
            event.fromState != state ||
            event.toState != cafeLocalPreparationNextState(state) ||
            event.ticketVersion < priorTicketVersion ||
            jsonEncode(event.line.toJson()) != canonicalHistoricalLine) {
          return false;
        }
        priorTicketVersion = event.ticketVersion;
        state = event.toState;
      }
    }

    return true;
  } on Object {
    return false;
  }
}

bool _validId(String value) =>
    value.isNotEmpty &&
    value.length <= 120 &&
    value.trim() == value &&
    !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);
